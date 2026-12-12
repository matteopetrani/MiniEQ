import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var store: ProfileStore!
  private var audio: AudioEngineController!
  private var status: StatusItemController!
  private let outputRoutes = OutputRouteWatcher()

  func applicationDidFinishLaunching(_ notification: Notification) {
    let store = ProfileStore()
    let audio = AudioEngineController()
    self.store = store
    self.audio = audio

    store.onSelectionChanged = { profile, enabled in
      audio.apply(profile: profile, enabled: enabled)
    }
    audio.apply(profile: store.playing, enabled: store.enabled)
    // Follow the system output: the pipeline moves to it, and each output
    // (speakers, headphone jack, a USB or Bluetooth device) gets back the
    // profile last selected on it.
    outputRoutes.start { route in
      MainActor.assumeIsolated {
        store.outputChanged(to: route)
        audio.outputChanged()
      }
    }

    status = StatusItemController(store: store, audio: audio)
    UpdateChecker.shared.start()

    // Give the HAL a moment on a cold boot before touching the device.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
      audio.startIfNeeded()
    }

    // First run: a menu bar agent with no window is easy to miss.
    // `open MiniEQ.app --args -showPanel YES` opens it too (handy for screenshots).
    let hasLaunched = UserDefaults.standard.bool(forKey: "hasLaunchedBefore")
    if !hasLaunched || UserDefaults.standard.bool(forKey: "showPanel") {
      UserDefaults.standard.set(true, forKey: "hasLaunchedBefore")
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
        self?.status.presentPanel()
        // `-panelScreen browser` or `icons` opens that screen.
        switch UserDefaults.standard.string(forKey: "panelScreen") {
        case "browser": self?.status.panelState.showBrowser = true
        case "icons": self?.status.panelState.iconTarget = self?.store.selectedID
        default: break
        }
      }
      // `--args -showPanel YES -snapshot /path.png` also saves it as an image.
      if let path = UserDefaults.standard.string(forKey: "snapshot") {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
          self?.status.snapshotPanel(to: URL(fileURLWithPath: path))
        }
      }
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    // Releasing the tap hands the original audio back to the system.
    audio.stop()
  }
}
