import SwiftUI
import AppKit
import QuartzCore

/// The same ring clips the native ink and contains the displaced pixels.
/// Everything outside the ring stays in its original view throughout a press.
struct LensRim: Equatable {
    let frame: CGRect
    let width: CGFloat
    init(center: CGPoint, half: CGFloat, radius: CGFloat) {
        frame = CGRect(x: center.x - half, y: center.y - radius, width: 2 * half, height: 2 * radius)
        width = min(10.5, radius * 0.5)
    }

    func keepingOriginal(in rect: CGRect, offset: CGPoint = .zero) -> CGPath {
        let path = CGMutablePath()
        path.addRect(rect)
        for inset in [CGFloat.zero, width] {
            let box = frame.offsetBy(dx: -offset.x, dy: -offset.y).insetBy(dx: inset, dy: inset)
            path.addRoundedRect(in: box, cornerWidth: box.height / 2, cornerHeight: box.height / 2)
        }
        return path
    }
}

@MainActor
final class RaisedPageLens: NSView {
    let body = CALayer()
    private var originBeforePress: CGPoint?
    // The source bitmap is sampled only within the curved edge. Never display it wholesale.
    private let foreground = CALayer()
    private var source: CGContext?
    private var textureRect = CGRect.zero
    private var density: CGFloat = 2
    private var ticker: Timer?
    var onRimChange: ((LensRim?) -> Void)?

