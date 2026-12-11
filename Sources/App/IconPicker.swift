import AppKit
import SwiftUI

/// Picks a profile's icon from the icon library: a row per stored icon (click
/// to use it, ⊖ to delete the file), "No Icon", and "+ File…" to import one.
/// A native menu can't hold a button beside an item, hence a panel screen.
struct IconPicker: View {
  @ObservedObject var store: ProfileStore
  let profileID: UUID
  var onClose: () -> Void

  @State private var library: [String] = []
  @State private var pendingDelete: String?
  @State private var errorMessage: String?

  private var profile: Profile? { store.profiles.first { $0.id == profileID } }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      header
      list
      Text("Only the icon's shape is used: it takes the menu bar's colour. SVG or PDF with a transparent background work best.")
        .roundedFont(10)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(16)
    .onExitCommand { onClose() }
    .onAppear(perform: reload)
    .alert(deleteTitle, isPresented: Binding(
      get: { pendingDelete != nil },
      set: { if !$0 { pendingDelete = nil } }
    )) {
      Button("Delete", role: .destructive) {
        if let file = pendingDelete { delete(file) }
        pendingDelete = nil
      }
      Button("Cancel", role: .cancel) { pendingDelete = nil }
    } message: {
      Text(deleteMessage)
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
        Text("Icon").roundedFont(14, weight: .bold)
        Text(profile?.name ?? "")
          .roundedFont(10.5)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }

      Spacer()

      Button(action: chooseFile) {
        Label("File…", systemImage: "plus")
          .font(.system(size: 11, weight: .semibold, design: .rounded))
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .tint(Palette.accent)
    }
  }

  // MARK: - List

  private var list: some View {
    ScrollView(.vertical, showsIndicators: true) {
      VStack(spacing: 2) {
        IconRow(title: "No Icon", selected: profile?.iconFile == nil, onSelect: { assign(nil) }) {
          Image(systemName: "circle.slash")
            .font(.system(size: 13, weight: .regular))
        }

        Divider().padding(.vertical, 4)

        if library.isEmpty {
          Text("No icons yet. Add one with + File…")
            .roundedFont(11)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        } else {
          ForEach(library, id: \.self) { file in
            IconRow(title: ProfileIcons.displayName(file),
                    selected: profile?.iconFile == file,
                    onSelect: { assign(file) },
                    onDelete: { requestDelete(file) }) {
              ProfileIconView(file: file, size: 18)
            }
          }
        }
      }
      .padding(6)
    }
    .frame(maxHeight: .infinity)
    .glassCard(cornerRadius: 14)
  }

  // MARK: - Actions

  private func reload() {
    library = ProfileIcons.all()
  }

  private func assign(_ file: String?) {
    guard var target = profile, target.iconFile != file else { return }
    target.iconFile = file
    store.update(target)
  }

  private func chooseFile() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = ProfileIcons.allowedTypes
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.message = "Choose an icon for “\(profile?.name ?? "this profile")”. An SVG or PDF with a transparent background works best; only its shape is used."
    panel.prompt = "Use Icon"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let file = try ProfileIcons.importIcon(from: url)
      reload()
      assign(file)
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func users(of file: String) -> [Profile] {
    store.profiles.filter { $0.iconFile == file }
  }

  /// An icon no profile uses goes at once; one in use asks first.
  private func requestDelete(_ file: String) {
    if users(of: file).isEmpty {
      delete(file)
    } else {
      pendingDelete = file
    }
  }

  private func delete(_ file: String) {
    for var user in users(of: file) {
      user.iconFile = nil
      store.update(user)
    }
    do {
      try ProfileIcons.delete(file)
    } catch {
      errorMessage = error.localizedDescription
    }
    reload()
  }

  private var deleteTitle: String {
    "Delete “\(pendingDelete.map(ProfileIcons.displayName) ?? "")”?"
  }

  private var deleteMessage: String {
    guard let file = pendingDelete else { return "" }
    let names = users(of: file).map(\.name)
    let who = names.count == 1 ? "“\(names[0])” uses it" : "\(names.count) profiles use it"
    return "\(who) and will have no icon. The original file you imported is not affected."
  }
}

/// One row: icon, name, a checkmark when selected, and an optional ⊖ on the right.
private struct IconRow<Icon: View>: View {
  let title: String
  let selected: Bool
  let onSelect: () -> Void
  var onDelete: (() -> Void)? = nil
  @ViewBuilder let icon: () -> Icon

  @State private var hovering = false

  var body: some View {
    HStack(spacing: 8) {
      Button(action: onSelect) {
        HStack(spacing: 10) {
          icon()
            .foregroundStyle(selected ? Palette.accent : Color.primary)
            .frame(width: 22, height: 22)
          Text(title)
            .roundedFont(11.5, weight: selected ? .semibold : .medium)
            .foregroundStyle(.primary)
            .lineLimit(1)
          Spacer(minLength: 4)
          if selected {
            Image(systemName: "checkmark")
              .font(.system(size: 11, weight: .bold))
              .foregroundStyle(Palette.accent)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if let onDelete = onDelete {
        Button(action: onDelete) {
          Image(systemName: "minus.circle")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Delete this icon file")
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 5)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(selected ? Palette.accent.opacity(0.12)
                       : (hovering ? Color.primary.opacity(0.06) : Color.clear))
    )
    .onHover { hovering = $0 }
  }
}
