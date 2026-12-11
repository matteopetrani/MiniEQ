import SwiftUI

/// Colours and surfaces modelled on Control Center: the system accent for
/// anything that is on, light translucent modules on the panel material, and
/// white-filled sliders on a darker track.
enum Palette {
  /// The user's system accent colour, as Control Center uses for "on".
  static let accent = Color(nsColor: .controlAccentColor)
  static let accentDeep = accent
  /// Glyph colour on top of the accent.
  static let onAccent = Color.white
  static let danger = Color(red: 1.0, green: 0.42, blue: 0.42)

  static var accentGradient: LinearGradient {
    LinearGradient(colors: [accent, accentDeep], startPoint: .top, endPoint: .bottom)
  }

  /// A module (Control Center "tile") on the panel material.
  static let module = adaptive(dark: (1, 1, 1, 0.09), light: (1, 1, 1, 0.42))
  static let moduleEdge = adaptive(dark: (1, 1, 1, 0.07), light: (0, 0, 0, 0.04))
  /// A round control or chip that is off.
  static let control = adaptive(dark: (1, 1, 1, 0.12), light: (0, 0, 0, 0.07))
  /// Slider track and filled part.
  static let track = adaptive(dark: (0, 0, 0, 0.30), light: (0, 0, 0, 0.13))
  static let fill = adaptive(dark: (0.93, 0.93, 0.93, 1), light: (1, 1, 1, 1))
  /// Glyph drawn inside the white slider fill.
  static let onFill = adaptive(dark: (0.45, 0.45, 0.45, 1), light: (0.45, 0.45, 0.45, 1))
  /// The curve's inset background inside its module.
  static let inset = adaptive(dark: (0, 0, 0, 0.16), light: (0, 0, 0, 0.05))

  private static func adaptive(dark: (Double, Double, Double, Double),
                               light: (Double, Double, Double, Double)) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
      let c = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
      return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
    })
  }

  static var curveGradient: LinearGradient {
    LinearGradient(colors: [accent.opacity(0.55), accentDeep.opacity(0.05)],
                   startPoint: .top, endPoint: .bottom)
  }
}

/// Shapes that differ on macOS 26, where Control Center is Liquid Glass with
/// rounder corners.
enum Metrics {
  static var liquidGlass: Bool {
    if #available(macOS 26.0, *) { return true }
    return false
  }
  static let moduleRadius: CGFloat = liquidGlass ? 18 : 12
  static let panelRadius: CGFloat = liquidGlass ? 26 : 18
}

/// A module surface: Liquid Glass on macOS 26, as Control Center there;
/// before that, Control Center's translucent tile. `interactive` glass reacts
/// to the pointer (for modules that are buttons).
struct NativeGlass<S: InsettableShape>: ViewModifier {
  var shape: S
  var interactive = false

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(macOS 26.0, *) {
      content.glassEffect(.regular.interactive(interactive), in: shape)
    } else {
      content
        .background(Palette.module, in: shape)
        .overlay(shape.strokeBorder(Palette.moduleEdge, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.06), radius: 1, y: 0.5)
    }
  }
}

/// A control inside a module (round switch, chip): on macOS 26 interactive
/// glass, tinted with the accent when on; before that a plain fill.
struct ControlSurface<S: Shape>: ViewModifier {
  var shape: S
  var on: Bool

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(macOS 26.0, *) {
      content
        .glassEffect(.regular.tint(on ? Palette.accent : nil).interactive(), in: shape)
        .foregroundStyle(on ? Palette.onAccent : Color.primary)
    } else {
      content
        .background(shape.fill(on ? Palette.accent : Palette.control))
        .foregroundStyle(on ? Palette.onAccent : Color.primary)
    }
  }
}

/// Groups the glass of a screen's modules, so on macOS 26 they render as one
/// set and blend as Control Center's do. Nothing before macOS 26.
struct GlassGroup: ViewModifier {
  var spacing: CGFloat

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(macOS 26.0, *) {
      GlassEffectContainer(spacing: spacing) { content }
    } else {
      content
    }
  }
}

extension View {
  /// A Control Center module.
  func glassCard(cornerRadius: CGFloat = Metrics.moduleRadius, interactive: Bool = false) -> some View {
    modifier(NativeGlass(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                         interactive: interactive))
  }