    func prepare(_ rect: CGRect, draw: (CGContext) -> Void) {
        stopSampling()
        let scale = max(2, window?.backingScaleFactor ?? 2)
        guard !rect.isEmpty, rect.width * rect.height * scale * scale < 4_000_000,
              let context = CGContext(data: nil, width: Int(ceil(rect.width * scale)),
                height: Int(ceil(rect.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        draw(context)
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self),
              stride(from: 3, to: context.bytesPerRow * context.height, by: 4).contains(where: { pixels[$0] != 0 })
        else { return }
        textureRect = rect
        density = scale
        source = context
    }

    func stopSampling() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        ticker?.invalidate()
        ticker = nil
        if foreground.contents != nil { onRimChange?(nil) }
        foreground.contents = nil
        source = nil
    }

    // This is the only geometric transformation. The normal is radial on
    // the caps and vertical on the straight sides. Both joins are continuous.
    static func refracted(_ p: CGPoint, halfWidth: CGFloat, radius r: CGFloat) -> CGPoint {
        let straight = max(0, halfWidth - r)
        let dx = p.x - min(straight, max(-straight, p.x))
        let distance = hypot(dx, p.y)
        let depth = r - distance
        let width = min(10.5, r * 0.5)
        guard depth > 0, depth < width, distance > 0 else { return p }
        let t = depth / width
        let bend = width * 1.14 * sin(.pi * pow(t, 0.64)) * (1 - t)
        return CGPoint(x: p.x - dx / distance * bend, y: p.y - p.y / distance * bend)
    }

    private func sample(at center: CGPoint, scale: CGFloat = 1) {
        guard let src = source, let input = src.data?.assumingMemoryBound(to: UInt8.self),
              let dst = CGContext(data: nil, width: src.width, height: src.height, bitsPerComponent: 8,
                  bytesPerRow: src.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let output = dst.data?.assumingMemoryBound(to: UInt8.self) else { return }
        let stride = src.bytesPerRow
        // Only the sampled rim may contribute ink.
        memset(output, 0, stride * src.height)
        let cx = (center.x - textureRect.minX) * density
        let cy = (textureRect.maxY - center.y) * density
        let half = body.bounds.midX * density * scale
        let r = min(half, body.bounds.midY * density * scale)
        let left = max(0, Int(floor(cx - half)))
        let right = min(src.width, Int(ceil(cx + half)))
        let top = max(0, Int(floor(cy - r)))
        let bottom = min(src.height, Int(ceil(cy + r)))
        if left < right && top < bottom {
            for y in top..<bottom {
                for x in left..<right {
                    let point = CGPoint(x: (CGFloat(x) + 0.5 - cx) / density,
                                        y: (CGFloat(y) + 0.5 - cy) / density)
                    let q = Self.refracted(point, halfWidth: half / density, radius: r / density)
                    if q == point { continue }
                    let sx = cx + q.x * density - 0.5, sy = cy + q.y * density - 0.5
                    let i = Int(floor(sx)), j = Int(floor(sy))
                    let offset = y * stride + x * 4
                    guard i >= 0, j >= 0, i + 1 < src.width, j + 1 < src.height else { continue }
                    let u = sx - CGFloat(i), v = sy - CGFloat(j)
                    let base = j * stride + i * 4
                    for channel in 0..<4 {
                        let a = base + channel, b = a + stride
                        let upper = CGFloat(input[a]) * (1 - u) + CGFloat(input[a+4]) * u
                        let lower = CGFloat(input[b]) * (1 - u) + CGFloat(input[b+4]) * u
                        output[offset+channel] = UInt8(clamping: Int((upper * (1 - v) + lower * v).rounded()))
                    }
                }
            }
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        foreground.frame = textureRect
        foreground.contentsScale = density
        foreground.contents = dst.makeImage()
        if foreground.contents != nil {
            onRimChange?(LensRim(center: center, half: half / density, radius: r / density))
        } else { onRimChange?(nil) }
        CATransaction.commit()
    }

    // During click animations sample the displayed position, not the target.
    private func trackAnimation(for duration: Double, releasing: Bool) {
        ticker?.invalidate()
        guard source != nil else { return }
        let end = CACurrentMediaTime() + duration
        let timer = Timer(timeInterval: 1.0 / 90, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                if CACurrentMediaTime() >= end {
                    timer.invalidate()
                    if releasing { self.stopSampling() }
                    else { self.sample(at: self.body.position) }
                    return
                }
                if let layer = self.body.presentation(), layer.opacity > 0.02 {
                    self.sample(at: layer.position, scale: layer.transform.m11)
                }
            }
        }
        ticker = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private let rim = CAGradientLayer()
    private let maskRing = CAShapeLayer()
    private let inner = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        layer?.addSublayer(body)
        body.zPosition = 2
        body.opacity = 0
        layer?.addSublayer(foreground)
        body.addSublayer(inner)
        body.addSublayer(rim)
        rim.startPoint = CGPoint(x: 0, y: 0.82)
        rim.endPoint = CGPoint(x: 1, y: 0.18)
        maskRing.fillColor = nil
        maskRing.strokeColor = NSColor.black.cgColor
        maskRing.lineWidth = 1.2
        rim.mask = maskRing
        inner.borderWidth = 0.7
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var pressedAt: CFTimeInterval = 0
    private var configuration: (CGFloat, CGFloat, Bool)?
    func configure(width: CGFloat, height: CGFloat, dark: Bool) {
        if let configuration, configuration == (width, height, dark) { return }
        configuration = (width, height, dark)
        let h = height + 14
        let r = h / 2
        let size = CGRect(x: 0, y: 0, width: width + 18, height: h)
        body.bounds = size
        body.cornerRadius = size.height / 2
        // Never tint, blur or cast a shadow over the stationary labels.
        body.backgroundColor = nil
        inner.frame = size.insetBy(dx: 2, dy: 2)
        inner.cornerRadius = inner.bounds.height / 2
        inner.borderColor = NSColor.white.withAlphaComponent(dark ? 0.14 : 0.86).cgColor
        rim.frame = size
        maskRing.frame = size
        maskRing.path = CGPath(roundedRect: size.insetBy(dx: 0.6, dy: 0.6),
                                cornerWidth: r-0.6, cornerHeight: r-0.6, transform: nil)
        let edge = NSColor(white: dark ? 1 : 0.19, alpha: dark ? 0.46 : 0.24)
        rim.colors = [edge, NSColor.systemCyan.withAlphaComponent(0.34),
                      NSColor.white.withAlphaComponent(0.78), edge,
                      NSColor.systemOrange.withAlphaComponent(0.27), edge].map(\.cgColor)
        rim.locations = [0, 0.09, 0.29, 0.65, 0.90, 1]
    }
    private func animate(_ layer: CALayer, _ key: String, from: Any, to: Any, duration: Double) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.65, 0.35, 1)
        layer.add(animation, forKey: key)
    }

    func lift(from highlight: CALayer, to center: CGPoint, liftAllowed: Bool) {
        let start = body.presentation().flatMap { $0.opacity > 0.05 ? $0.position : nil }
            ?? highlight.presentation()?.position ?? highlight.position
        originBeforePress = start
        pressedAt = CACurrentMediaTime()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        body.removeAllAnimations()
        highlight.removeAllAnimations()
        body.position = center
        body.opacity = 0
        highlight.opacity = 1
        if liftAllowed {
            sample(at: start, scale: 0.75)
            trackAnimation(for: 0.25, releasing: false)
            body.opacity = 1
            highlight.opacity = 0
            animate(body, "position", from: start, to: body.position, duration: 0.25)
            animate(body, "opacity", from: 0, to: 1, duration: 0.075)
            let rise = CAKeyframeAnimation(keyPath: "transform.scale")
            rise.values = [0.75, 1.035, 1]
            rise.keyTimes = [0, 0.65, 1]
            rise.duration = 0.19
            rise.calculationMode = .cubic
            body.add(rise, forKey: "lift")
        } else {
            stopSampling()
            highlight.position = body.position
        }
        CATransaction.commit()
    }


    func follow(_ center: CGPoint, highlight: CALayer) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ticker?.invalidate()
        body.removeAnimation(forKey: "position")
        body.removeAnimation(forKey: "lift")
        body.position = center
        originBeforePress = nil
        if body.opacity == 0 { highlight.position = center } else {
            sample(at: center)
        }
        CATransaction.commit()
    }

