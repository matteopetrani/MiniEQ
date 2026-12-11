import Foundation
import CoreAudio
import os

/// Real-time EQ: a cascade of biquads plus a preamp, run inside the CoreAudio
/// IO callback. The UI thread hands over new settings through `update`; the IO
/// thread picks them up with a try-lock at the start of a cycle, so it never
/// blocks and never allocates.
final class EQProcessor: @unchecked Sendable {
  static let maxSections = 32
  static let maxChannels = 16

  private let lock: UnsafeMutablePointer<os_unfair_lock>

  // Written by `update` under the lock.
  private let pending: UnsafeMutablePointer<BiquadCoefficients>
  private var pendingCount = 0
  private var pendingGain = 1.0
  private var dirty = false

  // Owned by the IO thread.
  private let active: UnsafeMutablePointer<BiquadCoefficients>
  private var activeCount = 0
  private var currentGain = 1.0
  private var targetGain = 1.0
  /// Transposed direct form II state: [channel][section][z1, z2].
  private let state: UnsafeMutablePointer<Double>

  /// The processed signal, for the spectrum display.
  let spectrumFeed = SpectrumFeed()
  private static let maxMonoFrames = 4096
  /// Mono mix of the first two output channels, for `spectrumFeed`.
  private let mono: UnsafeMutablePointer<Float>

  init() {
    lock = .allocate(capacity: 1)
    lock.initialize(to: os_unfair_lock())
    pending = .allocate(capacity: Self.maxSections)
    pending.initialize(repeating: .identity, count: Self.maxSections)
    active = .allocate(capacity: Self.maxSections)
    active.initialize(repeating: .identity, count: Self.maxSections)
    state = .allocate(capacity: Self.maxChannels * Self.maxSections * 2)
    state.initialize(repeating: 0, count: Self.maxChannels * Self.maxSections * 2)
    mono = .allocate(capacity: Self.maxMonoFrames)
    mono.initialize(repeating: 0, count: Self.maxMonoFrames)
  }

  deinit {
    lock.deallocate()
    pending.deallocate()
    active.deallocate()
    state.deallocate()
    mono.deallocate()
  }

  /// Any thread. A bypassed EQ passes audio through at unity gain.
  func update(sections: [BiquadCoefficients], gainDB: Double, bypass: Bool) {
    os_unfair_lock_lock(lock)
    let count = bypass ? 0 : min(sections.count, Self.maxSections)
    for index in 0..<count { pending[index] = sections[index] }
    pendingCount = count
    pendingGain = bypass ? 1 : pow(10, gainDB / 20)
    dirty = true
    os_unfair_lock_unlock(lock)
  }

  /// Only while the IO proc is stopped.
  func reset() {
    state.update(repeating: 0, count: Self.maxChannels * Self.maxSections * 2)
    currentGain = targetGain
  }

  // MARK: - IO thread

  private func adoptPendingSettings() {
    guard os_unfair_lock_trylock(lock) else { return }
    if dirty {
      let newCount = pendingCount
      for index in 0..<newCount { active[index] = pending[index] }
      // Sections that come back into use start from silence.
      if newCount > activeCount {
        for channel in 0..<Self.maxChannels {
          let base = state + (channel * Self.maxSections + activeCount) * 2
          base.update(repeating: 0, count: (newCount - activeCount) * 2)
        }
      }
      activeCount = newCount
      targetGain = pendingGain
      dirty = false
    }
    os_unfair_lock_unlock(lock)
  }

  /// Finds a flattened channel in a buffer list: its first sample and stride.
  @inline(__always)
  private func locate(_ list: UnsafeMutableAudioBufferListPointer, channel: Int)
    -> (UnsafeMutablePointer<Float>, Int, Int)? {
    var first = 0
    for index in 0..<list.count {
      let buffer = list[index]
      let channels = Int(buffer.mNumberChannels)
      guard let data = buffer.mData, channels > 0 else { continue }
      if channel < first + channels {
        let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
        return (data.assumingMemoryBound(to: Float.self) + (channel - first), channels, frames)
      }
      first += channels
    }
    return nil
  }

  func process(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
    adoptPendingSettings()

    let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
    let outputs = UnsafeMutableAudioBufferListPointer(output)
    let startGain = currentGain
    let endGain = targetGain
    let sections = activeCount
    let analyze = spectrumFeed.isEnabled
    var monoFrames = 0
    var monoChannels = 0

    var channel = 0
    for index in 0..<outputs.count {
      let buffer = outputs[index]
      let channels = Int(buffer.mNumberChannels)
      guard let data = buffer.mData, channels > 0 else { continue }
      let outFrames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
      let out = data.assumingMemoryBound(to: Float.self)

      for k in 0..<channels {
        let c = channel + k
        guard c < Self.maxChannels, let (source, stride, inFrames) = locate(inputs, channel: c) else {
          for frame in 0..<outFrames { out[frame * channels + k] = 0 }
          continue
        }
        let frames = min(outFrames, inFrames)
        let step = frames > 0 ? (endGain - startGain) / Double(frames) : 0
        let z = state + c * Self.maxSections * 2

        for frame in 0..<frames {
          var x = Double(source[frame * stride]) * (startGain + step * Double(frame))
          for s in 0..<sections {
            let q = active[s]
            let y = q.b0 * x + z[s * 2]
            z[s * 2] = q.b1 * x - q.a1 * y + z[s * 2 + 1]
            z[s * 2 + 1] = q.b2 * x - q.a2 * y
            x = y
          }
          out[frame * channels + k] = Float(x)
        }
        for frame in frames..<outFrames { out[frame * channels + k] = 0 }

        if analyze && c < 2 {
          let count = min(outFrames, Self.maxMonoFrames)
          if c == 0 {
            for frame in 0..<count { mono[frame] = out[frame * channels + k] }
            monoFrames = count
          } else {
            for frame in 0..<min(count, monoFrames) { mono[frame] += out[frame * channels + k] }
          }
          monoChannels += 1
        }
      }
      channel += channels
    }
    currentGain = endGain
    if monoFrames > 0 {
      spectrumFeed.write(mono, count: monoFrames, scale: monoChannels > 1 ? 0.5 : 1)
    }
  }
}
