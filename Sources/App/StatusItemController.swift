import AppKit
import SwiftUI
import Combine

final class MiniEQPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

@MainActor
final class StatusItemController {
  private let statusItem: NSStatusItem
  private let store: ProfileStore
  private let audio: AudioEngineController
  let panelState = PanelState()
  private var panel: MiniEQPanel?
  private var hud: NSPanel?
  private var hudWork: DispatchWorkItem?
  private var outsideMonitor: Any?
  private var iconSubscription: AnyCancellable?

  init(store: ProfileStore, audio: AudioEngineController) {
    self.store = store
    self.audio = audio
    self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    if let button = statusItem.button {
      button.imagePosition = .imageOnly
      button.target = self
      button.action = #selector(handleClick(_:))
      button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    // The menu bar shows the active profile's icon, so cycling is visible.
    // @Published fires before the store changes, so use the emitted values.
    iconSubscription = store.$selectedID
      .combineLatest(store.$profiles, store.$enabled)
      .sink { [weak self] id, profiles, enabled in
        self?.refreshButton(profile: profiles.first { $0.id == id } ?? profiles.first, enabled: enabled)
      }
  }

  private func refreshButton(profile: Profile?, enabled: Bool) {
    guard let button = statusItem.button else { return }
    let name = profile?.name ?? "MiniEQ"
    if let image = ProfileIcons.menuBarImage(profile?.iconFile) {
      image.accessibilityDescription = name
      button.image = image
    } else {
      let image = NSImage(systemSymbolName: "slider.vertical.3", accessibilityDescription: name)
      image?.isTemplate = true
      button.image = image
    }
    // Greyed out while the EQ is bypassed.
    button.appearsDisabled = !enabled
    button.toolTip = "MiniEQ — \(name)\(enabled ? "" : " (bypassed)")\nClick: next profile · ⇧-click: previous · Right-click: open"
  }

  @objc private func handleClick(_ sender: Any?) {
    guard let event = NSApp.currentEvent else { return }

    // Right-click or ctrl-click opens the panel.
    if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
      togglePanel()
      return
    }

    // A plain click cycles profiles (⇧ goes backwards) and confirms with the HUD.
    let profile = store.cycle(forward: !event.modifierFlags.contains(.shift))
    showHUD(profile: profile)
  }

  // MARK: - Panel

  static let cornerRadius: CGFloat = 18