    func settle(into highlight: CALayer, liftAllowed: Bool, restore: () -> Void) {
        let lifted = body.opacity > 0 && liftAllowed
        let visible = body.presentation().flatMap { $0.opacity > 0.01 ? $0 : nil }
        let from = visible?.position ?? originBeforePress ?? body.position
        let quick = CACurrentMediaTime() - pressedAt < 0.11
        CATransaction.begin(); CATransaction.setDisableActions(true)
        restore()
        body.position = highlight.position
        body.opacity = 0
        highlight.opacity = 1
        if lifted {
            let duration = quick ? 0.27 : 0.14
            if quick { trackAnimation(for: duration, releasing: true) }
            else { stopSampling() }
            animate(body, "position", from: from, to: highlight.position, duration: duration)
            animate(highlight, "position", from: from, to: highlight.position, duration: duration)
            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [visible?.transform.m11 ?? 0.75, 1, 0.76]
            scale.keyTimes = [0, quick ? 0.38 : 0.12, 1]
            scale.duration = duration
            scale.calculationMode = .cubic
            body.add(scale, forKey: "lift")
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [visible?.opacity ?? 0, 1, 0]
            fade.keyTimes = [0, quick ? 0.38 : 0.12, 1]
            fade.duration = duration
            body.add(fade, forKey: "opacity")
            // Bring the ordinary selection back only as the rim disappears.
            let reveal = CAKeyframeAnimation(keyPath: "opacity")
            reveal.values = [0, 0, 1]
            reveal.keyTimes = [0, 0.72, 1]
            reveal.duration = duration
            highlight.add(reveal, forKey: "opacity")
        } else {
            stopSampling()
            body.removeAllAnimations()
            highlight.removeAllAnimations()
        }
        CATransaction.commit()
    }
}