  /// A round control: grey when off, the accent when on.
  func controlCircle(on: Bool = false) -> some View {
    modifier(ControlSurface(shape: Circle(), on: on))
  }

  /// A capsule control (profile chip): grey when off, the accent when on.
  func controlCapsule(on: Bool = false) -> some View {
    modifier(ControlSurface(shape: Capsule(), on: on))
  }

  func glassPill() -> some View {
    controlCapsule()
  }

  func glassCircle() -> some View {
    controlCircle()
  }

  func glassGroup(spacing: CGFloat = 10) -> some View {
    modifier(GlassGroup(spacing: spacing))
  }

  /// The system font at a size, as Control Center uses.
  func panelFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
    font(.system(size: size, weight: weight))
  }

  /// A module title: "Display", "Sound".
  func moduleTitle() -> some View {
    font(.system(size: 13, weight: .semibold))
  }
}

/// The response curve: log frequency axis, ±15 dB. With a `spectrum`, the
/// live output spectrum is drawn behind it on its own level scale.
/// `markers` are drawn as dots on the curve, one per band or filter; the one
/// at `hovered` (set by the faders or Expert rows, or by hovering the dot
/// itself) is enlarged, labelled and shows its own response.
struct CurveView: View {
  var profile: Profile
  var enabled: Bool
  var height: CGFloat = 104
  var spectrum: SpectrumAnalyzer? = nil
  var markers: [EQFilter] = []
  var hovered: Binding<Int?> = .constant(nil)

  private let minDB: Double = -15
  private let maxDB: Double = 15

  private func xPosition(_ frequency: Double, width: Double) -> Double {
    let t = log(Swift.max(20, Swift.min(20_000, frequency)) / 20) / log(1000)
    return t * width
  }

  private func yPosition(_ db: Double, height: Double) -> Double {
    let clamped = Swift.max(minDB, Swift.min(maxDB, db))
    return (maxDB - clamped) / (maxDB - minDB) * height
  }

  private func markerPoint(_ filter: EQFilter, in size: CGSize) -> CGPoint {
    let db = enabled ? profile.responseDB(at: filter.frequency) : 0
    return CGPoint(x: xPosition(filter.frequency, width: size.width),
                   y: yPosition(db, height: size.height))
  }

  private var highlighted: Int? {
    guard let index = hovered.wrappedValue, markers.indices.contains(index) else { return nil }
    return index
  }

  var body: some View {
    Canvas { context, size in
      let rect = CGRect(origin: .zero, size: size)
      var path = Path()

      let points = 160
      for step in 0...points {
        let t = Double(step) / Double(points)
        let frequency = 20 * pow(1000, t) // 20 Hz … 20 kHz
        let value = enabled ? profile.responseDB(at: frequency) : 0
        let clamped = Swift.max(minDB, Swift.min(maxDB, value))
        let x = t * size.width
        let y = (maxDB - clamped) / (maxDB - minDB) * size.height
        if step == 0 { path.move(to: CGPoint(x: x, y: y)) }
        else { path.addLine(to: CGPoint(x: x, y: y)) }
      }

      // Grid
      for frequency in [100.0, 1_000.0, 10_000.0] {
        let t = log(frequency / 20) / log(1000)
        let x = t * size.width
        var line = Path()
        line.move(to: CGPoint(x: x, y: 0))
        line.addLine(to: CGPoint(x: x, y: size.height))
        context.stroke(line, with: .color(.primary.opacity(0.10)), lineWidth: 0.5)
      }
      var zero = Path()
      zero.move(to: CGPoint(x: 0, y: size.height / 2))
      zero.addLine(to: CGPoint(x: size.width, y: size.height / 2))
      context.stroke(zero, with: .color(.primary.opacity(0.28)),
                     style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))

      // Fill under the curve down to the zero line.
      var fill = path
      fill.addLine(to: CGPoint(x: size.width, y: size.height / 2))
      fill.addLine(to: CGPoint(x: 0, y: size.height / 2))
      fill.closeSubpath()
      context.fill(fill, with: .linearGradient(
        Gradient(colors: [Palette.accent.opacity(enabled ? 0.35 : 0.10), .clear]),
        startPoint: CGPoint(x: 0, y: 0),
        endPoint: CGPoint(x: 0, y: rect.height)
      ))

      context.stroke(path, with: .linearGradient(
        Gradient(colors: [Palette.accent, Palette.accentDeep]),
        startPoint: .zero,
        endPoint: CGPoint(x: size.width, y: size.height)
      ), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

      // Glow
      context.stroke(path, with: .color(Palette.accent.opacity(enabled ? 0.25 : 0)),
                     style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))

      drawMarkers(in: &context, size: size)
    }
    .overlay { markerOverlay }
    .frame(height: height)
    .background {
      if let spectrum = spectrum {
        SpectrumLayer(analyzer: spectrum)
          .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
    }
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(Palette.inset)
    )
    .animation(.easeInOut(duration: 0.22), value: profile)
  }
}

