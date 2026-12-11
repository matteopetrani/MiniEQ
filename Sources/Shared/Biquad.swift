import Foundation

/// Normalized biquad coefficients (a0 == 1), RBJ Audio EQ Cookbook.
struct BiquadCoefficients: Equatable {
  var b0: Double = 1, b1: Double = 0, b2: Double = 0
  var a1: Double = 0, a2: Double = 0

  static let identity = BiquadCoefficients()

  /// Magnitude response in dB at `frequency`.
  func responseDB(at frequency: Double, sampleRate: Double) -> Double {
    let w = 2 * Double.pi * frequency / sampleRate
    let cw = cos(w), sw = sin(w), c2w = cos(2 * w), s2w = sin(2 * w)
    let numRe = b0 + b1 * cw + b2 * c2w
    let numIm = -(b1 * sw + b2 * s2w)
    let denRe = 1 + a1 * cw + a2 * c2w
    let denIm = -(a1 * sw + a2 * s2w)
    let num = sqrt(numRe * numRe + numIm * numIm)
    let den = sqrt(denRe * denRe + denIm * denIm)
    guard num > 0, den > 0 else { return 0 }
    return 20 * log10(num / den)
  }
}

extension EQFilter {
  /// The filter as a biquad. Shelves use Q the way AutoEQ does
  /// (alpha = sin(w0) / 2Q), so Q 0.707 is the classic slope S = 1.
  func coefficients(sampleRate: Double) -> BiquadCoefficients {
    let f0 = min(max(frequency, 10), sampleRate * 0.45)
    let w0 = 2 * Double.pi * f0 / sampleRate
    let cosW0 = cos(w0), sinW0 = sin(w0)
    let a = pow(10, gain / 40)
    let alpha = sinW0 / (2 * max(q, 0.05))

    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
    switch type {
    case .peak:
      b0 = 1 + alpha * a
      b1 = -2 * cosW0
      b2 = 1 - alpha * a
      a0 = 1 + alpha / a
      a1 = -2 * cosW0
      a2 = 1 - alpha / a
    case .lowShelf:
      let beta = 2 * sqrt(a) * alpha
      b0 = a * ((a + 1) - (a - 1) * cosW0 + beta)
      b1 = 2 * a * ((a - 1) - (a + 1) * cosW0)
      b2 = a * ((a + 1) - (a - 1) * cosW0 - beta)
      a0 = (a + 1) + (a - 1) * cosW0 + beta
      a1 = -2 * ((a - 1) + (a + 1) * cosW0)
      a2 = (a + 1) + (a - 1) * cosW0 - beta
    case .highShelf:
      let beta = 2 * sqrt(a) * alpha
      b0 = a * ((a + 1) + (a - 1) * cosW0 + beta)
      b1 = -2 * a * ((a - 1) + (a + 1) * cosW0)
      b2 = a * ((a + 1) + (a - 1) * cosW0 - beta)
      a0 = (a + 1) - (a - 1) * cosW0 + beta
      a1 = 2 * ((a - 1) - (a + 1) * cosW0)
      a2 = (a + 1) - (a - 1) * cosW0 - beta
    case .notch:
      b0 = 1
      b1 = -2 * cosW0
      b2 = 1
      a0 = 1 + alpha
      a1 = -2 * cosW0
      a2 = 1 - alpha
    case .lowPass:
      b0 = (1 - cosW0) / 2
      b1 = 1 - cosW0
      b2 = (1 - cosW0) / 2
      a0 = 1 + alpha
      a1 = -2 * cosW0
      a2 = 1 - alpha
    case .highPass:
      b0 = (1 + cosW0) / 2
      b1 = -(1 + cosW0)
      b2 = (1 + cosW0) / 2
      a0 = 1 + alpha
      a1 = -2 * cosW0
      a2 = 1 - alpha
    }
    return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
  }

  /// Magnitude response in dB at `f`, evaluated at `sampleRate`.
  func responseDB(at f: Double, sampleRate: Double = 48_000) -> Double {
    guard f > 0, frequency > 0 else { return 0 }
    return coefficients(sampleRate: sampleRate).responseDB(at: f, sampleRate: sampleRate)
  }
}

extension EQBand {
  /// Q of the ten fixed bands: one octave wide, like a classic graphic EQ.
  static let q = sqrt(2.0)
}

extension Profile {
  /// The filters that actually play: an imported AutoEQ set, or one peak per
  /// fixed band for manual profiles.
  var effectiveFilters: [EQFilter] {
    if let filters = filters, !filters.isEmpty { return filters }
    return EQBand.frequencies.enumerated().compactMap { index, frequency in
      let gain = gains[safe: index] ?? 0
      guard abs(gain) >= 0.05 else { return nil }
      return EQFilter(type: .peak, frequency: frequency, gain: gain, q: EQBand.q)
    }
  }
}

extension Profile {
  /// The filters to show and edit in the expert view: the profile's own
  /// filters, or all ten fixed bands as peaks for a manual profile.
  var expertFilters: [EQFilter] {
    if let filters = filters { return filters }
    return EQBand.frequencies.enumerated().map { index, frequency in
      EQFilter(type: .peak, frequency: frequency, gain: gains[safe: index] ?? 0, q: EQBand.q)
    }
  }

  /// Replaces the filters; the faders then show their combined response.
  mutating func setFilters(_ newFilters: [EQFilter]) {
    filters = newFilters
    gains = EQBand.frequencies.map { frequency in
      let sum = newFilters.reduce(0) { $0 + $1.responseDB(at: frequency) }
      return max(-15, min(15, (sum * 10).rounded() / 10))
    }
  }

  /// Highest point of the EQ curve (without preamp), 0 if it only cuts.
  var peakBoostDB: Double {
    let sampleRate = 48_000.0
    let sections = effectiveFilters.map { $0.coefficients(sampleRate: sampleRate) }
    guard !sections.isEmpty else { return 0 }
    var peak = 0.0
    // 1/24-octave steps from 20 Hz to 20 kHz.
    let steps = 240
    for step in 0...steps {
      let frequency = 20 * pow(1000, Double(step) / Double(steps))
      let response = sections.reduce(0) { $0 + $1.responseDB(at: frequency, sampleRate: sampleRate) }
      peak = max(peak, response)
    }
    return peak
  }

  /// Preamp that cancels the highest boost, rounded down to 0.1 dB.
  var automaticPreamp: Double {
    let boost = (peakBoostDB * 10).rounded(.up) / 10
    return boost > 0 ? max(-24, -boost) : 0
  }
}

