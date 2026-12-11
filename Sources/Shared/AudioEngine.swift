import Foundation
import CoreAudio
import Combine

/// Follows the system output device and keeps the capture → EQ → playback
/// pipeline running on it.
@MainActor
final class AudioEngineController: ObservableObject {
  @Published private(set) var isRunning = false
  @Published private(set) var message = "Starting…"

  private let processor = EQProcessor()
  /// Live spectrum of what plays (after the EQ); active while the panel is open.
  let spectrum: SpectrumAnalyzer
  private let pipeline: AudioPipeline
  private var defaultOutputListener = DefaultOutputListener()
  private var rebuildWork: DispatchWorkItem?
  private var currentProfile: Profile?
  private var eqEnabled = true
  private var sampleRate: Double = 48_000
  /// Bumped on every start/stop so late results from an older attempt are ignored.
  private var generation = 0

  init() {
    spectrum = SpectrumAnalyzer(feed: processor.spectrumFeed)
    pipeline = AudioPipeline(processor: processor)
    pipeline.onSampleRateChange = { [weak self] rate in
      Task { @MainActor in
        self?.sampleRate = rate
        self?.spectrum.sampleRate = rate
        self?.pushSettings()
      }
    }
    defaultOutputListener.start { [weak self] in
      Task { @MainActor in self?.systemOutputChanged() }
    }
  }

  // MARK: - Control

  func apply(profile: Profile, enabled: Bool) {
    currentProfile = profile
    eqEnabled = enabled
    pushSettings()
  }

  private func pushSettings() {
    guard let profile = currentProfile else { return }
    let sections = profile.effectiveFilters
      .prefix(EQProcessor.maxSections)
      .map { $0.coefficients(sampleRate: sampleRate) }
    processor.update(sections: Array(sections),
                     gainDB: max(-24, min(12, profile.preamp)),
                     bypass: !eqEnabled)
  }

  /// Starts following the system output. Safe to call repeatedly.
  func startIfNeeded() {
    guard !isRunning else { return }
    start()
  }

  /// Releases the tap, which gives the original audio back to the system.
  func stop() {
    rebuildWork?.cancel()
    generation += 1
    pipeline.stop()
    isRunning = false
  }

  private func start() {
    let current = AudioHardware.defaultOutputDevice
    guard current != 0, let output = AudioHardware.allDevices().first(where: { $0.id == current }) else {
      message = "No output device available"
      return
    }
    generation += 1
    let attempt = generation
    isRunning = false
    message = "Connecting…"

    pipeline.start(on: output) { [weak self] result in
      Task { @MainActor in
        guard let self = self, attempt == self.generation else { return }
        switch result {
        case .success(let rate):
          self.sampleRate = rate
          self.spectrum.sampleRate = rate
          self.pushSettings()
          self.isRunning = true
          self.message = "Active"
        case .failure(let error):
          self.isRunning = false
          self.message = error.localizedDescription
        }
      }
    }
  }

  private func scheduleRebuild() {
    rebuildWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      Task { @MainActor in self?.start() }
    }
    rebuildWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
  }

  private func systemOutputChanged() {
    scheduleRebuild()
  }
}

enum AudioPipelineError: LocalizedError {
  case ioProc(OSStatus)
  case start(OSStatus)
  case unsupportedFormat

  var errorDescription: String? {
    switch self {
    case .ioProc(let status): return "Could not open the output device (error \(status))."
    case .start(let status): return "Could not start audio (error \(status))."
    case .unsupportedFormat: return "This output device uses an unsupported audio format."
    }
  }
}

/// Tap, aggregate device and IO proc. Everything runs on a private serial
/// queue: creating the IO proc can wait on a permission prompt, and that must
/// never block the UI.
final class AudioPipeline: @unchecked Sendable {
  private let queue = DispatchQueue(label: "io.github.matteopetrani.minieq.audio", qos: .userInitiated)
  private let processor: EQProcessor
  private var tap: SystemAudioTap?
  private var procID: AudioDeviceIOProcID?
  private var rateListener: AudioObjectPropertyListenerBlock?

  var onSampleRateChange: ((Double) -> Void)?

  init(processor: EQProcessor) {
    self.processor = processor
  }

  /// Replaces whatever is running with a pipeline on `output`. The completion
  /// reports the sample rate, on the pipeline's queue.
  func start(on output: AudioDevice, completion: @escaping (Result<Double, Error>) -> Void) {
    queue.async { [self] in
      teardown()
      do {
        let tap = try SystemAudioTap(outputDevice: output)
        self.tap = tap
        let device = tap.aggregateID

        guard AudioHardware.usesFloat32Streams(device) else { throw AudioPipelineError.unsupportedFormat }

        let processor = self.processor
        processor.reset()
        var newProc: AudioDeviceIOProcID?
        let createStatus = AudioDeviceCreateIOProcIDWithBlock(&newProc, device, nil) { _, input, _, output, _ in
          processor.process(input: input, output: output)
        }
        guard createStatus == noErr, let proc = newProc else { throw AudioPipelineError.ioProc(createStatus) }
        procID = proc

        // If the output device also has inputs (a headset microphone), read only
        // the tap: those streams come first in the aggregate.
        let deviceInputStreams = AudioHardware.streamCount(output.id, input: true)
        if deviceInputStreams > 0 {
          AudioHardware.setInputStreamUsage(device, procID: proc, disableFirst: deviceInputStreams)
        }

        let startStatus = AudioDeviceStart(device, proc)
        guard startStatus == noErr else { throw AudioPipelineError.start(startStatus) }

        installRateListener(on: device)
        let rate = AudioHardware.nominalSampleRate(device) ?? 48_000
        NSLog("MiniEQ: running on %@ (%.0f Hz, in %d ch, out %d ch)", output.name, rate,
              AudioHardware.channelCount(device, input: true),
              AudioHardware.channelCount(device, input: false))
        completion(.success(rate))
      } catch {
        NSLog("MiniEQ: pipeline failed on %@: %@", output.name, String(describing: error))
        teardown()
        completion(.failure(error))
      }
    }
  }

  func stop() {
    queue.async { [self] in teardown() }
  }

  private func teardown() {
    if let tap = tap {
      if let proc = procID {
        AudioDeviceStop(tap.aggregateID, proc)
        AudioDeviceDestroyIOProcID(tap.aggregateID, proc)
      }
      if let listener = rateListener {
        AudioHardware.removeSampleRateListener(tap.aggregateID, listener)
      }
      tap.invalidate()
    }
    procID = nil
    rateListener = nil
    tap = nil
  }

  private func installRateListener(on device: AudioDeviceID) {
    rateListener = AudioHardware.addSampleRateListener(device) { [weak self] in
      guard let rate = AudioHardware.nominalSampleRate(device) else { return }
      self?.onSampleRateChange?(rate)
    }
  }
}

extension Array {
  subscript(safe index: Int) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