extension CurveView {
  /// The hovered filter's own response, then a dot per filter on the curve.
  fileprivate func drawMarkers(in context: inout GraphicsContext, size: CGSize) {
    guard !markers.isEmpty else { return }
    let zeroY = size.height / 2

    if let index = highlighted, enabled {
      let filter = markers[index]
      var own = Path()
      own.move(to: CGPoint(x: 0, y: zeroY))
      let points = 160
      for step in 0...points {
        let t = Double(step) / Double(points)
        let db = filter.responseDB(at: 20 * pow(1000, t))
        own.addLine(to: CGPoint(x: t * size.width, y: yPosition(db, height: size.height)))
      }
      own.addLine(to: CGPoint(x: size.width, y: zeroY))
      own.closeSubpath()
      context.fill(own, with: .color(Palette.accentDeep.opacity(0.22)))
    }

    for (index, filter) in markers.enumerated() where index != highlighted {
      let point = markerPoint(filter, in: size)
      let dot = Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6))
      context.fill(dot, with: .color(Palette.accentDeep.opacity(enabled ? 0.9 : 0.35)))
      context.stroke(dot, with: .color(.primary.opacity(0.35)), lineWidth: 0.5)
    }
    if let index = highlighted {
      let point = markerPoint(markers[index], in: size)
      let halo = Path(ellipseIn: CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18))
      context.fill(halo, with: .color(Palette.accentDeep.opacity(0.25)))
      let dot = Path(ellipseIn: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
      context.fill(dot, with: .color(Palette.accentDeep))
      context.stroke(dot, with: .color(.white), lineWidth: 1.5)
    }
  }

  /// Hovering near a dot highlights it (and its fader or row); the
  /// highlighted one gets a label with its settings.
  @ViewBuilder
  fileprivate var markerOverlay: some View {
    if !markers.isEmpty {
      GeometryReader { geo in
        ZStack(alignment: .topLeading) {
          Color.clear
            .contentShape(Rectangle())
            .onContinuousHover { phase in
              switch phase {
              case .active(let location):
                let nearest = markers.indices.min { a, b in
                  distance(markerPoint(markers[a], in: geo.size), location)
                    < distance(markerPoint(markers[b], in: geo.size), location)
                }
                if let nearest = nearest,
                   distance(markerPoint(markers[nearest], in: geo.size), location) < 16 {
                  if hovered.wrappedValue != nearest { hovered.wrappedValue = nearest }
                } else if hovered.wrappedValue != nil {
                  hovered.wrappedValue = nil
                }
              case .ended:
                hovered.wrappedValue = nil
              }
            }

          if let index = highlighted {
            let point = markerPoint(markers[index], in: geo.size)
            MarkerLabel(filter: markers[index])
              .fixedSize()
              .alignmentGuide(.leading) { d in
                let x = point.x - d.width / 2
                return -Swift.max(4, Swift.min(geo.size.width - d.width - 4, x))
              }
              .alignmentGuide(.top) { d in
                // Above the dot, or below it when it sits near the top.
                let y = point.y > d.height + 14 ? point.y - d.height - 10 : point.y + 10
                return -y
              }
              .allowsHitTesting(false)
          }
        }
      }
    }
  }

  private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    hypot(a.x - b.x, a.y - b.y)
  }
}

