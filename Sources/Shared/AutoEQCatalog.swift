import Foundation

/// One AutoEQ result: a headphone model measured by one source, with the
/// parametric filters flattened into the compact strings the catalog ships.
struct AutoEQProfile: Decodable, Identifiable {
  let m: String   // model
  let b: String   // brand
  let s: String   // source
  let c: String   // category (over-ear, in-ear, …)
  let p: Double   // preamp
  let f: String   // "PK,105,5.5,0.70;HS,10000,-2.0,0.70"

  var id: String { "\(b)|\(m)|\(s)" }

  var model: String { m }
  var brand: String { b }
  var source: String { s }
  var category: String { c.replacingOccurrences(of: "-", with: " ") }
  var preamp: Double { p }

  /// Name used for the imported MiniEQ profile.
  var displayName: String { m }

  var filters: [EQFilter] {
    f.split(separator: ";").compactMap { token in
      let parts = token.split(separator: ",")
      guard parts.count >= 2,
            let type = BandType(rawValue: String(parts[0])),
            let frequency = Double(parts[1]) else { return nil }

      let gain = parts.count > 2 ? (Double(parts[2]) ?? 0) : 0
      let fallbackQ = (type == .lowPass || type == .highPass) ? 0.707 : 0.7
      let q = parts.count > 3 ? (Double(parts[3]) ?? fallbackQ) : fallbackQ
      return EQFilter(type: type, frequency: frequency, gain: gain, q: max(q, 0.05))
    }
  }

  var preset: AutoEQPreset {
    AutoEQPreset(title: m, preamp: p, filters: filters, graphicPoints: nil)
  }

  var searchBlob: String {
    "\(b) \(m) \(s)".lowercased()
  }
}

/// The embedded catalog, built by `scripts/fetch-autoeq-catalog.py`.
enum AutoEQCatalog {
  struct Document: Decodable {
    let version: Int
    let count: Int
    let profiles: [AutoEQProfile]
  }

  private static let profiles: [AutoEQProfile] = load()

  static var isAvailable: Bool { !profiles.isEmpty }
  static var count: Int { profiles.count }

  private static func load() -> [AutoEQProfile] {
    guard let url = Bundle.main.url(forResource: "AutoEQCatalog", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let document = try? JSONDecoder().decode(Document.self, from: data) else {
      return []
    }
    NSLog("MiniEQ: loaded %d AutoEQ profiles", document.profiles.count)
    return document.profiles
  }

  /// Ranked free-text search over brand, model and source.
  static func search(_ query: String, limit: Int = 200) -> [AutoEQProfile] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return [] }
    let tokens = trimmed.split(separator: " ").map(String.init)

    var matches: [(score: Int, profile: AutoEQProfile)] = []
    for profile in profiles {
      let haystack = profile.searchBlob
      guard tokens.allSatisfy({ haystack.contains($0) }) else { continue }

      var score = 0
      if profile.m.lowercased().hasPrefix(trimmed) { score += 3 }
      else if profile.m.lowercased().contains(trimmed) { score += 2 }
      if profile.b.lowercased().hasPrefix(trimmed) { score += 1 }
      // Prefer the shorter model name when scores tie (e.g. "HD 650" over
      // "HD 650 (balanced)").
      matches.append((score * 1000 - profile.m.count, profile))
      if matches.count > limit * 8 {
        matches.sort { $0.score > $1.score }
        matches = Array(matches.prefix(limit * 4))
      }
    }

    matches.sort {
      if $0.score != $1.score { return $0.score > $1.score }
      return $0.profile.m.localizedCaseInsensitiveCompare($1.profile.m) == .orderedAscending
    }
    return matches.prefix(limit).map(\.profile)
  }

  /// Profiles that already exist should not be imported twice by accident.
  static func suggestedName(for profile: AutoEQProfile, existing: [Profile]) -> String {
    let taken = Set(existing.map { $0.name.lowercased() })
    if !taken.contains(profile.m.lowercased()) { return profile.m }
    let withSource = "\(profile.m) (\(profile.s))"
    if !taken.contains(withSource.lowercased()) { return withSource }
    var index = 2
    while taken.contains("\(withSource) \(index)".lowercased()) { index += 1 }
    return "\(withSource) \(index)"
  }
}
