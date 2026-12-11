import Foundation
import CoreAudio
import AVFoundation

enum SystemAudioTapError: LocalizedError {
  case processObjectUnavailable
  case tapCreationFailed(OSStatus)
  case aggregateCreationFailed(OSStatus)

  var errorDescription: String? {
    switch self {
    case .processObjectUnavailable:
      return "Could not identify MiniEQ as an audio process."
    case .tapCreationFailed(let status):
      return "Could not capture system audio (error \(status)). Check System Settings › Privacy & Security › Screen & System Audio Recording."
    case .aggregateCreationFailed(let status):
      return "Could not create the capture device (error \(status))."
    }
  }
}

/// Captures everything that apps are playing to one output device and mutes the
/// original, through a CoreAudio process tap (macOS 14.2+). The tap is wrapped in
/// a private aggregate device whose clock is the real output device, so a single
/// AUHAL can read the tapped audio and render the equalized result to the same
/// hardware. MiniEQ's own process is excluded, otherwise its output would be
/// captured again.
///
/// Both objects are private to this process: if MiniEQ crashes, the HAL tears
/// them down and the original audio is audible again.
final class SystemAudioTap {
  private(set) var tapID = AudioObjectID(kAudioObjectUnknown)
  private(set) var aggregateID = AudioObjectID(kAudioObjectUnknown)

  init(outputDevice: AudioDevice) throws {
    guard let ownProcess = Self.ownProcessObject() else {
      throw SystemAudioTapError.processObjectUnavailable
    }

    let description = CATapDescription(__excludingProcesses: [NSNumber(value: ownProcess)],
                                         andDeviceUID: outputDevice.uid,
                                         withStream: 0)
    description.name = "MiniEQ tap"
    description.isPrivate = true
    // Muted only while MiniEQ is reading the tap, so audio is never lost
    // if the engine stops.
    description.muteBehavior = .mutedWhenTapped

    var newTap = AudioObjectID(kAudioObjectUnknown)
    let tapStatus = AudioHardwareCreateProcessTap(description, &newTap)
    guard tapStatus == noErr else { throw SystemAudioTapError.tapCreationFailed(tapStatus) }
    tapID = newTap

    let aggregate: [String: Any] = [
      kAudioAggregateDeviceNameKey: "MiniEQ",
      kAudioAggregateDeviceUIDKey: "io.github.matteopetrani.minieq.tap.\(UUID().uuidString)",
      kAudioAggregateDeviceMainSubDeviceKey: outputDevice.uid,
      kAudioAggregateDeviceIsPrivateKey: true,
      kAudioAggregateDeviceIsStackedKey: false,
      kAudioAggregateDeviceTapAutoStartKey: true,
      kAudioAggregateDeviceSubDeviceListKey: [
        [kAudioSubDeviceUIDKey: outputDevice.uid]
      ],
      kAudioAggregateDeviceTapListKey: [
        [
          kAudioSubTapDriftCompensationKey: true,
          kAudioSubTapUIDKey: description.uuid.uuidString,
        ]
      ],
    ]

    var newAggregate = AudioObjectID(kAudioObjectUnknown)
    let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregate)
    guard aggregateStatus == noErr else {
      invalidate()
      throw SystemAudioTapError.aggregateCreationFailed(aggregateStatus)
    }
    aggregateID = newAggregate
  }

  func invalidate() {
    if aggregateID != kAudioObjectUnknown {
      AudioHardwareDestroyAggregateDevice(aggregateID)
      aggregateID = AudioObjectID(kAudioObjectUnknown)
    }
    if tapID != kAudioObjectUnknown {
      AudioHardwareDestroyProcessTap(tapID)
      tapID = AudioObjectID(kAudioObjectUnknown)
    }
  }

  deinit { invalidate() }

  // MARK: - Own process

  private static var cachedProcessObject: AudioObjectID?

  /// The HAL only knows a process as an audio object once it is a client, so on
  /// a cold start a short throwaway engine registers MiniEQ first.
  private static func ownProcessObject() -> AudioObjectID? {
    if let cached = cachedProcessObject { return cached }
    if let object = translatePID() {
      cachedProcessObject = object
      return object
    }

    let engine = AVAudioEngine()
    _ = engine.mainMixerNode
    engine.prepare()
    try? engine.start()
    let object = translatePID()
    engine.stop()

    cachedProcessObject = object
    return object
  }

  private static func translatePID() -> AudioObjectID? {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var pid = ProcessInfo.processInfo.processIdentifier
    var object = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    let status = AudioObjectGetPropertyData(AudioHardware.systemObject, &address,
                                            UInt32(MemoryLayout<pid_t>.size), &pid,
                                            &size, &object)
    guard status == noErr, object != kAudioObjectUnknown else { return nil }
    return object
  }
}