/// "1 kHz · +3.0 dB", with the type and Q for Expert filters.
private struct MarkerLabel: View {
  let filter: EQFilter

  var body: some View {
    Text(text)
      .font(.system(size: 9.5, weight: .semibold))
      .monospacedDigit()
      .padding(.horizontal, 6)
      .padding(.vertical, 2.5)
      .background(.regularMaterial, in: Capsule())
      .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
  }

  private var text: String {
    let f = filter.frequency
    let frequency = f >= 1000
      ? String(format: f >= 10_000 || f.truncatingRemainder(dividingBy: 1000) == 0 ? "%.0f kHz" : "%.1f kHz", f / 1000)
      : String(format: "%.0f Hz", f)
    var parts = [frequency]
    if filter.type.usesGain { parts.append(String(format: "%+.1f dB", filter.gain)) }
    if filter.type != .peak || filter.q != EQBand.q {
      parts.insert(filter.type.displayName, at: 0)
      parts.append(String(format: "Q %.2f", filter.q))
    }
    return parts.joined(separator: " · ")
  }
}

/// The live spectrum as a soft filled area rising from the bottom edge. It
/// observes the analyzer by itself, so its 30 Hz updates redraw only this layer.
struct SpectrumLayer: View {
  @ObservedObject var analyzer: SpectrumAnalyzer

  /// Level scale: dBFS at the bottom and top edges.
  private let floorDB: Float = -90
  private let topDB: Float = -6

