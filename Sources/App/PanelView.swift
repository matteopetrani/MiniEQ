import SwiftUI
import UniformTypeIdentifiers
import AppKit

final class PanelState: ObservableObject {
  @Published var showBrowser = false
  /// The profile whose icon is being picked, if the icon screen is open.
  @Published var iconTarget: UUID?
}

struct PanelView: View {
  @ObservedObject var store: ProfileStore
  @ObservedObject var audio: AudioEngineController
  @ObservedObject var state: PanelState
  var onClose: () -> Void

  @State private var showImporter = false
  @State private var errorMessage: String?
  @State private var renameTarget: Profile?
  @State private var renameText = ""
  /// The band or Expert filter under the pointer (a fader, a row or its dot on
  /// the curve): an index into `markers`.
  @State private var hoveredFilter: Int?

  private var profile: Profile { store.selected }

  var body: some View {
    Group {
      if state.showBrowser {
        AutoEQBrowser(store: store) { state.showBrowser = false }
      } else if let id = state.iconTarget {
        IconPicker(store: store, profileID: id) { state.iconTarget = nil }
      } else {
        equalizerScreen
          .padding(16)
      }
    }
    .frame(width: 372)
    .frame(maxHeight: .infinity, alignment: .top)
    .fileImporter(isPresented: $showImporter,
                  allowedContentTypes: [.plainText, .text, .commaSeparatedText],
                  allowsMultipleSelection: false) { result in
      handleImport(result)
    }
    .alert("Rename Profile", isPresented: Binding(
      get: { renameTarget != nil },
      set: { if !$0 { renameTarget = nil } }
    )) {
      TextField("Name", text: $renameText)
      Button("Cancel", role: .cancel) { renameTarget = nil }
      Button("Save") {
        if var target = renameTarget, !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
          target.name = renameText.trimmingCharacters(in: .whitespaces)
          store.update(target)
        }
        renameTarget = nil
      }
    }
    .alert("MiniEQ", isPresented: Binding(
      get: { errorMessage != nil },
      set: { if !$0 { errorMessage = nil } }
    )) {
      Button("OK") { errorMessage = nil }
    } message: {
      Text(errorMessage ?? "")
    }
  }

  private var equalizerScreen: some View {
    VStack(alignment: .leading, spacing: 14) {
      header
      profileRow
      CurveView(profile: store.playing, enabled: store.enabled, height: 100,
                spectrum: audio.spectrum, markers: markers, hovered: $hoveredFilter)
      equalizer
      PreampRow(store: store)
    }
  }

  // MARK: - Header

  private var header: some View {
    HStack(spacing: 10) {
      // The app icon; its canvas has a 10% margin, so 32 pt shows a ~26 pt body.
      Image(nsImage: NSApp.applicationIconImage)
        .resizable()
        .interpolation(.high)
        .frame(width: 32, height: 32)
        .padding(-3)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 1) {
        Text("MiniEQ").roundedFont(14, weight: .bold)
        // Only when something needs attention: connecting, or an error.
        if !audio.isRunning {
          HStack(spacing: 6) {
            Text(audio.message)
              .roundedFont(10.5)
              .foregroundStyle(.secondary)
              .lineLimit(2)
            Button("Retry") { audio.startIfNeeded() }
              .buttonStyle(.link)
              .font(.system(size: 10.5, weight: .semibold, design: .rounded))
          }
        }
      }

      Spacer()

      Button {
        store.toggleEnabled()
      } label: {
        Image(systemName: store.enabled ? "power" : "poweroff")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(store.enabled ? Palette.accent : Color.secondary)
          .frame(width: 26, height: 26)
          .glassCircle()
      }
      .buttonStyle(.plain)
      .help(store.enabled ? "Bypass EQ" : "Enable EQ")

      Menu {
        Button("Rename…") {
          renameTarget = profile
          renameText = profile.name
        }
        Button("Icon…") { state.iconTarget = profile.id }
        Button("Duplicate") {
          var copy = profile
          copy.id = UUID()
          copy.name += " copy"
          copy.createdAt = Date()
          store.add(copy)
        }
        // Resets only the equalizer that plays; the other one is kept.
        switch profile.mode {
        case .graphic:
          Button("Reset Bands") {
            var reset = profile
            reset.gains = Array(repeating: 0, count: 10)
            reset.preamp = 0
            store.update(reset)
          }
        case .parametric:
          Button("Reset Filters") {
            var reset = profile
            reset.setFilters(Profile.flat().bandFilters)
            reset.preamp = 0
            reset.isAutoEQ = false
            store.update(reset)
          }
        }
        Divider()
        Button("Browse AutoEQ Library…") { state.showBrowser = true }
        Button("Import AutoEQ File…") { showImporter = true }
        Button("Paste AutoEQ") { pasteAutoEQ() }
        Divider()
        Button("Delete Profile", role: .destructive) { store.delete(profile.id) }
          .disabled(store.profiles.count <= 1)
        Divider()
        Button("Quit MiniEQ") { NSApp.terminate(nil) }
      } label: {
        Image(systemName: "ellipsis")
          .font(.system(size: 13, weight: .bold))
          .foregroundStyle(.primary)
          .frame(width: 26, height: 26)
          .glassCircle()
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .frame(width: 26)
    }
  }

  // MARK: - Profiles

  private var profileRow: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Text("PROFILES")
          .roundedFont(10, weight: .bold)
          .tracking(0.6)
          .foregroundStyle(.secondary)
        Spacer()
        Text("drag to reorder · click the menu bar icon to cycle")
          .roundedFont(10)
          .foregroundStyle(.secondary)
      }

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ProfileChips(store: store,
                       onRename: { item in
                         renameTarget = item
                         renameText = item.name
                       },
                       onIcon: { state.iconTarget = $0 })

          Button {
            var fresh = Profile.flat(named: "New Profile")
            fresh.gains = Array(repeating: 0, count: 10)
            store.add(fresh)
            renameTarget = fresh
            renameText = fresh.name
          } label: {
            Image(systemName: "plus")
              .font(.system(size: 11, weight: .bold))
              .foregroundStyle(.primary)
              .frame(width: 24, height: 24)
              .glassCircle()
          }
          .buttonStyle(.plain)

          Button {
            state.showBrowser = true
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .bold))
              Text("AutoEQ").roundedFont(11, weight: .semibold)
            }
            .foregroundStyle(Palette.accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Capsule().fill(Palette.accent.opacity(0.12)))
            .overlay(Capsule().strokeBorder(Palette.accent.opacity(0.6), lineWidth: 0.8))
          }
          .buttonStyle(.plain)
        }
        .padding(.vertical, 1)
      }
      .frame(height: 30)
    }
  }

  // MARK: - Equalizer

  /// Tabs for the profile's two equalizers. The selected tab is the one that
  /// plays; editing one never changes the other.
  private var equalizer: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Picker("Equalizer", selection: mode) {
          Text("10 Bands").tag(EQMode.graphic)
          Text("Expert").tag(EQMode.parametric)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("The equalizer that plays. Each one keeps its own settings.")

        Spacer()

        if profile.mode == .parametric {
          let count = profile.expertFilters.count
          Text(count == 1 ? "1 filter" : "\(count) filters")
            .roundedFont(10)
            .foregroundStyle(.secondary)
          Button(action: addFilter) {
            Label("Filter", systemImage: "plus")
              .font(.system(size: 11, weight: .semibold, design: .rounded))
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
          .tint(Palette.accent)
          .disabled(count >= EQProcessor.maxSections)
        }
      }
      .frame(height: 24)

      switch profile.mode {
      case .graphic: faderCard
      case .parametric: ExpertTable(store: store, hovered: $hoveredFilter)
      }
    }
  }

  /// The dots on the curve: every band, or every Expert filter in stored order.
  private var markers: [EQFilter] {
    profile.mode == .graphic ? profile.bandFilters : profile.expertFilters
  }

  private var mode: Binding<EQMode> {
    Binding(
      get: { store.selected.mode },
      set: { newMode in
        var updated = store.selected
        updated.setMode(newMode)
        store.update(updated)
      }
    )
  }

  /// Height of the band row: the dB values and labels take about 40 pt, the
  /// faders the rest (twice the travel they had in the original 128 pt row).
  private static let faderRowHeight: CGFloat = 216

  private var faderCard: some View {
    HStack(alignment: .bottom, spacing: 2) {
      ForEach(0..<10, id: \.self) { index in
        BandFader(label: EQBand.labels[index],
                  value: profile.gains[safe: index] ?? 0,
                  range: -15...15,
                  highlighted: hoveredFilter == index,
                  onHover: { inside in
                    if inside { hoveredFilter = index } else if hoveredFilter == index { hoveredFilter = nil }
                  }) { value in
          var updated = store.selected
          updated.setGain(value, at: index)
          store.update(updated)
        }
      }
    }
    .frame(height: Self.faderRowHeight)
    .padding(.horizontal, 2)
    .padding(.top, 6)
    .padding(.bottom, 4)
    .glassCard(cornerRadius: 16)
  }

  private func addFilter() {
    var updated = store.selected
    var list = updated.expertFilters
    list.append(EQFilter(type: .peak, frequency: 1_000, gain: 0, q: 1))
    updated.setFilters(list)
    store.update(updated)
  }

  // MARK: - Actions

  private func handleImport(_ result: Result<[URL], Error>) {
    switch result {
    case .success(let urls):
      guard let url = urls.first else { return }
      let accessing = url.startAccessingSecurityScopedResource()
      defer { if accessing { url.stopAccessingSecurityScopedResource() } }
      do {
        let text = try String(contentsOf: url, encoding: .utf8)
        let preset = try AutoEQParser.parse(text)
        let name = url.deletingPathExtension().lastPathComponent
        store.add(Profile.fromAutoEQ(preset, name: name))
      } catch {
        errorMessage = error.localizedDescription
      }
    case .failure(let error):
      errorMessage = error.localizedDescription
    }
  }

  private func pasteAutoEQ() {
    guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
      errorMessage = "The clipboard is empty."
      return
    }
    do {
      let preset = try AutoEQParser.parse(text)
      store.add(Profile.fromAutoEQ(preset, name: "Pasted AutoEQ"))
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

/// Preamp fader and value, with the automatic-headroom checkbox.
struct PreampRow: View {
  @ObservedObject var store: ProfileStore

  var body: some View {
    let auto = store.autoPreamp
    let value = store.playing.preamp
    HStack(spacing: 8) {
      Text("Preamp").roundedFont(11, weight: .medium).foregroundStyle(.secondary)
      Fader(value: value, range: -24...12, vertical: false, onChange: set)
        .frame(height: 22)
        .disabled(auto)
        .opacity(auto ? 0.45 : 1)
        .accessibilityLabel("Preamp")
      EditableDB(value: value, range: -24...12, width: 44, fontSize: 10, onChange: set)
        .disabled(auto)
      Text("dB").roundedFont(10.5).foregroundStyle(.secondary)
      Toggle("Auto", isOn: $store.autoPreamp)
        .toggleStyle(.checkbox)
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .help("Keep the preamp at minus the curve's highest boost, so boosts never clip")
    }
    .padding(.horizontal, 2)
  }

  private func set(_ value: Double) {
    var updated = store.selected
    updated.preamp = value
    store.update(updated)
  }
}