private struct WorkspaceAccentKey: EnvironmentKey {
    static let defaultValue = Color(nsColor: .controlAccentColor)
}
extension EnvironmentValues {
    var workspaceAccent: Color {
        get { self[WorkspaceAccentKey.self] }
        set { self[WorkspaceAccentKey.self] = newValue }
    }
}

private struct MinimalTabs: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var minimalTabs: Bool {
        get { self[MinimalTabs.self] }
        set { self[MinimalTabs.self] = newValue }
    }
}

private struct TabSlot {
    let id: AnyHashable
    let selected: Bool
    let anchor: Anchor<CGRect>
    let render: @MainActor (CGSize, CGFloat, Bool) -> CGImage?
    let action: () -> Void
}
private struct TabSlots: PreferenceKey {
    static var defaultValue: [TabSlot] { [] }
    static func reduce(value: inout [TabSlot], nextValue: () -> [TabSlot]) {
        value.append(contentsOf: nextValue())
    }
}

/// The original buttons remain the keyboard, accessibility and context-menu targets.
struct LiquidTab<Label: View>: View {
    let id: AnyHashable
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: {
            // Dismissing a contextual menu may send a secondary mouse-up
            // through the SwiftUI button. Only keyboard/AX or primary clicks select.
            if let event = NSApp.currentEvent {
                if event.type == .rightMouseDown || event.type == .rightMouseUp { return }
                if (event.type == .leftMouseDown || event.type == .leftMouseUp),
                   event.modifierFlags.contains(.control) { return }
            }
            action()
        }, label: label).buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .anchorPreference(key: TabSlots.self, value: .bounds) {
                [TabSlot(id: id, selected: selected, anchor: $0, render: { size, scale, dark in
                    let renderer = ImageRenderer(content: label().fixedSize(horizontal: true, vertical: false).frame(width: size.width, height: size.height)
                        .environment(\.colorScheme, dark ? .dark : .light))
                    renderer.scale = scale
                    return renderer.cgImage
                }, action: action)]
            }
    }
}

extension View {
    func liquidTabStrip() -> some View {
        modifier(TabStripPresentation())
    }
}

private struct OriginalInk: Shape {
    let rim: LensRim?
    func path(in rect: CGRect) -> Path {
        guard let rim else { return Path(rect) }
        return Path(rim.keepingOriginal(in: rect))
    }
}

private struct TabStripPresentation: ViewModifier {
    private typealias Local<T> = SwiftUI.State<T>
    @Local private var rim: LensRim?
    func body(content: Content) -> some View {
        content.clipShape(OriginalInk(rim: rim), style: FillStyle(eoFill: true))
            .overlayPreferenceValue(TabSlots.self) { slots in
                GeometryReader { proxy in
                    TabOverlay(slots: slots, frames: slots.map { proxy[$0.anchor] }, rim: $rim)
                        .accessibilityHidden(true)
                }
            }
    }
}

struct LiquidSegments<Value: Hashable>: View {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    let text: (Value) -> String
    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                LiquidTab(id: value, selected: selection == value, action: { selection = value }) {
                    Text(text(value)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .minimumScaleFactor(0.85).frame(maxWidth: .infinity, minHeight: 26)
                        .contentShape(Rectangle())
                }
            }
        }
        .liquidTabStrip()
        .padding(3).background(.quaternary.opacity(0.48), in: Capsule())
        .accessibilityElement(children: .contain).accessibilityLabel(title)
        .onMoveCommand { direction in
            guard let current = values.firstIndex(of: selection),
                  direction == .left || direction == .right else { return }
            let next = current + (direction == .left ? -1 : 1)
            if values.indices.contains(next) { selection = values[next] }
        }
    }
}

