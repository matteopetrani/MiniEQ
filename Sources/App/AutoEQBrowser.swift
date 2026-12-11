import SwiftUI

/// Searchable browser for the embedded AutoEQ catalog.
struct AutoEQBrowser: View {
  @ObservedObject var store: ProfileStore
  var onClose: () -> Void

  @State private var query = ""
  @State private var results: [AutoEQProfile] = []
  @State private var totalShown = 0
  @FocusState private var searchFocused: Bool

  private let suggestions = ["HD 600", "AirPods Pro", "Moondrop", "DT 770"]

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      header
      searchField

      if !AutoEQCatalog.isAvailable {
        message("The AutoEQ catalog is missing from this build.",
                detail: "Run scripts/fetch-autoeq-catalog.py and rebuild.")
      } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
        emptyState
      } else if results.isEmpty {
        message("No matches for \"\(query)\"",
                detail: "Try a shorter model name, a brand, or a measurement source.")
      } else {
        resultList
      }

      Spacer(minLength: 0)
      footer
    }
    .padding(16)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear {
      searchFocused = true
      refresh()
    }
    .onChange(of: query) { _ in refresh() }
    .onExitCommand {
      if query.isEmpty { onClose() } else { query = "" }
    }
  }

  // MARK: - Pieces

  private var header: some View {
    HStack(spacing: 10) {
      Button(action: onClose) {
        Image(systemName: "chevron.left")
          .font(.system(size: 11, weight: .bold))
          .foregroundStyle(.secondary)
          .frame(width: 24, height: 24)
          .glassCircle()
      }
      .buttonStyle(.plain)
      .help("Back to the equalizer")

      VStack(alignment: .leading, spacing: 1) {
        Text("AutoEQ Library").roundedFont(13.5, weight: .bold)
        Text(AutoEQCatalog.isAvailable
             ? "\(AutoEQCatalog.count.formatted()) measurements from AutoEq"
             : "Catalog unavailable")
          .roundedFont(9.5)
          .foregroundStyle(.secondary)
      }

      Spacer()

      if !query.isEmpty {
        Text("\(totalShown) shown")
          .roundedFont(9)
          .foregroundStyle(.secondary)
      }
    }
  }

  private var searchField: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)

      TextField("Search headphones, brand or source", text: $query)
        .textFieldStyle(.plain)
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .focused($searchFocused)

      if !query.isEmpty {
        Button {
          query = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 9)
    .glassCard(cornerRadius: 11)
  }

  private var resultList: some View {
    ScrollView(showsIndicators: true) {
      LazyVStack(spacing: 4) {
        ForEach(results) { profile in
          ResultRow(profile: profile,
                    imported: isImported(profile)) {
            importProfile(profile)
          }
        }
      }
      .padding(6)
    }
    .frame(maxHeight: .infinity)
    .background(
      RoundedRectangle(cornerRadius: 13, style: .continuous)
        .fill(Color.primary.opacity(0.05))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 13, style: .continuous)
        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
    )
  }

  private var emptyState: some View {
    VStack(spacing: 10) {
      Spacer(minLength: 12)
      Image(systemName: "headphones")
        .font(.system(size: 26, weight: .light))
        .foregroundStyle(Palette.accent.opacity(0.8))
      Text("Find your headphones")
        .roundedFont(12, weight: .semibold)
      Text("Start typing a model, then pick the measurement you trust.")
        .roundedFont(10)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 240)

      HStack(spacing: 6) {
        ForEach(suggestions, id: \.self) { suggestion in
          Button {
            query = suggestion
          } label: {
            Text(suggestion)
              .roundedFont(9.5, weight: .medium)
              .padding(.horizontal, 9)
              .padding(.vertical, 5)
              .glassPill()
              .foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.top, 2)
      Spacer(minLength: 12)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func message(_ title: String, detail: String) -> some View {
    VStack(spacing: 8) {
      Spacer(minLength: 24)
      Text(title).roundedFont(12, weight: .semibold)
      Text(detail)
        .roundedFont(10)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 250)
      Spacer(minLength: 24)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var footer: some View {
    HStack(spacing: 5) {
      Text("Profiles from")
        .roundedFont(10)
        .foregroundStyle(.secondary)
      Text("AutoEq")
        .roundedFont(10, weight: .semibold)
        .foregroundStyle(.secondary)
      Text("· measurements © their publishers · MIT")
        .roundedFont(10)
        .foregroundStyle(.secondary)
      Spacer(minLength: 0)
    }
  }

  // MARK: - Behaviour

  private func refresh() {
    let matches = AutoEQCatalog.search(query)
    results = matches
    totalShown = matches.count
  }

  private func isImported(_ profile: AutoEQProfile) -> Bool {
    store.profiles.contains {
      $0.name == profile.m || $0.name == "\(profile.m) (\(profile.s))"
    }
  }

  private func importProfile(_ profile: AutoEQProfile) {
    let name = AutoEQCatalog.suggestedName(for: profile, existing: store.profiles)
    store.add(Profile.fromAutoEQ(profile.preset, name: name))
    onClose()
  }
}

private struct ResultRow: View {
  let profile: AutoEQProfile
  let imported: Bool
  let action: () -> Void

  @State private var hovering = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        ZStack {
          Circle()
            .fill(imported ? Palette.accent.opacity(0.22) : Color.primary.opacity(0.06))
            .frame(width: 26, height: 26)
          Image(systemName: imported ? "checkmark" : "headphones")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(imported ? Palette.accent : Color.secondary)
        }

        VStack(alignment: .leading, spacing: 1.5) {
          Text(profile.model)
            .roundedFont(11.5, weight: .semibold)
            .lineLimit(1)
          Text("\(profile.brand) · \(profile.source) · \(profile.category)")
            .roundedFont(9)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)

        Text(String(format: "%+.1f", profile.preamp))
          .roundedFont(10)
          .monospacedDigit()
          .foregroundStyle(.secondary)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(hovering ? Color.primary.opacity(0.07) : Color.clear)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
  }
}
