import Foundation
import CoreAudio
import AppKit
import AVFoundation

struct AudioDevice: Identifiable, Hashable {
  let id: AudioDeviceID
  let uid: String
  let name: String
  let hasOutput: Bool
  let transport: UInt32
}

enum AudioHardware {
  static let systemObject = AudioObjectID(kAudioObjectSystemObject)

  private static func address(_ selector: AudioObjectPropertySelector,
                              _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }

  static func property<T>(_ object: AudioObjectID,
                          _ selector: AudioObjectPropertySelector,
                          scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                          default value: T) -> T {
    var addr = address(selector, scope)
    var size = UInt32(MemoryLayout<T>.size)
    var result = value
    let status = withUnsafeMutableBytes(of: &result) { raw -> OSStatus in
      guard let base = raw.baseAddress else { return -1 }
      return AudioObjectGetPropertyData(object, &addr, 0, nil, &size, base)
    }
    return status == noErr ? result : value
  }

  static func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var addr = address(selector)
    var size = UInt32(MemoryLayout<CFString?>.size)
    var value: CFString?
    let status = withUnsafeMutablePointer(to: &value) {
      AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
    }
    guard status == noErr, let string = value else { return nil }
    return string as String
  }

  static func deviceUID(_ id: AudioDeviceID) -> String? {
    stringProperty(id, kAudioDevicePropertyDeviceUID)
  }

  static func deviceID(forUID uid: String) -> AudioDeviceID? {
    allDevices().first(where: { $0.uid == uid })?.id
  }

  static func hasOutputStreams(_ id: AudioDeviceID) -> Bool {
    var addr = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr else { return false }
    return size > 0
  }

  static func allDevices() -> [AudioDevice] {
    var addr = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(systemObject, &addr, 0, nil, &size) == noErr else { return [] }
    let count = Int(size) / MemoryLayout<AudioDeviceID>.size
    var ids = [AudioDeviceID](repeating: 0, count: count)
    guard AudioObjectGetPropertyData(systemObject, &addr, 0, nil, &size, &ids) == noErr else { return [] }

    return ids.compactMap { id in
      guard let uid = deviceUID(id),
            let name = stringProperty(id, kAudioObjectPropertyName) else { return nil }
      let transport: UInt32 = property(id, kAudioDevicePropertyTransportType, default: 0)
      return AudioDevice(id: id, uid: uid, name: name, hasOutput: hasOutputStreams(id), transport: transport)
    }
  }

  static var defaultOutputDevice: AudioDeviceID {
    var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
    var device = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(systemObject, &addr, 0, nil, &size, &device)
    return device
  }

  static func setCurrentDevice(_ device: AudioDeviceID, on unit: AudioUnit) {
    var value = device
    AudioUnitSetProperty(unit,
                         kAudioOutputUnitProperty_CurrentDevice,
                         kAudioUnitScope_Global,
                         0,
                         &value,
                         UInt32(MemoryLayout<AudioDeviceID>.size))
  }

  /// Total channels across a device's input or output streams.
  static func channelCount(_ id: AudioDeviceID, input: Bool) -> Int {
    var addr = address(kAudioDevicePropertyStreamConfiguration,
                       input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
    let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
    return list.reduce(0) { $0 + Int($1.mNumberChannels) }
  }

  static func streamIDs(_ id: AudioDeviceID, input: Bool) -> [AudioStreamID] {
    var addr = address(kAudioDevicePropertyStreams,
                       input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
    var streams = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &streams) == noErr else { return [] }
    return streams
  }

  static func streamCount(_ id: AudioDeviceID, input: Bool) -> Int {
    streamIDs(id, input: input).count
  }

  static func nominalSampleRate(_ id: AudioDeviceID) -> Double? {
    let rate: Float64 = property(id, kAudioDevicePropertyNominalSampleRate, default: 0)
    return rate > 0 ? rate : nil
  }

  /// The IO proc reads and writes Float32 samples; anything else is skipped.
  static func usesFloat32Streams(_ id: AudioDeviceID) -> Bool {
    let streams = streamIDs(id, input: true) + streamIDs(id, input: false)
    return streams.allSatisfy { stream in
      var format = AudioStreamBasicDescription()
      format = property(stream, kAudioStreamPropertyVirtualFormat, default: format)
      return format.mFormatID == kAudioFormatLinearPCM
        && format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        && format.mBitsPerChannel == 32
    }
  }

  /// Turns off the first `count` input streams for one IO proc, so it only
  /// receives the streams after them.
  static func setInputStreamUsage(_ device: AudioDeviceID, procID: AudioDeviceIOProcID, disableFirst count: Int) {
    var addr = address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr,
          Int(size) >= MemoryLayout<AudioHardwareIOProcStreamUsage>.size else { return }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size),
                                               alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
    defer { raw.deallocate() }
    raw.initializeMemory(as: UInt8.self, repeating: 0, count: Int(size))
    let usage = raw.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
    usage.pointee.mIOProc = unsafeBitCast(procID, to: UnsafeMutableRawPointer.self)
    guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, raw) == noErr,
          let offset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn) else { return }
    let flags = (raw + offset).assumingMemoryBound(to: UInt32.self)
    for index in 0..<Int(usage.pointee.mNumberStreams) {
      flags[index] = index < count ? 0 : 1
    }
    let status = AudioObjectSetPropertyData(device, &addr, 0, nil, size, raw)
    if status != noErr { NSLog("MiniEQ: could not set stream usage (%d)", status) }
  }

  static func addSampleRateListener(_ id: AudioDeviceID, handler: @escaping () -> Void) -> AudioObjectPropertyListenerBlock? {
    var addr = address(kAudioDevicePropertyNominalSampleRate)
    let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
    let status = AudioObjectAddPropertyListenerBlock(id, &addr, DispatchQueue.global(qos: .userInitiated), block)
    return status == noErr ? block : nil
  }

  static func removeSampleRateListener(_ id: AudioDeviceID, _ block: @escaping AudioObjectPropertyListenerBlock) {
    var addr = address(kAudioDevicePropertyNominalSampleRate)
    AudioObjectRemovePropertyListenerBlock(id, &addr, DispatchQueue.global(qos: .userInitiated), block)
  }

  static var defaultOutputName: String {
    let id = defaultOutputDevice
    return stringProperty(id, kAudioObjectPropertyName) ?? "No output"
  }
}

final class DefaultOutputListener {
  private var block: AudioObjectPropertyListenerBlock?

  func start(_ handler: @escaping () -> Void) {
    stop()
    var addr = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    let block: AudioObjectPropertyListenerBlock = { _, _ in DispatchQueue.main.async { handler() } }
    self.block = block
    AudioObjectAddPropertyListenerBlock(AudioHardware.systemObject, &addr, DispatchQueue.main, block)
  }

  func stop() {
    guard let block = block else { return }
    var addr = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    AudioObjectRemovePropertyListenerBlock(AudioHardware.systemObject, &addr, DispatchQueue.main, block)
    self.block = nil
  }

  deinit { stop() }
}