  var body: some View {
    Canvas { context, size in
      guard analyzer.hasSignal else { return }
      let levels = analyzer.levels
      let last = levels.count - 1
      var line = Path()
      for (index, level) in levels.enumerated() {
        let t = Double(index) / Double(last)
        let clamped = Swift.max(floorDB, Swift.min(topDB, level))
        let y = Double((topDB - clamped) / (topDB - floorDB)) * size.height
        let point = CGPoint(x: t * size.width, y: y)
        if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
      }
      var area = line
      area.addLine(to: CGPoint(x: size.width, y: size.height))
      area.addLine(to: CGPoint(x: 0, y: size.height))
      area.closeSubpath()
      context.fill(area, with: .linearGradient(
        Gradient(colors: [Color.primary.opacity(0.14), Color.primary.opacity(0.04)]),
        startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
      context.stroke(line, with: .color(.primary.opacity(0.18)),
                     style: StrokeStyle(lineWidth: 1, lineJoin: .round))
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// A number shown as plain text. Clicking it turns it into a text field with
/// everything selected; a comma or a period both work as the decimal separator.
/// While editing, ↑/↓ step by one unit of the last shown digit (⇧ for ten) and
/// apply at once; Return keeps the value, Esc restores the one before editing.
/// Nothing is focused or written back unless the user actually edits it.
/// A container that moves editing between fields (the Expert table) passes
/// `focusRequest` and `onTab`; elsewhere ⇥ just ends the edit.
struct EditableNumber: View {
  let value: Double
  let range: ClosedRange<Double>
  var decimals: Int = 1
  /// Shows a "+" on positive values and "0" for zero, as dB values do.
  var signed: Bool = false
  var width: CGFloat = 32
  var fontSize: CGFloat = 9
  var dimmed: Bool = false
  /// Turning true starts editing, as a click does.
  var focusRequest: Bool = false
  /// ⇥ (forward) or ⇧⇥ keeps the value and calls this, after the edit ends.
  var onTab: ((_ forward: Bool) -> Void)? = nil
  /// Called when editing starts (true) and ends (false), however it ends.
  var onEditingChanged: ((Bool) -> Void)? = nil
  let onChange: (Double) -> Void

  @State private var editing = false
  @State private var draft = ""
  @State private var hovering = false
  /// The value when editing started, for Esc.
  @State private var original = 0.0
  /// The last value this field sent, so its own echo does not end the edit.
  @State private var sent: Double?

  var body: some View {
    Group {
      if editing {
        NumberField(text: $draft,
                    fontSize: fontSize,
                    onStep: step,
                    onCommit: { finish(commit: true) },
                    onCancel: { finish(commit: false) },
                    onTab: onTab.map { next in
                      { forward in
                        finish(commit: true)
                        next(forward)
                      }
                    })
      } else {
        Text(formatted(value))
          .foregroundStyle(dimmed || (signed && abs(value) < 0.05) ? Color.secondary : Color.primary)
          .onTapGesture { begin() }
      }
    }
    .font(.system(size: fontSize, weight: .semibold))
    .monospacedDigit()
    .multilineTextAlignment(.center)
    .frame(width: width, height: fontSize + 5)
    .padding(.vertical, 1)
    .background(
      RoundedRectangle(cornerRadius: 4, style: .continuous)
        .fill(editing ? Palette.accent.opacity(0.16)
                      : (hovering ? Color.primary.opacity(0.10) : Color.primary.opacity(0.05)))
    )
    .contentShape(Rectangle())
    .onHover { hovering = $0 }
    // A different profile or an outside change cancels any edit in progress.
    .onChange(of: value) { _, newValue in
      if let sent = sent, abs(sent - newValue) < 1e-9 { return }
      stopEditing()
    }
    .onChange(of: focusRequest) { _, requested in
      if requested { begin() }
    }
    .onAppear {
      if focusRequest { begin() }
    }
  }

  private func begin() {
    guard !editing else { return }
    original = value
    sent = nil
    draft = plain(value)
    editing = true
    onEditingChanged?(true)
  }

  private func stopEditing() {
    guard editing else { return }
    editing = false
    onEditingChanged?(false)
  }

  /// One arrow press: returns the new text for the field.
  private func step(up: Bool, large: Bool) -> String {
    let unit = pow(10, -Double(decimals)) * (large ? 10 : 1)
    let current = Self.parse(draft, in: range, decimals: decimals) ?? value
    let next = Self.parse(plain(current + (up ? unit : -unit)), in: range, decimals: decimals) ?? current
    draft = plain(next)
    if next != value {
      sent = next
      onChange(next)
    }
    return draft
  }

  private func finish(commit: Bool) {
    guard editing else { return }
    stopEditing()
    if !commit {
      if value != original { onChange(original) }
      return
    }
    guard let parsed = Self.parse(draft, in: range, decimals: decimals), parsed != value else { return }
    onChange(parsed)
  }

  /// Accepts "5,3", "−2", "  +4.25  "; clamps to `range` and rounds to `decimals`.
  static func parse(_ text: String, in range: ClosedRange<Double>, decimals: Int = 1) -> Double? {
    let normalized = text
      .replacingOccurrences(of: ",", with: ".")
      .replacingOccurrences(of: "\u{2212}", with: "-")
      .replacingOccurrences(of: "\u{FF0B}", with: "+")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let parsed = Double(normalized), parsed.isFinite else { return nil }
    let clamped = Swift.min(range.upperBound, Swift.max(range.lowerBound, parsed))
    let scale = pow(10, Double(decimals))
    return (clamped * scale).rounded() / scale
  }

  private func plain(_ number: Double) -> String {
    String(format: "%.\(decimals)f", number)
  }

  private func formatted(_ number: Double) -> String {
    if signed {
      return abs(number) < 0.05 ? "0" : String(format: "%+.\(decimals)f", number)
    }
    return String(format: "%.\(decimals)f", number)
  }
}

/// The text field used while editing a number. AppKit hands the arrow keys to
/// the delegate as `moveUp:`/`moveDown:` before the field moves its cursor,
/// which is the reliable place to turn them into steps; ⇥ and ⇧⇥ arrive the
/// same way as `insertTab:`/`insertBacktab:`.
struct NumberField: NSViewRepresentable {
  @Binding var text: String
  var fontSize: CGFloat
  var onStep: (_ up: Bool, _ large: Bool) -> String
  var onCommit: () -> Void
  var onCancel: () -> Void
  /// Handles ⇥/⇧⇥ instead of the field's default (end editing, next key view).
  var onTab: ((_ forward: Bool) -> Void)? = nil

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> NSTextField {
    let field = FocusingTextField(string: text)
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.alignment = .center
    field.usesSingleLineMode = true
    field.lineBreakMode = .byClipping
    field.textColor = NSColor(Palette.accent)
    let base = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
    field.font = base
    field.delegate = context.coordinator
    return field
  }

  /// Takes the keyboard, with its text selected, as soon as it is in a window.
  /// Asking from `makeNSView` can come before SwiftUI has inserted it.
  final class FocusingTextField: NSTextField {
    private var focused = false

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard !focused, let window = window else { return }
      focused = true
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.window === window else { return }
        window.makeFirstResponder(self)
        self.currentEditor()?.selectAll(nil)
      }
    }
  }

  func updateNSView(_ field: NSTextField, context: Context) {
    context.coordinator.parent = self
    if field.stringValue != text { field.stringValue = text }
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var parent: NumberField
    private var done = false

    init(_ parent: NumberField) { self.parent = parent }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSTextField else { return }
      parent.text = field.stringValue
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      switch selector {
      case #selector(NSResponder.moveUp(_:)): step(textView, up: true, large: false)
      case #selector(NSResponder.moveDown(_:)): step(textView, up: false, large: false)
      case #selector(NSResponder.moveUpAndModifySelection(_:)): step(textView, up: true, large: true)
      case #selector(NSResponder.moveDownAndModifySelection(_:)): step(textView, up: false, large: true)
      case #selector(NSResponder.insertNewline(_:)): end(commit: true)
      case #selector(NSResponder.cancelOperation(_:)): end(commit: false)
      case #selector(NSResponder.insertTab(_:)) where parent.onTab != nil: tab(forward: true)
      case #selector(NSResponder.insertBacktab(_:)) where parent.onTab != nil: tab(forward: false)
      default: return false
      }
      return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
      end(commit: true)
    }

    private func step(_ textView: NSTextView, up: Bool, large: Bool) {
      let text = parent.onStep(up, large)
      textView.string = text
      textView.selectAll(nil)
    }

    private func end(commit: Bool) {
      guard !done else { return }
      done = true
      commit ? parent.onCommit() : parent.onCancel()
    }

    /// `onTab` keeps the value itself, so the edit is over either way.
    private func tab(forward: Bool) {
      guard !done else { return }
      done = true
      parent.onTab?(forward)
    }
  }
}

/// Lets ⇥ start keyboard editing in a container whose number fields are plain
/// text until clicked: ⇥ or ⇧⇥ in the view's window, while no text field or
/// other control has the keyboard there, calls `onTab` instead of moving the
/// key view. Active only while the view is in a window; it never takes clicks.
struct TabKeyCatcher: NSViewRepresentable {
  var onTab: (_ forward: Bool) -> Void

  func makeNSView(context: Context) -> CatcherView {
    let view = CatcherView()
    view.onTab = onTab
    return view
  }

  func updateNSView(_ view: CatcherView, context: Context) {
    view.onTab = onTab
  }

  static func dismantleNSView(_ view: CatcherView, coordinator: ()) {
    view.stopMonitoring()
  }

  final class CatcherView: NSView {
    var onTab: ((Bool) -> Void)?
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stopMonitoring()
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self = self, let window = self.window, event.window === window,
              event.keyCode == 48, // Tab
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              window.attachedSheet == nil,
              !(window.firstResponder is NSText),
              !(window.firstResponder is NSControl) else { return event }
        self.onTab?(!event.modifierFlags.contains(.shift))
        return nil
      }
    }

    func stopMonitoring() {
      if let monitor = monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
  }
}

/// A dB value: one decimal, signed.
struct EditableDB: View {
  let value: Double
  let range: ClosedRange<Double>
  var width: CGFloat = 32
  var fontSize: CGFloat = 9
  let onChange: (Double) -> Void

