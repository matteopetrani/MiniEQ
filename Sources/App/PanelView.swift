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
  @ObservedObject var updates = UpdateChecker.shared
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
          .padding(10)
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
    VStack(alignment: .leading, spacing: 10) {
      topRow
      profilesModule
      equalizerModule
      PreampModule(store: store)
    }
    .glassGroup()
  }

  // MARK: - Top row

  /// Like Control Center's first row: a wide module with the main switch, and
  /// two square buttons.
  private var topRow: some View {
    HStack(spacing: 10) {
      statusModule
      SquareTile(title: "AutoEQ", systemImage: "magnifyingglass") { state.showBrowser = true }
        .help("Browse the AutoEQ headphone library")
      importTile
    }
    .frame(height: Self.topRowHeight)
  }

  static let topRowHeight: CGFloat = 64

  private var statusModule: some View {
    HStack(spacing: 10) {
      Button {
        store.toggleEnabled()
      } label: {
        Image(systemName: "power")
          .font(.system(size: 13, weight: .semibold))
          .frame(width: 30, height: 30)
          .controlCircle(on: store.enabled)
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .help(store.enabled ? "Bypass EQ" : "Enable EQ")

      VStack(alignment: .leading, spacing: 1) {
        Text("MiniEQ").moduleTitle()
        if audio.isRunning {
          Text(store.enabled ? profile.name : "Bypassed")
            .panelFont(11)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else {
          // Only when something needs attention: connecting, or an error.
          HStack(spacing: 4) {
            Text(audio.message)
              .panelFont(11)
              .foregroundStyle(.secondary)
              .lineLimit(1)
            Button("Retry") { audio.startIfNeeded() }
              .buttonStyle(.link)
              .font(.system(size: 11, weight: .semibold))
          }
          .help(audio.message)
        }
      }

      Spacer(minLength: 0)
      moreMenu
    }
    .padding(.leading, 12)
    .padding(.trailing, 6)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .glassCard()
  }

  /// App-level commands only: the profile actions live with the profiles,
  /// and the AutoEQ library and import have their own buttons.
  private var moreMenu: some View {
    Menu {
      if let release = updates.available {
        Button("Download MiniEQ \(release.version)…") {
          NSWorkspace.shared.open(release.page)
          onClose()
        }
        Divider()
      }
      Button("Quit MiniEQ") { NSApp.terminate(nil) }
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.secondary)
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .frame(width: 26, height: 26)
    .overlay(alignment: .topTrailing) {
      // An update is waiting: a dot, like a badge, on the menu that offers it.
      if updates.available != nil {
        Circle().fill(Palette.accent).frame(width: 7, height: 7).allowsHitTesting(false)
      }
    }
    .help(updates.available.map { "MiniEQ \($0.version) is available" } ?? "More")
  }

  /// Import from a file or from the clipboard, as a square tile.
  private var importTile: some View {
    Menu {
      Button("From File…") { showImporter = true }
      Button("Paste from Clipboard") { pasteAutoEQ() }
    } label: {
      SquareTileLabel(title: "Import", systemImage: "square.and.arrow.down")
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .frame(width: 64, height: Self.topRowHeight)
    .help("Import an AutoEQ ParametricEQ.txt file, or paste its text")
  }

  // MARK: - Profiles

  private var profilesModule: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline) {
        Text("Profiles").moduleTitle()
        Spacer()
        Menu {
          ProfileMenuItems(store: store, profile: profile,
                           onRename: startRename, onIcon: { state.iconTarget = $0 })
        } label: {
          Image(systemName: "ellipsis")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 26, height: 18)
        .help("\(profile.name): rename, icon, duplicate, reset, delete")
      }

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ProfileChips(store: store,
                       onRename: startRename,
                       onIcon: { state.iconTarget = $0 })

          Button {
            var fresh = Profile.flat(named: "New Profile")
            fresh.gains = Array(repeating: 0, count: 10)
            store.add(fresh)
            renameTarget = fresh
            renameText = fresh.name
          } label: {
            Image(systemName: "plus")
              .font(.system(size: 11, weight: .semibold))
              .frame(width: 26, height: 26)
              .controlCircle()
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .help("New profile")
        }
        .padding(.vertical, 1)
      }
      .frame(height: 28)
    }
    .padding(12)
    .glassCard()
  }

  private func startRename(_ item: Profile) {
    renameTarget = item
    renameText = item.name
  }

  // MARK: - Equalizer

  /// The curve, then the tabs for the profile's two equalizers and the one
  /// selected. The selected tab is the one that plays; editing one never
  /// changes the other.
  private var equalizerModule: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Text("Equalizer").moduleTitle()
        Spacer()
        if profile.mode == .parametric {
          let count = profile.expertFilters.count
          Text(count == 1 ? "1 filter" : "\(count) filters")
            .panelFont(11)
            .foregroundStyle(.secondary)
          Button(action: addFilter) {
            Image(systemName: "plus")
              .font(.system(size: 10, weight: .semibold))
              .frame(width: 22, height: 22)
              .controlCircle()
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .disabled(count >= EQProcessor.maxSections)
          .help("Add filter")
        }
        Picker("Equalizer", selection: mode) {
          Text("10 Bands").tag(EQMode.graphic)
          Text("Expert").tag(EQMode.parametric)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .help("The equalizer that plays. Each one keeps its own settings.")
      }
      .frame(height: 22)

      CurveView(profile: store.playing, enabled: store.enabled, height: 100,
                spectrum: audio.spectrum, markers: markers, hovered: $hoveredFilter)

      switch profile.mode {
      case .graphic: faders
      case .parametric: ExpertTable(store: store, hovered: $hoveredFilter)
      }
    }
    .padding(12)
    .glassCard()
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

  /// Height of the band row: dB values, faders and labels.
  private static let faderRowHeight: CGFloat = 200

  private var faders: some View {
    HStack(alignment: .bottom, spacing: 0) {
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

/// The preamp as a Control Center slider module: title and value on top, the
/// automatic-headroom switch on the right.
struct PreampModule: View {
  @ObservedObject var store: ProfileStore

  var body: some View {
    let auto = store.autoPreamp
    let value = store.playing.preamp
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Text("Preamp").moduleTitle()
        Spacer()
        EditableDB(value: value, range: -24...12, width: 44, fontSize: 11, onChange: set)
          .disabled(auto)
        Text("dB").panelFont(11).foregroundStyle(.secondary)
        Toggle("Auto", isOn: $store.autoPreamp)
          .toggleStyle(.switch)
          .controlSize(.mini)
          .labelsHidden()
          .padding(.leading, 6)
        Text("Auto").panelFont(11).foregroundStyle(.secondary)
      }
      .help("Auto keeps the preamp at minus the curve's highest boost, so boosts never clip")
      // Like the band faders, lying down: the fill starts at 0 dB.
      Fader(value: value, range: -24...12, vertical: false, onChange: set)
        .disabled(auto)
        .opacity(auto ? 0.55 : 1)
        .accessibilityLabel("Preamp")
    }
    .padding(12)
    .glassCard()
  }

  private func set(_ value: Double) {
    var updated = store.selected
    updated.preamp = value
    store.update(updated)
  }
}

