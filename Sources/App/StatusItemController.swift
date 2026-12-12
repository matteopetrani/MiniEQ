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
  private var hosting: NSHostingView<PanelView>?
  /// The panel hangs from here (just below the menu bar icon) and grows or
  /// shrinks downwards, never below `panelFloor`.
  private var panelTop: CGFloat = 0
  private var panelFloor: CGFloat = 0
  private var fitScheduled = false
  private var lateFit: DispatchWorkItem?
  private var fitSubscription: AnyCancellable?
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

    // The panel is as tall as what it shows, so it refits when that changes
    // shape: the other tab, a filter added or removed, another screen.
    let profileShape = store.$profiles.combineLatest(store.$selectedID)
      .map { profiles, id -> [Int] in
        let profile = profiles.first { $0.id == id } ?? profiles.first
        return [profile?.mode == .parametric ? 1 : 0, profile?.filters?.count ?? 0]
      }
      .removeDuplicates()
      .map { _ in () }
    fitSubscription = Publishers.Merge3(
      profileShape,
      audio.objectWillChange.map { _ in () },
      panelState.objectWillChange.map { _ in () }
    )
    .sink { [weak self] in self?.scheduleFit() }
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

  static let cornerRadius: CGFloat = Metrics.panelRadius
  static let panelWidth: CGFloat = 372
  /// Least height of the AutoEQ library and icon screens, whose lists fill
  /// whatever room they get.
  static let listScreenHeight: CGFloat = 462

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

  /// The panel's surface (the window's content view) and the view that hosts
  /// the SwiftUI content. On macOS 26, Liquid Glass (`NSGlassEffectView`)
  /// inside a clear view clipped to the same rounded shape: the glass alone
  /// leaves faint pixels in the window's corners, from which the window
  /// server draws a square shadow. Before that, the popover material: its
  /// rounded shape comes from `maskImage`, not from the layer, because the
  /// window server uses the mask for the blurred material *and* for the window
  /// shadow. A layer corner radius only clips the content, which leaves a
  /// square shadow and square edges behind the rounded corners.
  private static func makePanelBackground() -> (surface: NSView, content: NSView) {
    if #available(macOS 26.0, *) {
      let glass = NSGlassEffectView()
      glass.style = .regular
      glass.cornerRadius = cornerRadius
      let content = NSView()
      glass.contentView = content
      let clip = NSView()
      clip.wantsLayer = true
      clip.layer?.cornerRadius = cornerRadius
      clip.layer?.cornerCurve = .continuous
      clip.layer?.masksToBounds = true
      glass.autoresizingMask = [.width, .height]
      clip.addSubview(glass)
      return (clip, content)
    }
    let effect = NSVisualEffectView()
    effect.material = .popover
    effect.blendingMode = .behindWindow
    effect.state = .active
    effect.maskImage = roundedMask(radius: cornerRadius)
    effect.wantsLayer = true
    effect.layer?.cornerRadius = cornerRadius  // clips the SwiftUI content to the same shape
    effect.layer?.masksToBounds = true
    return (effect, effect)
  }

  private func makePanelIfNeeded() -> MiniEQPanel {
    if let panel = panel { return panel }

    let (background, container) = Self.makePanelBackground()
    let hosting = NSHostingView(rootView: PanelView(
      store: store,
      audio: audio,
      state: panelState,
      onClose: { [weak self] in self?.hidePanel() }
    ))
    hosting.translatesAutoresizingMaskIntoConstraints = false
    // The panel follows the content's ideal height (see fitPanel). Without
    // the default min/max constraints and with low priorities, AppKit never
    // resizes the window on its own, which would move its top edge.
    hosting.sizingOptions = [.intrinsicContentSize]
    hosting.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    hosting.setContentHuggingPriority(.defaultLow, for: .vertical)
    self.hosting = hosting
    container.addSubview(hosting)
    NSLayoutConstraint.activate([
      hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      hosting.topAnchor.constraint(equalTo: container.topAnchor),
      hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor)
    ])

    let panel = MiniEQPanel(contentRect: .zero,
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: false)
    panel.contentView = background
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

    let buttonRect = buttonWindow.convertToScreen(
      button.convert(button.bounds, to: nil)
    )
    let width = Self.panelWidth
    var x = buttonRect.midX - width / 2
    panelTop = buttonRect.minY - 8
    panelFloor = panelTop - 462
    if let screen = buttonWindow.screen ?? NSScreen.main {
      let visible = screen.visibleFrame
      x = min(max(x, visible.minX + 8), visible.maxX - width - 8)
      panelFloor = visible.minY + 8
    }

    let height = fittingHeight(current: 0)
    panel.setFrame(CGRect(x: x, y: panelTop - height, width: width, height: height), display: true)
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(nil)
    // A hidden window is not redrawn, so the height above can be the last
    // screen's (closed while the AutoEQ results were showing): measure again.
    scheduleFit()
    audio.spectrum.isActive = true
    panel.invalidateShadow()

    outsideMonitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown]
    ) { [weak self] event in
      guard let self = self, let panel = self.panel else { return }
      let screenPoint = NSEvent.mouseLocation
      if !panel.frame.contains(screenPoint) { self.hidePanel() }
    }
  }

  private func scheduleFit() {
    // Again a moment later: in the running app SwiftUI can apply a change
    // after the next turn, and a measure taken before that keeps the old
    // screen's height (back from long AutoEQ results, the panel stayed as
    // tall as the screen). The second pass corrects it; when nothing
    // changed it costs one measure.
    lateFit?.cancel()
    let late = DispatchWorkItem { [weak self] in self?.fitPanel() }
    lateFit = late
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: late)

    guard !fitScheduled else { return }
    fitScheduled = true
    // On the next turn, once SwiftUI has applied the change.
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.fitScheduled = false
      self.fitPanel()
    }
  }

  /// Resizes the open panel to its content, keeping its top edge in place.
  private func fitPanel() {
    guard let panel = panel, panel.isVisible else { return }
    var frame = panel.frame
    let height = fittingHeight(current: frame.height)
    guard abs(height - frame.height) >= 0.5 || abs(frame.maxY - panelTop) >= 0.5 else { return }
    frame.origin.y = panelTop - height
    frame.size.height = height
    panel.setFrame(frame, display: true)
    panel.invalidateShadow()
  }

  /// The content's ideal height (every expert row unscrolled), within the
  /// room below the menu bar. The list screens keep the current height.
  private func fittingHeight(current: CGFloat) -> CGFloat {
    let wanted: CGFloat
    if panelState.showBrowser || panelState.iconTarget != nil {
      wanted = max(current, Self.listScreenHeight)
    } else {
      wanted = ceil(hosting?.fittingSize.height ?? Self.listScreenHeight)
    }
    return max(min(wanted, panelTop - panelFloor), 200)
  }

  private func hidePanel() {
    panelState.showBrowser = false
    panelState.iconTarget = nil
    panel?.orderOut(nil)
    audio.spectrum.isActive = false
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
          .panelFont(11.5, weight: .semibold)
          .lineLimit(1)
        Text(enabled ? "Profile \(position) of \(total)" : "Bypassed")
          .panelFont(9)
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
      // Before macOS 26 the module fill needs a material under it; glass
      // brings its own.
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .fill(Metrics.liquidGlass ? AnyShapeStyle(Color.clear) : AnyShapeStyle(.ultraThinMaterial))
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