  var body: some View {
    EditableNumber(value: value, range: range, decimals: 1, signed: true,
                   width: width, fontSize: fontSize, onChange: onChange)
  }
}

/// A Control Center slider: a thick capsule track, a white fill and a white
/// knob at the end of the fill. The fill starts at `origin` (0 dB for the
/// bands, the bottom of the range for the preamp). An optional `icon` sits
/// inside the fill at the start, as the Display and Sound sliders show theirs.
/// Click or drag anywhere on it to set the value.
struct Fader: View {
  let value: Double
  let range: ClosedRange<Double>
  var vertical = true
  /// Track thickness, which is also the knob's diameter.
  var thickness: CGFloat = 20
  var origin: Double? = 0
  var icon: String? = nil
  let onChange: (Double) -> Void

  var body: some View {
    GeometryReader { geo in
      let length = vertical ? geo.size.height : geo.size.width
      let cross = (vertical ? geo.size.width : geo.size.height) / 2
      let knob = thickness
      let usable = max(length - knob, 1)
      let span = range.upperBound - range.lowerBound
      let position = { (v: Double) -> CGFloat in
        let n = min(max((v - range.lowerBound) / span, 0), 1)
        return knob / 2 + usable * CGFloat(vertical ? 1 - n : n)
      }
      let knobAt = position(value)
      // Without an origin the fill starts at the track's end (rounded by the clip).
      let originAt = origin.map(position) ?? (vertical ? length : 0)
      let lo = min(knobAt, originAt), hi = max(knobAt, originAt)

      ZStack {
        Rectangle().fill(Palette.track)
        // Square ends: from the origin line to the knob's centre.
        Rectangle()
          .fill(Palette.fill)
          .frame(width: vertical ? thickness : max(hi - lo, 0), height: vertical ? max(hi - lo, 0) : thickness)
          .position(at((lo + hi) / 2, cross))
        if let origin = origin, origin > range.lowerBound, origin < range.upperBound {
          // The origin mark (0 dB).
          Rectangle()
            .fill(Color.primary.opacity(0.25))
            .frame(width: vertical ? thickness : 1, height: vertical ? 1 : thickness)
            .position(at(originAt, cross))
        }
        if let icon = icon {
          Image(systemName: icon)
            .font(.system(size: knob * 0.5, weight: .medium))
            .foregroundStyle(Palette.onFill)
            .frame(width: knob, height: knob)
            .position(at(vertical ? length - knob / 2 : knob / 2, cross))
        }
        Circle()
          .fill(Palette.fill)
          .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
          .frame(width: knob, height: knob)
          .shadow(color: .black.opacity(0.28), radius: 1.5, y: 0.5)
          .position(at(knobAt, cross))
      }
      .clipShape(Capsule())
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0).onChanged { drag in
          let p = vertical ? drag.location.y : drag.location.x
          let clamped = min(max(p, knob / 2), length - knob / 2)
          var n = Double((clamped - knob / 2) / usable)
          if vertical { n = 1 - n }
          onChange(((range.lowerBound + n * span) * 10).rounded() / 10)
        }
      )
    }
    .frame(width: vertical ? thickness : nil, height: vertical ? nil : thickness)
    .accessibilityElement()
    .accessibilityValue(String(format: "%.1f dB", value))
    .accessibilityAdjustableAction { direction in
      let step = direction == .increment ? 0.5 : -0.5
      onChange(min(max(value + step, range.lowerBound), range.upperBound))
    }
  }

  private func at(_ along: CGFloat, _ cross: CGFloat) -> CGPoint {
    vertical ? CGPoint(x: cross, y: along) : CGPoint(x: along, y: cross)
  }
}

