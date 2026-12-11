import Foundation
import Combine

/// Which of a profile's two equalizers plays. Each keeps its own settings, so
/// switching back and forth loses nothing.
enum EQMode: String, Codable, CaseIterable {
  /// Ten fixed bands (peaks at 32 Hz–16 kHz, Q √2), set with the faders.
  case graphic
  /// The profile's own filter list: imported from AutoEQ or edited in Expert.
  case parametric
}

struct Profile: Identifiable, Codable, Equatable {
  var id: UUID = UUID()
  var name: String
  var preamp: Double = 0
  /// The 10-band equalizer.
  var gains: [Double] = Array(repeating: 0, count: 10)
  /// The Expert equalizer; nil until the profile first switches to Expert.
  var filters: [EQFilter]? = nil
  var mode: EQMode = .graphic
  var isAutoEQ: Bool = false
  /// File name of the profile's icon in the icon library, if it has one.
  var iconFile: String? = nil
  var createdAt: Date = Date()

  enum CodingKeys: String, CodingKey {
    case id, name, preamp, gains, filters, mode, isAutoEQ, iconFile, createdAt
  }

  var maxBandGain: Double { gains.max() ?? 0 }

  /// The response that actually plays, used by the curve display.
  func responseDB(at frequency: Double) -> Double {
    preamp + effectiveFilters.reduce(0) { $0 + $1.responseDB(at: frequency) }
  }

  /// Sets one of the ten bands. The Expert filters are left alone.
  mutating func setGain(_ value: Double, at index: Int) {
    guard gains.indices.contains(index) else { return }
    gains[index] = value
  }

  /// Chooses which equalizer plays. The first switch to Expert starts from
  /// the ten bands as peaks, so the sound doesn't change.
  mutating func setMode(_ newMode: EQMode) {
    if newMode == .parametric && filters == nil { filters = bandFilters }
    mode = newMode
  }

  static func flat(named name: String = "Flat") -> Profile {
    Profile(name: name)
  }

  /// A parametric preset plays its filters in Expert; a GraphicEQ one becomes
  /// the ten bands. Either way the ten bands start as the closest match.
  static func fromAutoEQ(_ preset: AutoEQPreset, name: String) -> Profile {
    let gains = preset.tenBandGains().map { max(-15, min(15, $0)) }
    let parametric = preset.graphicPoints == nil
    return Profile(name: name,
                   preamp: max(-24, min(12, preset.preamp)),
                   gains: gains,
                   filters: parametric ? preset.filters : nil,
                   mode: parametric ? .parametric : .graphic,
                   isAutoEQ: true)
  }
}

extension Profile {
  /// Missing keys fall back to their defaults, so profiles saved by earlier
  /// versions still load. Those had no mode: a profile with filters played
  /// them, so it opens in Expert.
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decode(String.self, forKey: .name)
    id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
    preamp = try container.decodeIfPresent(Double.self, forKey: .preamp) ?? 0
    gains = try container.decodeIfPresent([Double].self, forKey: .gains) ?? Array(repeating: 0, count: 10)
    filters = try container.decodeIfPresent([EQFilter].self, forKey: .filters)
    mode = (try? container.decodeIfPresent(EQMode.self, forKey: .mode))
      ?? (filters == nil ? .graphic : .parametric)
    isAutoEQ = try container.decodeIfPresent(Bool.self, forKey: .isAutoEQ) ?? false
    iconFile = try container.decodeIfPresent(String.self, forKey: .iconFile)
    createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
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
  /// The output sound goes to now (`OutputRoute` key), and the profile last
  /// selected on each output, so switching outputs brings that one back.
  private var currentRoute: String?
  private var routeProfiles: [String: String] =
    UserDefaults.standard.dictionary(forKey: "outputProfiles") as? [String: String] ?? [:]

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
    rememberForRoute()
    notify()
  }

  /// The output changed: select the profile last used there. An output seen
  /// for the first time keeps the current profile and remembers it.
  func outputChanged(to route: String) {
    currentRoute = route
    if let stored = routeProfiles[route], let id = UUID(uuidString: stored),
       profiles.contains(where: { $0.id == id }) {
      if id != selectedID { select(id) }
    } else {
      rememberForRoute()
    }
  }

  private func rememberForRoute() {
    guard let route = currentRoute, routeProfiles[route] != selectedID.uuidString else { return }
    routeProfiles[route] = selectedID.uuidString
    UserDefaults.standard.set(routeProfiles, forKey: "outputProfiles")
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