private struct TabOverlay: NSViewRepresentable {
    let slots: [TabSlot]
    let frames: [CGRect]
    @Binding var rim: LensRim?
    @Environment(\.isEnabled) var enabled
    @Environment(\.workspaceAccent) var accent
    @Environment(\.minimalTabs) var minimal
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var opaque
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.colorScheme) var scheme
    func makeNSView(context: Context) -> TabTrack { TabTrack(frame: .zero) }
    func updateNSView(_ view: TabTrack, context: Context) {
        view.setRimHandler { next in
            if rim != next { withTransaction(Transaction(animation: nil)) { rim = next } }
        }
        view.update(slots, frames: frames, enabled: enabled, dark: scheme == .dark,
                    simple: minimal || reduceMotion || opaque || contrast == .increased,
                    tint: NSColor(accent).withAlphaComponent(contrast == .increased ? 0.32 : 0.18))
    }
    static func dismantleNSView(_ view: TabTrack, coordinator: ()) { view.cancel() }
}

/// All geometry comes from the actual labels. The track never resizes the scroll view.
struct TabStripGeometry {
    let frames: [CGRect]
    func acceptsRelease(_ point: CGPoint, bounds: CGRect, visible: CGRect) -> Bool {
        // An unclipped lens can see the entire hosting view, including adjacent rows.
        let track = visible.intersection(bounds)
        guard !track.isEmpty, point.x.isFinite, point.y >= track.minY - 12,
              point.y <= track.maxY + 12, let index = target(at: point.x) else { return false }
        // Permit horizontal overshoot only if the endpoint is actually visible.
        return frames[index].intersects(track) && (point.x >= track.minX || track.minX <= bounds.minX)
            && (point.x <= track.maxX || track.maxX >= bounds.maxX)
    }
    func target(at x: CGFloat) -> Int? {
        frames.indices.min {
            max(0, abs(x-frames[$0].midX) - frames[$0].width/2) <
            max(0, abs(x-frames[$1].midX) - frames[$1].width/2)
        }
    }
    func shape(at x: CGFloat) -> (center: CGFloat, width: CGFloat)? {
        guard let first = frames.first, let last = frames.last else { return nil }
        let left = frames.last(where: { $0.midX <= x }) ?? first
        let right = frames.first(where: { $0.midX >= x }) ?? last
        let fraction = min(1, max(0, (x - left.midX) / max(1, right.midX - left.midX)))
        let width = left.width + (right.width - left.width) * fraction
        let center = min(right.midX, max(left.midX, x))
        return (center + min(6, max(-6, (x-center)*0.18)), width)
    }
}

