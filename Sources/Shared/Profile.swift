import Foundation
import Combine

struct Profile: Identifiable, Codable, Equatable {
  var id: UUID = UUID()
  var name: String
  var preamp: Double = 0
  var gains: [Double] = Array(repeating: 0, count: 10)
  var filters: [EQFilter]? = nil
  var isAutoEQ: Bool = false
  /// File name of the profile's icon in the icon library, if it has one.
  var iconFile: String? = nil
  var createdAt: Date = Date()

  var maxBandGain: Double { gains.max() ?? 0 }

  /// The response that actually plays, used by the curve display.
  func responseDB(at frequency: Double) -> Double {
    preamp + effectiveFilters.reduce(0) { $0 + $1.responseDB(at: frequency) }
  }

  mutating func setGain(_ value: Double, at index: Int) {
    guard gains.indices.contains(index) else { return }
    gains[index] = value
    filters = nil
    isAutoEQ = false
  }

  static func flat(named name: String = "Flat") -> Profile {
    Profile(name: name)
  }

  static func fromAutoEQ(_ preset: AutoEQPreset, name: String) -> Profile {
    let gains = preset.tenBandGains().map { max(-15, min(15, $0)) }
    return Profile(name: name,
                   preamp: max(-24, min(12, preset.preamp)),
                   gains: gains,
                   filters: preset.graphicPoints == nil ? preset.filters : nil,
                   isAutoEQ: true)
  }
}

@MainActor
final class ProfileStore: ObservableObject {
  @Published var profiles: [Profile] {
    didSet { save() }
  }
  @Published var selectedID: UUID
  @Published var enabled: Bool {
    didSet { UserDefaults.standard.set(enabled, forKey: "eqEnabled") }
  }
  /// When on, the preamp follows the curve's highest boost, so boosts never clip.
  @Published var autoPreamp: Bool {
    didSet {
      UserDefaults.standard.set(autoPreamp, forKey: "autoPreamp")
      notify()
    }
  }

  var onSelectionChanged: ((Profile, Bool) -> Void)?

  private var isLoading = true

  init() {
    let saved = ProfileStore.load()
    let initial = saved.isEmpty ? ProfileStore.seed() : saved
    profiles = initial
    if let stored = UserDefaults.standard.string(forKey: "selectedProfileID"),
       let uuid = UUID(uuidString: stored),
       initial.contains(where: { $0.id == uuid }) {
      selectedID = uuid
    } else {
      selectedID = initial[0].id
    }
    enabled = UserDefaults.standard.object(forKey: "eqEnabled") as? Bool ?? true
    autoPreamp = UserDefaults.standard.bool(forKey: "autoPreamp")
    isLoading = false
  }

  var selectedIndex: Int {
    profiles.firstIndex(where: { $0.id == selectedID }) ?? 0
  }

  var selected: Profile {
    profiles.first(where: { $0.id == selectedID }) ?? profiles[0]
  }

  /// The selected profile as it plays: with the automatic preamp if that is on.
  var playing: Profile {
    var profile = selected
    if autoPreamp { profile.preamp = profile.automaticPreamp }
    return profile
  }

  private func notify() {
    guard !isLoading else { return }
    onSelectionChanged?(playing, enabled)
  }

  func select(_ id: UUID) {
    guard profiles.contains(where: { $0.id == id }) else { return }
    selectedID = id
    UserDefaults.standard.set(id.uuidString, forKey: "selectedProfileID")
    notify()
  }

  /// Advances through the profile list; returns the newly selected profile.
  @discardableResult
  func cycle(forward: Bool = true) -> Profile {
    guard !profiles.isEmpty else { return Profile.flat() }
    let index = selectedIndex
    let next = forward
      ? (index + 1) % profiles.count
      : (index - 1 + profiles.count) % profiles.count
    let profile = profiles[next]
    select(profile.id)
    return profile
  }

  /// Moves a profile to `index` in the list, which is also the cycling order.
  func move(_ id: UUID, to index: Int) {
    guard let from = profiles.firstIndex(where: { $0.id == id }) else { return }
    let target = max(0, min(index, profiles.count - 1))
    guard from != target else { return }
    var list = profiles
    list.insert(list.remove(at: from), at: target)
    profiles = list
  }

  func update(_ profile: Profile) {
    guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
    profiles[index] = profile
    if profile.id == selectedID { notify() }
  }

  func add(_ profile: Profile, selectIt: Bool = true) {
    profiles.append(profile)
    if selectIt { select(profile.id) }
  }

  func delete(_ id: UUID) {
    guard profiles.count > 1 else { return }
    profiles.removeAll(where: { $0.id == id })
    if selectedID == id { select(profiles[0].id) }
  }

  func toggleEnabled() {
    enabled.toggle()
    notify()
  }

  private func save() {
    guard !isLoading else { return }
    let url = ProfileStore.storeURL
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                              withIntermediateDirectories: true)
      let data = try JSONEncoder().encode(profiles)
      try data.write(to: url, options: .atomic)
    } catch {
      NSLog("MiniEQ: failed to save profiles: \(error)")
    }
  }

  /// Settable so tests can use a temporary file.
  static var storeURL: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("MiniEQ/profiles.json")

  private static func load() -> [Profile] {
    guard let data = try? Data(contentsOf: storeURL),
          let profiles = try? JSONDecoder().decode([Profile].self, from: data),
          !profiles.isEmpty else { return [] }
    return profiles
  }

  private static func seed() -> [Profile] {
    [
      Profile.flat(),
      Profile(name: "Warm", preamp: -1, gains: [4, 3, 2, 1, 0, -0.5, -1, -1.5, -2, -2.5]),
      Profile(name: "V-Shape", preamp: -2, gains: [5, 4, 2, 0, -2, -2, 0, 2, 4, 5])
    ]
  }
}
