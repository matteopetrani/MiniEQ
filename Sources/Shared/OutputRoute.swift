import Foundation
import CoreAudio

/// Where sound currently goes: the default output device and, on devices that
/// switch between speakers and a headphone jack internally (Intel Macs), the
/// output data source. On Apple Silicon the jack is a device of its own.
enum OutputRoute {
  static func currentKey() -> String? {
    let device = AudioHardware.defaultOutputDevice
    guard device != 0, let uid = AudioHardware.deviceUID(device) else { return nil }
    var addr = dataSourceAddress
    guard AudioObjectHasProperty(device, &addr) else { return uid }
    var source: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &source) == noErr else { return uid }
    return "\(uid)#\(String(source, radix: 16))"
  }

  static var dataSourceAddress: AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource,
                               mScope: kAudioObjectPropertyScopeOutput,
                               mElement: kAudioObjectPropertyElementMain)
  }
}

/// Calls back on the main queue with the route key whenever the default
/// output or its data source changes (debounced, duplicates dropped), and
/// once at start.
final class OutputRouteWatcher {
  private var defaultBlock: AudioObjectPropertyListenerBlock?
  private var sourceBlock: AudioObjectPropertyListenerBlock?
  private var sourceDevice: AudioDeviceID = 0
  private var handler: ((String) -> Void)?
  private var lastKey: String?
  private var pending: DispatchWorkItem?

  func start(_ handler: @escaping (String) -> Void) {
    self.handler = handler
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.changed() }
    defaultBlock = block
    AudioObjectAddPropertyListenerBlock(AudioHardware.systemObject, &addr, .main, block)
    changed()
  }

  /// Headphones plugged or unplugged produce a burst of changes; act once
  /// they settle.
  private func changed() {
    pending?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.settle() }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
  }

  private func settle() {
    watchDataSource(of: AudioHardware.defaultOutputDevice)
    guard let key = OutputRoute.currentKey(), key != lastKey else { return }
    lastKey = key
    handler?(key)
  }

  private func watchDataSource(of device: AudioDeviceID) {
    guard device != sourceDevice else { return }
    var addr = OutputRoute.dataSourceAddress
    if let block = sourceBlock, sourceDevice != 0 {
      AudioObjectRemovePropertyListenerBlock(sourceDevice, &addr, .main, block)
    }
    sourceBlock = nil
    sourceDevice = device
    guard device != 0, AudioObjectHasProperty(device, &addr) else { return }
    let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.changed() }
    if AudioObjectAddPropertyListenerBlock(device, &addr, .main, block) == noErr {
      sourceBlock = block
    }
  }
}