private final class TabTrack: NSView {
    private let lens = RaisedPageLens(frame: .zero)
    func setRimHandler(_ handler: @escaping (LensRim?) -> Void) { lens.onRimChange = handler }
    private let highlight = CALayer()
    private var slots = [TabSlot]()
    private var frames = [CGRect]()
    private var enabled = true, dark = false, simple = false
    private var grab: (index: Int, x: CGFloat)?
    private var escapeMonitor: Any?
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        layer?.addSublayer(highlight)
        addSubview(lens)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); lens.frame = bounds }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { cancel(); lens.stopSampling() }
        super.viewWillMove(toWindow: newWindow)
    }

    func update(_ slots: [TabSlot], frames: [CGRect], enabled: Bool, dark: Bool, simple: Bool, tint: NSColor) {
        let old = self.slots.first(where: { $0.selected })?.id
        let next = slots.first(where: { $0.selected })?.id
        if grab != nil && (!enabled || self.simple != simple || self.frames != frames ||
            old != next || self.slots.map(\.id) != slots.map(\.id)) { cancel() }
        self.slots = slots
        self.frames = frames
        self.enabled = enabled
        self.dark = dark
        self.simple = simple
        CATransaction.begin(); CATransaction.setDisableActions(true)
        highlight.backgroundColor = tint.cgColor
        if grab == nil {
            let start = highlight.position
            restore(slots.firstIndex { $0.selected })
            let sliding = !simple && old != nil && old != next && start != highlight.position
            if sliding {
                let slide = CABasicAnimation(keyPath: "position")
                slide.fromValue = start; slide.toValue = highlight.position
                slide.duration = 0.18
                slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                highlight.add(slide, forKey: "position")
            }
        }
        CATransaction.commit()
    }
    private func restore(_ index: Int?) {
        highlight.isHidden = index == nil
        guard let index else { return }
        let frame = frames[index]
        highlight.bounds = CGRect(origin: .zero, size: frame.size)
        highlight.position = CGPoint(x: frame.midX, y: frame.midY)
        highlight.cornerRadius = frame.height / 2
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // Let native menus, secondary clicks, scrolling and drops reach the original buttons.
        guard enabled, let event = NSApp.currentEvent, event.type == .leftMouseDown,
              !event.modifierFlags.contains(.control) else { return nil }
        let p = convert(point, from: superview)
        return frames.contains(where: { $0.contains(p) }) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard enabled, let i = frames.firstIndex(where: { $0.contains(p) }) else { return }
        cancel()
        grab = (i, p.x)
        let frame = frames[i]
        configureLens(width: frame.width, height: frame.height)
        if !simple {
            let visible = visibleRect.intersection(bounds)
            let scale = max(2, window?.backingScaleFactor ?? 2)
            lens.prepare(visible) { context in
                for (slot, rect) in zip(slots, frames) where rect.intersects(visible) {
                    guard let image = slot.render(rect.size, scale, dark) else {
                        // Keep all native labels if even one source image is missing.
                        context.clear(visible)
                        return
                    }
                    context.draw(image, in: CGRect(x: rect.minX, y: bounds.height - rect.maxY,
                                                   width: rect.width, height: rect.height))
                }
            }
        }
        lens.lift(from: highlight, to: CGPoint(x: frame.midX, y: frame.midY), liftAllowed: !simple)
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, let self, self.grab != nil else { return event }
            self.cancel(); return nil
        }
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)),
            name: NSApplication.didResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)),
            name: NSWindow.willCloseNotification, object: window)
    }
    private func configureLens(width: CGFloat, height: CGFloat) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        lens.configure(width: width.rounded(), height: height, dark: dark)
        CATransaction.commit()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let grab else { return }
        let p = convert(event.locationInWindow, from: nil)
        let start = frames[grab.index]
        let offset = (start.midX - grab.x) * max(0, 1 - abs(p.x - grab.x) / (start.width * 0.55))
        let x = p.x + offset
        guard let (center, width) = TabStripGeometry(frames: frames).shape(at: x) else { return }
        if simple {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            highlight.bounds.size.width = width
            CATransaction.commit()
        } else {
            configureLens(width: width, height: start.height)
        }
        lens.follow(CGPoint(x: center, y: start.midY), highlight: highlight)
    }
    override func mouseUp(with event: NSEvent) {
        guard let grab else { return }
        let p = convert(event.locationInWindow, from: nil)
        let geometry = TabStripGeometry(frames: frames)
        guard geometry.acceptsRelease(p, bounds: bounds, visible: visibleRect) else { cancel(); return }
        let target = abs(p.x-grab.x) < 3 ? grab.index : geometry.target(at: p.x)
        guard let target else { cancel(); return }
        let action = slots[target].action
        finish(target)
        action()
    }
    @objc private func interrupted(_ notification: Notification) { cancel() }
    override func viewDidHide() { super.viewDidHide(); cancel() }
    func cancel() { finish(slots.firstIndex { $0.selected }) }
    private func finish(_ target: Int?) {
        guard grab != nil else { return }
        grab = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }
        NotificationCenter.default.removeObserver(self, name: NSApplication.didResignActiveNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        lens.settle(into: highlight, liftAllowed: !simple) { restore(target) }
    }
}
