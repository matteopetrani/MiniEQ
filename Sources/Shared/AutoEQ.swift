import Foundation

enum BandType: String, Codable, CaseIterable {
  case peak = "PK"
  case lowShelf = "LS"
  case highShelf = "HS"
  case notch = "NO"
  case lowPass = "LP"
  case highPass = "HP"

  var displayName: String {
    switch self {
    case .peak: return "Peak"
    case .lowShelf: return "Low Shelf"
    case .highShelf: return "High Shelf"
    case .notch: return "Notch"
    case .lowPass: return "Low Pass"
    case .highPass: return "High Pass"
    }
  }
}

struct EQFilter: Codable, Equatable {
  var type: BandType
  var frequency: Double
  var gain: Double
  var q: Double
}

enum EQBand {
  static let frequencies: [Double] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]

  static let labels: [String] = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
}

struct AutoEQPreset {
  var title: String?
  var preamp: Double
  var filters: [EQFilter]
  var graphicPoints: [(frequency: Double, gain: Double)]?

  /// Sum of all filter responses at the ten display bands. Preamp is kept
  /// separate so it can drive the EQ's global gain.
  func tenBandGains() -> [Double] {
    if let points = graphicPoints, points.count > 1 {
      return EQBand.frequencies.map { freq in
        interpolate(points, at: freq)
      }
    }
    return EQBand.frequencies.map { freq in
      filters.reduce(0) { $0 + $1.responseDB(at: freq) }
    }
  }

  private func interpolate(_ points: [(frequency: Double, gain: Double)], at freq: Double) -> Double {
    guard let first = points.first, let last = points.last else { return 0 }
    if freq <= first.frequency { return first.gain }
    if freq >= last.frequency { return last.gain }
    for index in 0..<(points.count - 1) {
      let a = points[index], b = points[index + 1]
      if freq >= a.frequency && freq <= b.frequency {
        let t = (log(freq) - log(a.frequency)) / (log(b.frequency) - log(a.frequency))
        return a.gain + (b.gain - a.gain) * t
      }
    }
    return 0
  }
}

enum AutoEQParser {
  enum ParseError: LocalizedError {
    case empty
    case unrecognized

    var errorDescription: String? {
      switch self {
      case .empty: return "The file is empty."
      case .unrecognized: return "No AutoEQ filters were found. Expected a ParametricEQ or GraphicEQ text file."
      }
    }
  }

  static func parse(_ text: String, fallbackName: String = "Imported") throws -> AutoEQPreset {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw ParseError.empty }

    var preamp: Double = 0
    var filters: [EQFilter] = []
    var points: [(Double, Double)] = []

    let preampPattern = #"(?i)preamp\s*:\s*(-?\d+(?:\.\d+)?)\s*db"#
    let preampMatch = firstMatch(preampPattern, in: text)
    if preampMatch.count > 1 {
      preamp = Double(preampMatch[1]) ?? 0
    }

    let filterPattern = #"(?i)filter\s*\d+\s*:\s*(on|off)\s+([a-z]+)\s+fc\s*(-?[\d.]+)\s*hz\s+gain\s*(-?[\d.]+)\s*db(?:\s+q\s*(-?[\d.]+))?"#
    for match in allMatches(filterPattern, in: text) {
      guard match[1].lowercased() == "on" else { continue }
      let rawType = match[2].uppercased()
      let type: BandType
      switch rawType {
      case "PK", "PEQ", "MODAL": type = .peak
      case "LS", "LSC", "LOWSHELF": type = .lowShelf
      case "HS", "HSC", "HIGHSHELF": type = .highShelf
      case "NO", "NOTCH": type = .notch
      case "LP": type = .lowPass
      case "HP": type = .highPass
      default: continue
      }
      guard let frequency = Double(match[3]), let gain = Double(match[4]) else { continue }
      let q = match.count > 5 ? (Double(match[5]) ?? 0.707) : 0.707
      filters.append(EQFilter(type: type, frequency: frequency, gain: gain, q: max(q, 0.1)))
    }

    if filters.isEmpty {
      // GraphicEQ format: "GraphicEQ: f g; f g; …" usually on a single line,
      // but also seen with one pair per line or comma separators.
      var graphicText = text
      if let marker = text.range(of: "GraphicEQ:", options: .caseInsensitive) {
        graphicText = String(text[marker.upperBound...])
      }
      for token in graphicText.split(whereSeparator: { $0 == ";" || $0 == "\n" }) {
        let parts = token
          .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," })
          .compactMap { Double($0) }
        guard parts.count >= 2, parts[0] > 0, parts[0] < 40_000, abs(parts[1]) < 60 else { continue }
        points.append((parts[0], parts[1]))
      }
      points.sort { $0.0 < $1.0 }
    }

    guard !filters.isEmpty || points.count >= 8 else { throw ParseError.unrecognized }

    return AutoEQPreset(title: nil, preamp: preamp, filters: filters,
                        graphicPoints: points.isEmpty ? nil : points)
  }

  private static func firstMatch(_ pattern: String, in text: String) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return [] }
    return captures(match, in: text)
  }

  private static func allMatches(_ pattern: String, in text: String) -> [[String]] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { captures($0, in: text) }
  }

  private static func captures(_ match: NSTextCheckingResult, in text: String) -> [String] {
    (0..<match.numberOfRanges).map { index in
      guard let range = Range(match.range(at: index), in: text) else { return "" }
      return String(text[range])
    }
  }
}
