import Foundation
import Accelerate

/// Lock-free hand-off of the processed signal from the IO thread to the
/// analyzer: a single-producer ring of mono samples. The IO thread only writes
/// while `isEnabled` is set (the panel is open), and never allocates or blocks.
/// The reader may see a few samples overwritten mid-read; for a display that is
/// harmless, so plain word-sized loads and stores are enough here.
final class SpectrumFeed: @unchecked Sendable {
  static let capacity = 8192 // power of two
  private static let mask = capacity - 1

  private let ring: UnsafeMutablePointer<Float>
  /// Total samples written so far; the ring position is this masked.
  private let written: UnsafeMutablePointer<Int>
  private let enabled: UnsafeMutablePointer<Bool>

  init() {
    ring = .allocate(capacity: Self.capacity)
    ring.initialize(repeating: 0, count: Self.capacity)
    written = .allocate(capacity: 1)
    written.initialize(to: 0)
    enabled = .allocate(capacity: 1)
    enabled.initialize(to: false)
  }

  deinit {
    ring.deallocate()
    written.deallocate()
    enabled.deallocate()
  }

  var isEnabled: Bool {
    get { enabled.pointee }
    set { enabled.pointee = newValue }
  }

  var writeCount: Int { written.pointee }

  /// IO thread.
  @inline(__always)
  func write(_ samples: UnsafePointer<Float>, count: Int, scale: Float) {
    var position = written.pointee
    for index in 0..<count {
      ring[position & Self.mask] = samples[index] * scale
      position &+= 1
    }
    written.pointee = position
  }

  /// Copies the most recent `count` samples, oldest first.
  func read(into destination: UnsafeMutablePointer<Float>, count: Int) {
    let end = written.pointee
    for index in 0..<count {
      destination[index] = ring[(end - count + index) & Self.mask]
    }
  }
}

/// Turns the feed into a smoothed spectrum on a log frequency axis, about 30
/// times a second while active. Levels are in dBFS (a full-scale sine reads
/// 0 dB), one per point of `frequencies`, summed over 1/6-octave bands so pink
/// noise reads flat.
@MainActor
final class SpectrumAnalyzer: ObservableObject {
  /// 20 Hz … 20 kHz, the curve's axis.
  static let pointCount = 121
  static let frequencies: [Double] = (0..<pointCount).map {
    20 * pow(1000, Double($0) / Double(pointCount - 1))
  }
  static let floorDB: Float = -100

  @Published private(set) var levels: [Float] = Array(repeating: floorDB, count: pointCount)
  /// False once the levels have decayed to the floor, so the view can skip drawing.
  @Published private(set) var hasSignal = false

  var sampleRate: Double = 48_000

  var isActive = false {
    didSet {
      guard isActive != oldValue else { return }
      feed.isEnabled = isActive
      if isActive { startTimer() } else { stopTimer() }
    }
  }

  private let feed: SpectrumFeed
  private var timer: Timer?
  private var lastWriteCount = 0

  private static let log2n: vDSP_Length = 12
  private static let size = 1 << Int(log2n) // 4096
  private let fftSetup: FFTSetup
  private var window: [Float]
  private var samples: [Float]
  private var real: [Float]
  private var imag: [Float]
  private var power: [Float]

  init(feed: SpectrumFeed) {
    self.feed = feed
    fftSetup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))!
    window = [Float](repeating: 0, count: Self.size)
    vDSP_hann_window(&window, vDSP_Length(Self.size), Int32(vDSP_HANN_DENORM))
    samples = [Float](repeating: 0, count: Self.size)
    real = [Float](repeating: 0, count: Self.size / 2)
    imag = [Float](repeating: 0, count: Self.size / 2)
    power = [Float](repeating: 0, count: Self.size / 2)
  }

  deinit {
    vDSP_destroy_fftsetup(fftSetup)
  }

  private func startTimer() {
    lastWriteCount = feed.writeCount
    let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  private func stopTimer() {
    timer?.invalidate()
    timer = nil
    levels = Array(repeating: Self.floorDB, count: Self.pointCount)
    hasSignal = false
  }

  private func tick() {
    let count = feed.writeCount
    let fresh = count != lastWriteCount
    lastWriteCount = count
    // Nothing new (audio stopped or not yet running): let the display fall.
    let target = fresh ? analyze() : Array(repeating: Self.floorDB, count: Self.pointCount)
    if !fresh && !hasSignal { return }

    var next = levels
    var any = false
    for index in 0..<Self.pointCount {
      let old = next[index]
      let new = target[index]
      // Rises quickly, falls slowly, like a meter.
      next[index] = new > old ? old + (new - old) * 0.6 : old + (new - old) * 0.12
      if next[index] > Self.floorDB + 1 { any = true }
    }
    levels = next
    hasSignal = any
  }

  /// Power spectrum of the latest window, gathered into the display points.
  private func analyze() -> [Float] {
    let n = Self.size
    samples.withUnsafeMutableBufferPointer { feed.read(into: $0.baseAddress!, count: n) }
    vDSP_vmul(samples, 1, window, 1, &samples, 1, vDSP_Length(n))

    real.withUnsafeMutableBufferPointer { realPtr in
      imag.withUnsafeMutableBufferPointer { imagPtr in
        var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
        samples.withUnsafeBufferPointer { input in
          input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
          }
        }
        vDSP_fft_zrip(fftSetup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(n / 2))
      }
    }
    power[0] = 0 // DC (and the packed Nyquist term)

    // zrip returns 2·X, and a Hann-windowed sine of amplitude A peaks at
    // |X| = A·N/4, so power = A²·N²/4 and A² = power·4/N².
    let scale = 4 / Float(n * n)
    let binWidth = sampleRate / Double(n)
    let halfBand = pow(2.0, 1.0 / 12) // ±1/12 octave → 1/6-octave bands
    let lastBin = n / 2 - 1

    let raw = Self.frequencies.map { frequency in
      let lo = frequency / halfBand / binWidth
      let hi = frequency * halfBand / binWidth
      let first = max(1, Int(ceil(lo)))
      let last = min(lastBin, Int(floor(hi)))
      // Mean power per bin times the band's width in bins, so narrow (low)
      // bands are not over-counted by whole bins.
      let width = Float(hi - lo)
      var value: Float
      if last >= first {
        var sum: Float = 0
        for bin in first...last { sum += power[bin] }
        value = sum / Float(last - first + 1) * max(width, 1)
      } else {
        // Narrower than a bin: interpolate between the neighbouring bins.
        let position = min(Double(lastBin), max(1, frequency / binWidth))
        let below = Int(position)
        let fraction = Float(position - Double(below))
        let above = min(lastBin, below + 1)
        value = (power[below] * (1 - fraction) + power[above] * fraction) * width
      }
      let db = 10 * log10(max(value * scale, 1e-12))
      return max(Self.floorDB, db)
    }
    // A light smoothing across neighbouring points evens out the bin noise.
    return raw.indices.map { index in
      let left = raw[max(0, index - 1)]
      let right = raw[min(raw.count - 1, index + 1)]
      return 0.25 * left + 0.5 * raw[index] + 0.25 * right
    }
  }
}