/// One EQ band: an editable dB value above a vertical fader.
struct BandFader: View {
  let label: String
  let value: Double
  let range: ClosedRange<Double>
  /// Its dot on the curve is highlighted (hovering either one).
  var highlighted = false
  var onHover: (Bool) -> Void = { _ in }
  let onChange: (Double) -> Void

  var body: some View {
    VStack(spacing: 5) {
      EditableDB(value: value, range: range, onChange: onChange)
      Fader(value: value, range: range, onChange: onChange)
        .accessibilityLabel("\(label) Hz")
      Text(label)
        .font(.system(size: 10, weight: highlighted ? .semibold : .regular))
        .foregroundStyle(highlighted ? Palette.accent : .secondary)
    }
    .frame(maxWidth: .infinity)
    .contentShape(Rectangle())
    .onHover(perform: onHover)
  }
}

struct ProfileChip: View {
  let profile: Profile
  let selected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if let icon = profile.iconFile {
          ProfileIconView(file: icon, size: 13)
        } else if profile.isAutoEQ {
          Image(systemName: "headphones")
            .font(.system(size: 10, weight: .semibold))
        }
        Text(profile.name)
          .panelFont(12, weight: selected ? .semibold : .medium)
          .lineLimit(1)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .controlCapsule(on: selected)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
  }
}
