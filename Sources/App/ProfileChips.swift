import SwiftUI

/// The row of profile chips. Click selects; dragging a chip sideways reorders
/// the profiles (the order the menu bar click cycles through); the context
/// menu has the profile's actions (`ProfileMenuItems`) and Move Left/Right.
struct ProfileChips: View {
  @ObservedObject var store: ProfileStore
  var onRename: (Profile) -> Void
  var onIcon: (UUID) -> Void

  private static let spacing: CGFloat = 6
  private static let space = "profileChips"

  /// Layout frames of the chips, in the row's coordinate space.
  @State private var frames: [UUID: CGRect] = [:]
  @State private var drag: Drag?
  /// A drag ends with a mouse-up on the chip; this keeps it from also selecting.
  @State private var ignoreTapsUntil = Date.distantPast

  private struct Drag {
    let id: UUID
    let from: Int
    var translation: CGFloat
    /// Frames when the drag began: offsets don't move the layout, so these stay valid.
    let frames: [UUID: CGRect]
  }

  var body: some View {
    HStack(spacing: Self.spacing) {
      ForEach(Array(store.profiles.enumerated()), id: \.element.id) { index, item in
        let dragged = drag?.id == item.id
        let shift = shift(for: item, at: index)
        ProfileChip(profile: item, selected: item.id == store.selectedID) {
          guard drag == nil, Date() >= ignoreTapsUntil else { return }
          store.select(item.id)
        }
        .background(GeometryReader { proxy in
          Color.clear.preference(key: ChipFrames.self,
                                 value: [item.id: proxy.frame(in: .named(Self.space))])
        })
        .scaleEffect(dragged ? 1.04 : 1)
        .shadow(color: .black.opacity(dragged ? 0.18 : 0), radius: 6, y: 2)
        .offset(x: shift + (dragged ? drag?.translation ?? 0 : 0))
        .animation(.snappy(duration: 0.18), value: shift)
        .zIndex(dragged ? 1 : 0)
        .simultaneousGesture(dragGesture(for: item, at: index))
        .contextMenu {
          ProfileMenuItems(store: store, profile: item, onRename: onRename, onIcon: onIcon)
          Divider()
          Button("Move Left") { move(item.id, to: index - 1) }
            .disabled(index == 0)
          Button("Move Right") { move(item.id, to: index + 1) }
            .disabled(index == store.profiles.count - 1)
        }
        .help("Drag to reorder")
      }
    }
    .coordinateSpace(name: Self.space)
    .onPreferenceChange(ChipFrames.self) { frames = $0 }
  }

  private func dragGesture(for item: Profile, at index: Int) -> some Gesture {
    DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.space))
      .onChanged { value in
        if drag == nil {
          drag = Drag(id: item.id, from: index, translation: 0, frames: frames)
        }
        drag?.translation = value.translation.width
      }
      .onEnded { _ in
        guard let current = drag else { return }
        ignoreTapsUntil = Date().addingTimeInterval(0.3)
        withAnimation(.snappy(duration: 0.22)) {
          store.move(current.id, to: target(of: current))
          drag = nil
        }
      }
  }

  /// Where the dragged chip would land: the number of other chips whose
  /// centre lies left of the dragged chip's centre.
  private func target(of drag: Drag) -> Int {
    guard let frame = drag.frames[drag.id] else { return drag.from }
    let centre = frame.midX + drag.translation
    return store.profiles.filter { other in
      other.id != drag.id && (drag.frames[other.id]?.midX ?? .infinity) < centre
    }.count
  }

  /// How far a chip slides aside to make room for the dragged one.
  private func shift(for item: Profile, at index: Int) -> CGFloat {
    guard let drag = drag, item.id != drag.id else { return 0 }
    let target = target(of: drag)
    let room = (drag.frames[drag.id]?.width ?? 0) + Self.spacing
    if drag.from < target, index > drag.from, index <= target { return -room }
    if target < drag.from, index >= target, index < drag.from { return room }
    return 0
  }

  private func move(_ id: UUID, to index: Int) {
    withAnimation(.snappy(duration: 0.22)) { store.move(id, to: index) }
  }
}

private struct ChipFrames: PreferenceKey {
  static var defaultValue: [UUID: CGRect] = [:]
  static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
    value.merge(nextValue()) { $1 }
  }
}
