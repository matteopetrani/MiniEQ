import SwiftUI

/// Parametric editor for the selected profile: one row per filter with its
/// type, frequency, Q and gain, the same table autoeq.app shows for
/// "eqMac (Expert Equalizer)".
struct ExpertView: View {
  @ObservedObject var store: ProfileStore
  var onClose: () -> Void

  private var filters: [EQFilter] { store.selected.expertFilters }

  /// Rows in autoeq.app's order: high-pass, low shelf, peaks and notches by
  /// frequency, high shelf, low-pass. Each keeps its index into the stored list.
  /// The order is fixed while editing, so a row never jumps away from the
  /// field being changed; it is recomputed when filters are added or removed,
  /// the profile changes, or the view reopens.
  @State private var order: [Int] = []

  private func resort() {
    order = filters.indices.sorted {
      let a = filters[$0], b = filters[$1]
      return (a.type.rowRank, a.frequency) < (b.type.rowRank, b.frequency)
    }
  }

  private enum Column {
    static let type: CGFloat = 92
    static let frequency: CGFloat = 62
    static let q: CGFloat = 48
    static let gain: CGFloat = 56
    static let remove: CGFloat = 20
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      header
      CurveView(profile: store.playing, enabled: store.enabled, height: 72)
      table
      PreampRow(store: store)
    }
    .padding(16)
    .onExitCommand { onClose() }
    .onAppear(perform: resort)
    .onChange(of: filters.count) { _, _ in resort() }
    .onChange(of: store.selectedID) { _, _ in resort() }
  }

  // MARK: - Header

  private var header: some View {
    HStack(spacing: 10) {
      Button(action: onClose) {
        Image(systemName: "chevron.left")
          .font(.system(size: 12, weight: .bold))
          .foregroundStyle(.primary)
          .frame(width: 26, height: 26)
          .glassCircle()
      }
      .buttonStyle(.plain)
      .help("Back")

      VStack(alignment: .leading, spacing: 1) {
        Text("Expert").roundedFont(14, weight: .bold)
        Text(store.selected.name)
          .roundedFont(10.5)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }

      Spacer()

      Button(action: addFilter) {
        Label("Filter", systemImage: "plus")
          .font(.system(size: 11, weight: .semibold, design: .rounded))
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .tint(Palette.accent)
      .disabled(filters.count >= EQProcessor.maxSections)
    }
  }

  // MARK: - Table

  private var table: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Text("Type").frame(width: Column.type, alignment: .leading)
        Text("Freq (Hz)").frame(width: Column.frequency)
        Text("Q").frame(width: Column.q)
        Text("Gain (dB)").frame(width: Column.gain)
        Color.clear.frame(width: Column.remove, height: 1)
      }
      .roundedFont(10, weight: .semibold)
      .foregroundStyle(.secondary)
      .padding(.bottom, 6)

      Divider()

      if filters.isEmpty {
        Text("No filters. Add one with + Filter.")
          .roundedFont(11)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView(.vertical, showsIndicators: true) {
          VStack(spacing: 2) {
            ForEach(order.filter { filters.indices.contains($0) }, id: \.self) { index in
              row(index)
            }
          }
          .padding(.top, 4)
        }
      }
    }
    .padding(10)
    .frame(maxHeight: .infinity)
    .glassCard(cornerRadius: 14)
  }

  private func row(_ index: Int) -> some View {
    let filter = filters[index]
    return HStack(spacing: 6) {
      Menu {
        ForEach(BandType.allCases, id: \.self) { type in
          Button(type.displayName) { change(index) { $0.type = type } }
        }
      } label: {
        Text(filter.type.displayName)
          .roundedFont(11, weight: .medium)
          .foregroundStyle(.primary)
      }
      .menuStyle(.borderlessButton)
      .fixedSize()
      .frame(width: Column.type, alignment: .leading)

      EditableNumber(value: filter.frequency, range: 10...22_000, decimals: 0,
                     width: 54, fontSize: 11) { value in
        change(index) { $0.frequency = value }
      }
      .frame(width: Column.frequency)

      EditableNumber(value: filter.q, range: 0.1...20, decimals: 2,
                     width: 42, fontSize: 11) { value in
        change(index) { $0.q = value }
      }
      .frame(width: Column.q)

      Group {
        if filter.type.usesGain {
          EditableNumber(value: filter.gain, range: -24...24, decimals: 1, signed: true,
                         width: 48, fontSize: 11) { value in
            change(index) { $0.gain = value }
          }
        } else {
          Text("–").roundedFont(11).foregroundStyle(.secondary)
        }
      }
      .frame(width: Column.gain)

      Button {
        removeFilter(index)
      } label: {
        Image(systemName: "minus.circle")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.secondary)
          .frame(width: Column.remove, height: 20)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Remove filter")
    }
    .padding(.vertical, 2)
  }

  // MARK: - Editing

  private func change(_ index: Int, _ mutate: (inout EQFilter) -> Void) {
    var list = filters
    guard list.indices.contains(index) else { return }
    mutate(&list[index])
    commit(list)
  }

  private func removeFilter(_ index: Int) {
    var list = filters
    guard list.indices.contains(index) else { return }
    list.remove(at: index)
    commit(list)
  }

  private func addFilter() {
    var list = filters
    list.append(EQFilter(type: .peak, frequency: 1_000, gain: 0, q: 1))
    commit(list)
  }

  private func commit(_ list: [EQFilter]) {
    var profile = store.selected
    profile.setFilters(list)
    store.update(profile)
  }
}

extension BandType {
  /// Position of a filter type in the expert table: the shelves frame the peaks.
  var rowRank: Int {
    switch self {
    case .highPass: return 0
    case .lowShelf: return 1
    case .peak, .notch: return 2
    case .highShelf: return 3
    case .lowPass: return 4
    }
  }

  /// Notch, low-pass and high-pass filters have no gain.
  var usesGain: Bool {
    switch self {
    case .peak, .lowShelf, .highShelf: return true
    case .notch, .lowPass, .highPass: return false
    }
  }
}