/// A square Control Center button ("Stage Manager"): a glyph over a label.
struct SquareTile: View {
  let title: String
  let systemImage: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      SquareTileLabel(title: title, systemImage: systemImage)
    }
    .buttonStyle(.plain)
  }
}

struct SquareTileLabel: View {
  let title: String
  let systemImage: String

  var body: some View {
    VStack(spacing: 5) {
      Image(systemName: systemImage)
        .font(.system(size: 17, weight: .regular))
        .frame(height: 20)
      Text(title).panelFont(11, weight: .medium)
    }
    .frame(width: 64, height: PanelView.topRowHeight)
    .glassCard(interactive: true)
    .contentShape(RoundedRectangle(cornerRadius: Metrics.moduleRadius, style: .continuous))
  }
}

/// What can be done to one profile: the Profiles "…" menu (for the selected
/// one) and each chip's context menu.
struct ProfileMenuItems: View {
  @ObservedObject var store: ProfileStore
  let profile: Profile
  var onRename: (Profile) -> Void
  var onIcon: (UUID) -> Void

  var body: some View {
    Button("Rename…") { onRename(profile) }
    Button("Icon…") { onIcon(profile.id) }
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
    Button("Delete Profile", role: .destructive) { store.delete(profile.id) }
      .disabled(store.profiles.count <= 1)
  }
}
