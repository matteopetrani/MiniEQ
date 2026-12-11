import SwiftUI

/// The Expert equalizer of the selected profile: one row per filter with its
/// type, frequency, Q and gain, the same table autoeq.app shows for
/// "eqMac (Expert Equalizer)".
///
/// The values can be edited from the keyboard alone: ⇥ keeps the value being
/// edited and opens the next field (frequency, Q, gain, then the next row),
/// ⇧⇥ the previous one, wrapping around at the ends. With no field open, ⇥
/// opens the first one and ⇧⇥ the last.
struct ExpertTable: View {
  @ObservedObject var store: ProfileStore
  /// The filter under the pointer here or on the curve (index into the stored list).
  @Binding var hovered: Int?

  private var filters: [EQFilter] { store.selected.expertFilters }

  /// Rows in autoeq.app's order: high-pass, low shelf, peaks and notches by
  /// frequency, high shelf, low-pass. Each keeps its index into the stored list.
  /// The order is fixed while editing, so a row never jumps away from the
  /// field being changed (nor does the ⇥ order); it is recomputed when filters
  /// are added or removed, the profile changes, or the table reappears.
  @State private var order: [Int] = []

  /// The number field being edited, or the one ⇥ just asked to open.
  @State private var focus: Field?

  private struct Field: Hashable {
    enum Kind { case frequency, q, gain }
    /// Index into the stored filter list.
    let index: Int
    let kind: Kind
  }

  private enum Width {
    static let type: CGFloat = 92
    static let frequency: CGFloat = 62
    static let q: CGFloat = 48
    static let gain: CGFloat = 56
    static let remove: CGFloat = 20
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Text("Type").frame(width: Width.type, alignment: .leading)
        Text("Freq (Hz)").frame(width: Width.frequency)
        Text("Q").frame(width: Width.q)
        Text("Gain (dB)").frame(width: Width.gain)
        Color.clear.frame(width: Width.remove, height: 1)
      }
      .roundedFont(10, weight: .semibold)
      .foregroundStyle(.secondary)
      .padding(.bottom, 5)

      Divider()

      if filters.isEmpty {
        Text("No filters. Add one with + Filter.")
          .roundedFont(11)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity)
          .frame(height: 60)
      } else {
        ScrollViewReader { proxy in
          ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 0) {
              ForEach(rows, id: \.self) { index in
                row(index)
              }
            }
            .padding(.top, Self.listInset)
          }
          // Ideally every row shows: the panel grows to fit them. Only when
          // the screen is too short does the list shrink and scroll.
          .frame(minHeight: min(listHeight, 4 * Self.rowHeight),
                 idealHeight: listHeight,
                 maxHeight: listHeight)
          // Keep the field being edited in view as ⇥ moves through a long list.
          .onChange(of: focus) { _, field in
            guard let field = field else { return }
            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(field.index) }
          }
        }
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .glassCard(cornerRadius: 16)
    .background(TabKeyCatcher { forward in enter(forward: forward) })
    .onAppear(perform: resort)
    .onChange(of: filters.count) { _, _ in resort() }
    .onChange(of: store.selectedID) { _, _ in resort() }
  }

  private var rows: [Int] { order.filter { filters.indices.contains($0) } }

  private static let rowHeight: CGFloat = 20
  private static let listInset: CGFloat = 3

  /// Height of every row, unscrolled.
  private var listHeight: CGFloat {
    CGFloat(max(rows.count, filters.count)) * Self.rowHeight + Self.listInset
  }

  private func resort() {
    let list = filters
    order = list.indices.sorted {
      let a = list[$0], b = list[$1]
      return (a.type.rowRank, a.frequency) < (b.type.rowRank, b.frequency)
    }
    // Indices may now point at other filters.
    focus = nil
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
      .frame(width: Width.type, alignment: .leading)

      number(Field(index: index, kind: .frequency), value: filter.frequency,
             range: 10...22_000, decimals: 0, width: 54) { $0.frequency = $1 }
        .frame(width: Width.frequency)

      number(Field(index: index, kind: .q), value: filter.q,
             range: 0.1...20, decimals: 2, width: 42) { $0.q = $1 }
        .frame(width: Width.q)

      Group {
        if filter.type.usesGain {
          number(Field(index: index, kind: .gain), value: filter.gain,
                 range: -24...24, decimals: 1, signed: true, width: 48) { $0.gain = $1 }
        } else {
          Text("–").roundedFont(11).foregroundStyle(.secondary)
        }
      }
      .frame(width: Width.gain)

      Button {
        removeFilter(index)
      } label: {
        Image(systemName: "minus.circle")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.secondary)
          .frame(width: Width.remove, height: 18)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Remove filter")
    }
    .frame(height: Self.rowHeight)
    .background(
      RoundedRectangle(cornerRadius: 5, style: .continuous)
        .fill(Palette.accent.opacity(hovered == index ? 0.12 : 0))
        .padding(.horizontal, -4)
    )
    .contentShape(Rectangle())
    .onHover { inside in
      if inside { hovered = index } else if hovered == index { hovered = nil }
    }
  }

  private func number(_ field: Field, value: Double, range: ClosedRange<Double>,
                      decimals: Int, signed: Bool = false, width: CGFloat,
                      set: @escaping (inout EQFilter, Double) -> Void) -> some View {
    EditableNumber(value: value, range: range, decimals: decimals, signed: signed,
                   width: width, fontSize: 11,
                   focusRequest: focus == field,
                   onTab: { forward in advance(from: field, forward: forward) },
                   onEditingChanged: { editing in
                     if editing { focus = field } else if focus == field { focus = nil }
                   },
                   onChange: { newValue in change(field.index) { set(&$0, newValue) } })
  }

  // MARK: - Keyboard

  /// The number fields in ⇥ order: row by row as shown, left to right.
  private var tabOrder: [Field] {
    let list = filters
    return rows.flatMap { index -> [Field] in
      var fields = [Field(index: index, kind: .frequency), Field(index: index, kind: .q)]
      if list[index].type.usesGain { fields.append(Field(index: index, kind: .gain)) }
      return fields
    }
  }

  private func advance(from field: Field, forward: Bool) {
    let fields = tabOrder
    guard let at = fields.firstIndex(of: field) else {
      focus = forward ? fields.first : fields.last
      return
    }
    focus = fields[(at + (forward ? 1 : fields.count - 1)) % fields.count]
  }

  /// ⇥ with no field open. If one is about to open (keys pressed in quick
  /// succession), move on from it rather than starting over.
  private func enter(forward: Bool) {
    if let focus = focus {
      advance(from: focus, forward: forward)
    } else {
      let fields = tabOrder
      focus = forward ? fields.first : fields.last
    }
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