  /// A stretchable rounded rectangle: the corners stay fixed, the middle stretches.
  static func roundedMask(radius: CGFloat) -> NSImage {
    let edge = radius * 2 + 1
    let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
      NSColor.black.setFill()
      NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
      return true
    }
    image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    image.resizingMode = .stretch
    return image
  }

  private func makePanelIfNeeded() -> MiniEQPanel {
    if let panel = panel { return panel }

    // The rounded shape comes from `maskImage`, not from the layer: the window
    // server uses the mask for the blurred material *and* for the window shadow.
    // A layer corner radius only clips the content, which leaves a square
    // shadow and square edges behind the rounded corners.
    let effect = NSVisualEffectView()
    effect.material = .popover
    effect.blendingMode = .behindWindow
    effect.state = .active
    effect.maskImage = Self.roundedMask(radius: Self.cornerRadius)
    effect.wantsLayer = true
    effect.layer?.cornerRadius = Self.cornerRadius  // clips the SwiftUI content to the same shape
    effect.layer?.masksToBounds = true

    let hosting = NSHostingView(rootView: PanelView(
      store: store,
      audio: audio,
      state: panelState,
      onClose: { [weak self] in self?.hidePanel() }
    ))
    hosting.translatesAutoresizingMaskIntoConstraints = false
    effect.addSubview(hosting)
    NSLayoutConstraint.activate([
      hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
      hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
      hosting.topAnchor.constraint(equalTo: effect.topAnchor),
      hosting.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
    ])

    let panel = MiniEQPanel(contentRect: .zero,
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: false)
    panel.contentView = effect
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    // canJoinAllSpaces and moveToActiveSpace are mutually exclusive; AppKit aborts on both.
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.isMovable = false
    panel.hidesOnDeactivate = false
    self.panel = panel
    return panel
  }

  private func togglePanel() {
    if let panel = panel, panel.isVisible {
      hidePanel()
    } else {
      showPanel()
    }
  }

  func presentPanel() {
    showPanel()
  }

  /// Writes the panel as a PNG. Development aid: an app can always draw its
  /// own views, whereas screenshots need Screen Recording permission.
  func snapshotPanel(to url: URL) {
    guard let view = panel?.contentView else { return }
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
  }

  private func showPanel() {
    guard let button = statusItem.button,
          let buttonWindow = button.window else { return }
    let panel = makePanelIfNeeded()
    panel.layoutIfNeeded()

    // Both screens are laid out for this frame, so the panel never jumps.
    let size = CGSize(width: 372, height: 462)
    let buttonRect = buttonWindow.convertToScreen(
      button.convert(button.bounds, to: nil)
    )

    var x = buttonRect.midX - size.width / 2
    let y = buttonRect.minY - size.height - 8
    if let screen = buttonWindow.screen ?? NSScreen.main {
      let visible = screen.visibleFrame
      x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
    }

    panel.setFrame(CGRect(x: x, y: y, width: size.width, height: size.height), display: true)
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(nil)
    panel.invalidateShadow()

    outsideMonitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown]
    ) { [weak self] event in
      guard let self = self, let panel = self.panel else { return }
      let screenPoint = NSEvent.mouseLocation
      if !panel.frame.contains(screenPoint) { self.hidePanel() }
    }
  }

  private func hidePanel() {
    panelState.showBrowser = false
    panelState.showExpert = false
    panelState.iconTarget = nil
    panel?.orderOut(nil)
    if let monitor = outsideMonitor {
      NSEvent.removeMonitor(monitor)
      outsideMonitor = nil
    }
  }

  // MARK: - HUD

  private func showHUD(profile: Profile) {
    hudWork?.cancel()
    hud?.close()

    let position = store.selectedIndex + 1
    let view = HUDView(profile: profile,
                       enabled: store.enabled,
                       position: position,
                       total: store.profiles.count)
    let hosting = NSHostingView(rootView: view)
    hosting.frame = CGRect(x: 0, y: 0, width: 232, height: 62)

    let window = NSPanel(contentRect: hosting.frame,
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered,
                         defer: false)
    window.contentView = hosting
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.level = .statusBar
    window.ignoresMouseEvents = true
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.alphaValue = 0

    if let button = statusItem.button, let buttonWindow = button.window {
      let rect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
      window.setFrameOrigin(CGPoint(x: rect.midX - 116, y: rect.minY - 70))
    }

    window.orderFrontRegardless()
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.14
      window.animator().alphaValue = 1
    }
    hud = window

    let work = DispatchWorkItem { [weak self] in
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.22
        window.animator().alphaValue = 0
      } completionHandler: {
        window.close()
        Task { @MainActor in
          if self?.hud === window { self?.hud = nil }
        }
      }
    }
    hudWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.25, execute: work)
  }
}

struct HUDView: View {
  let profile: Profile
  let enabled: Bool
  let position: Int
  let total: Int

  var body: some View {
    HStack(spacing: 10) {
      ZStack {
        Circle().fill(Palette.accentGradient).frame(width: 22, height: 22)
        if let icon = profile.iconFile {
          ProfileIconView(file: icon, size: 14)
            .foregroundStyle(Palette.onAccent)
        } else {
          Image(systemName: profile.isAutoEQ ? "headphones" : "waveform")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Palette.onAccent)
        }
      }
      VStack(alignment: .leading, spacing: 1) {
        Text(profile.name)
          .roundedFont(11.5, weight: .semibold)
          .lineLimit(1)
        Text(enabled ? "Profile \(position) of \(total)" : "Bypassed")
          .roundedFont(9)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
      MiniCurve(profile: profile, enabled: enabled)
        .frame(width: 54, height: 24)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .frame(width: 232, height: 62)
    .background(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .fill(.ultraThinMaterial)
    )
    .glassCard(cornerRadius: 16)
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
  }
}

struct MiniCurve: View {
  let profile: Profile
  let enabled: Bool

  var body: some View {
    Canvas { context, size in
      var path = Path()
      let points = 40
      for step in 0...points {
        let t = Double(step) / Double(points)
        let frequency = 20 * pow(1000, t)
        let value = enabled ? profile.responseDB(at: frequency) : 0
        let clamped = max(-15, min(15, value))
        let x = t * size.width
        let y = (15 - clamped) / 30 * size.height
        if step == 0 { path.move(to: CGPoint(x: x, y: y)) }
        else { path.addLine(to: CGPoint(x: x, y: y)) }
      }
      context.stroke(path, with: .color(Palette.accent),
                     style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
    }
  }
}
