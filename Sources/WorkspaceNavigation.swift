import AppKit
import QuartzCore

@MainActor
private class LiquidControlButton: NSButton {
    var liquidFeedbackEnabled = false { didSet { updateFeedback(animated: false) } }
    var drawsSurface = false { didSet { updateFeedback(animated: false) } }
    private var hoverTracking: NSTrackingArea?
    private var hovered = false
    private var pressed = false
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); hoverTracking = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateFeedback(animated: true) }
    override func mouseExited(with event: NSEvent) { hovered = false; updateFeedback(animated: true) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateFeedback(animated: false) }
    override func layout() { super.layout(); updateFeedback(animated: false) }
    private func updateFeedback(animated: Bool) {
        wantsLayer = true
        let active = hovered && isEnabled && liquidFeedbackEnabled
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || window == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        CATransaction.setAnimationDuration(0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.cornerRadius = bounds.height / 2
            layer?.borderWidth = active ? 0.7 : drawsSurface ? 0.5 : 0
            layer?.borderColor = (active ? NSColor.white.withAlphaComponent(0.4) : NSColor.labelColor.withAlphaComponent(0.12)).cgColor
            layer?.backgroundColor = (drawsSurface ? (active ? WorkspaceColors.surface : WorkspaceColors.chrome)
                : NSColor.labelColor.withAlphaComponent(active ? 0.055 : 0)).cgColor
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = active ? 0.12 : 0
            layer?.shadowRadius = active ? 6 : 0
            layer?.shadowOffset = CGSize(width: 0, height: -2)
        }
        CATransaction.commit()
        alphaValue = pressed ? 0.82 : 1
    }
    override func mouseDown(with event: NSEvent) {
        pressed = true; updateFeedback(animated: true)
        super.mouseDown(with: event)
        pressed = false; updateFeedback(animated: true)
    }
}
@MainActor
private final class PageNavigationButton: LiquidControlButton {
    weak var switcher: PageSwitcher?
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let switcher else { return }
        switcher.beginScrub(index: tag, at: switcher.convert(event.locationInWindow, from: nil))
    }
    override func mouseDragged(with event: NSEvent) {
        guard let switcher else { return }
        switcher.dragScrub(to: switcher.convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        guard let switcher else { return }
        switcher.endScrub(at: switcher.convert(event.locationInWindow, from: nil))
    }
}

@MainActor
final class PageSwitcher: NSView {
    static let size = NSSize(width: 304, height: 36)
    var accent: NSColor? { didSet { updateColors() } }
    var minimalEffects = false { didSet { needsLayout = true } }
    var liquidFeedbackEnabled = false {
        didSet {
            updateButtonHover()
            updateColors()
        }
    }
    var clearGlassEnabled = false { didSet { updateColors() } }
    private let chrome = NSView()
    private let raised = RaisedPageLens(frame: .zero)
    private var scrub: PageScrub?
    private let highlight = CALayer()
    private let reflection = CAGradientLayer()
    private var buttons: [NSButton] = []
    private(set) var selectedMode: WorkspaceMode
    private(set) var pagePosition: CGFloat
    var onSelect: ((WorkspaceMode) -> Void)?

    init(selected: WorkspaceMode) {
        selectedMode = selected
        pagePosition = CGFloat(selected.rawValue)
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.borderWidth = 0.5
        clipsToBounds = false
        layer?.masksToBounds = false
        chrome.wantsLayer = true
        chrome.layer?.cornerRadius = 18
        chrome.layer?.masksToBounds = true
        chrome.frame = bounds
        addSubview(chrome)
        addSubview(raised)
        raised.onRimChange = { [weak self] rim in
            self?.clipButtonInk(at: rim)
        }
        chrome.layer?.addSublayer(highlight)
        highlight.masksToBounds = true
        reflection.colors = [0.0, 0.32, 0.0].map { NSColor.white.withAlphaComponent($0).cgColor }
        reflection.opacity = 0
        highlight.addSublayer(reflection)
        highlight.actions = ["position": NSNull(), "bounds": NSNull(), "backgroundColor": NSNull()]
        for (index, mode) in WorkspaceMode.allCases.enumerated() {
            let button = PageNavigationButton(title: mode.title, target: self, action: #selector(selectPage(_:)))
            button.switcher = self
            button.tag = index
            button.isBordered = false
            button.font = .systemFont(ofSize: 13, weight: .medium)
            button.setButtonType(.momentaryChange)
            (button.cell as? NSButtonCell)?.highlightsBy = []
            button.setAccessibilityRole(.radioButton)
            button.toolTip = "\(mode.subtitle)（⌘\(index + 1)）"
            chrome.addSubview(button)
            buttons.append(button)
        }
        setAccessibilityElement(false)
        updateSelection(selected)
        updateColors()
        layout()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var intrinsicContentSize: NSSize { Self.size }
    override var allowsVibrancy: Bool { false }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateColors(); needsLayout = true }
    // Use a solid, adaptive toolbar base. System glass in an NSToolbar can
    // composite over sibling views and blur the entire button row.
    private var titleInk: NSColor {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1)
            : NSColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 1)
    }
    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            // Opaque semantic colors keep moving content from changing the control's outline.
            layer?.backgroundColor = (clearGlassEnabled ? WorkspaceColors.surface : WorkspaceColors.chrome).cgColor
            for button in buttons {
                button.contentTintColor = titleInk
            }
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.separatorColor.cgColor
            highlight.backgroundColor = accent?.withAlphaComponent(0.19).cgColor ?? NSColor.quaternaryLabelColor.cgColor
        }
    }
    override func layout() {
        super.layout()
        raised.frame = bounds
        chrome.frame = bounds
        let slot = (bounds.width - 8) / CGFloat(WorkspaceMode.allCases.count)
        for (index, button) in buttons.enumerated() {
            button.frame = NSRect(x: 4 + CGFloat(index) * slot, y: 4, width: slot, height: bounds.height - 8)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        raised.configure(width: slot, height: bounds.height - 8, dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        if scrub == nil { updateHighlightGeometry() }
        CATransaction.commit()
    }
    private var motionAllowed: Bool {
        !minimalEffects && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    private var liftAllowed: Bool {
        motionAllowed && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency &&
            !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    private func updateButtonHover() {
        for button in buttons {
            (button as? LiquidControlButton)?.liquidFeedbackEnabled = liquidFeedbackEnabled && scrub == nil
        }
    }
    private func clipButtonInk(at rim: LensRim?) {
        for button in buttons {
            guard let layer = button.layer else { continue }
            guard let rim, rim.frame.intersects(button.frame) else {
                layer.mask = nil
                continue
            }
            let mask = (layer.mask as? CAShapeLayer) ?? CAShapeLayer()
            mask.frame = button.bounds
            mask.fillRule = .evenOdd
            mask.path = rim.keepingOriginal(in: button.bounds, offset: button.frame.origin)
            if layer.mask !== mask { layer.mask = mask }
        }
    }

    private func drawTitleInk(in context: CGContext) {
        // Cached toolbar views can contain pale template ink intended for
        // system compositing. Draw only the title at the actual backing scale.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for button in buttons {
                let title = button.title as NSString
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: button.font ?? NSFont.systemFont(ofSize: 13, weight: .medium),
                    .foregroundColor: titleInk
                ]
                let size = title.size(withAttributes: attributes)
                title.draw(at: CGPoint(x: button.frame.midX - size.width / 2,
                                       y: button.frame.midY - size.height / 2), withAttributes: attributes)
            }
        }
    }

    func beginScrub(index: Int, at point: CGPoint) {
        guard buttons.indices.contains(index) else { return }
        let next = PageScrub(index: index, x: point.x, width: bounds.width, count: buttons.count)
        scrub = next
        updateButtonHover()
        if liftAllowed {
            raised.prepare(bounds) { drawTitleInk(in: $0) }
        }
        raised.lift(from: highlight, to: highlightCenter(at: next.start), liftAllowed: liftAllowed)
    }
    func dragScrub(to point: CGPoint) {
        guard let scrub else { return }
        raised.follow(highlightCenter(at: scrub.position(at: point.x)), highlight: highlight)
    }

    func endScrub(at point: CGPoint) {
        guard let scrub else { return }
        if let index = scrub.destination(at: point, in: bounds), let mode = WorkspaceMode(rawValue: index) {
            onSelect?(mode)
        }
        finishScrub()
    }
    @discardableResult func cancelScrub() -> Bool {
        guard scrub != nil else { return false }
        finishScrub()
        return true
    }
    private func finishScrub() {
        scrub = nil
        updateButtonHover()
        raised.settle(into: highlight, liftAllowed: liftAllowed) { updateHighlightGeometry() }
    }
    private func highlightCenter(at position: CGFloat) -> CGPoint {
        let slot = (bounds.width - 8) / CGFloat(WorkspaceMode.allCases.count)
        return CGPoint(x: 4 + slot / 2 + slot * position, y: bounds.midY)
    }
    private func updateHighlightGeometry() {
        let slot = (bounds.width - 8) / CGFloat(WorkspaceMode.allCases.count)
        let system = NSWorkspace.shared
        let lens = PageLens(position: pagePosition, simple: minimalEffects || system.accessibilityDisplayShouldReduceMotion)
        let height = bounds.height - 8 - lens.stretch * 0.16
        highlight.bounds = NSRect(x: 0, y: 0, width: slot + lens.stretch, height: height)
        highlight.cornerRadius = height / 2
        highlight.position = highlightCenter(at: pagePosition)
        reflection.frame = highlight.bounds
        reflection.opacity = system.accessibilityDisplayShouldIncreaseContrast || system.accessibilityDisplayShouldReduceTransparency
            ? 0 : Float(lens.intensity)
        reflection.startPoint = CGPoint(x: lens.center - 0.44, y: 0.18)
        reflection.endPoint = CGPoint(x: lens.center + 0.44, y: 0.82)
    }
    /// The pager supplies the actual position on every frame, including spring settling.
    func move(to position: CGFloat) {
        let position = min(CGFloat(WorkspaceMode.allCases.count - 1), max(0, position))
        guard pagePosition != position else { return }
        pagePosition = position
        guard scrub == nil else { return }
        raised.stopSampling()
        raised.body.removeAllAnimations()
        highlight.removeAnimation(forKey: "position")
        CATransaction.begin(); CATransaction.setDisableActions(true)
        updateHighlightGeometry()
        CATransaction.commit()
    }
    func updateSelection(_ mode: WorkspaceMode) {
        selectedMode = mode
        for (index, button) in buttons.enumerated() {
            button.setAccessibilityValue(index == mode.rawValue ? 1 : 0)
        }
    }
    @objc private func selectPage(_ sender: NSButton) {
        guard let mode = WorkspaceMode(rawValue: sender.tag) else { return }
        onSelect?(mode)
    }
}

/// A native text editor in a fixed capsule. Search decoration never shares
/// the editor's layout engine, so focus and IME composition cannot move it.
final class NativeSearchInput: NSTextField {
    var onFocus: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }
}

final class CapsuleSearchField: NSControl, NSTextFieldDelegate {
    let input = NativeSearchInput(string: "")
    private let icon = NSImageView()
    private let clearButton = NSButton()
    private let focusIndicator = CAShapeLayer()
    private var editing = false
    var accent: NSColor? { didSet { updateSurface() } }
    override var stringValue: String {
        get { input.stringValue }
        set {
            guard input.stringValue != newValue else { return }
            input.stringValue = newValue
            clearButton.isHidden = newValue.isEmpty
        }
    }
    var placeholderString: String? {
        get { input.placeholderString }
        set { input.placeholderString = newValue; input.setAccessibilityLabel(newValue) }
    }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        input.font = .systemFont(ofSize: 13)
        input.isBezeled = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.cell?.wraps = false
        input.cell?.usesSingleLineMode = true
        input.cell?.isScrollable = true
        input.delegate = self
        input.onFocus = { [weak self] in self?.editing = true; self?.updateSurface() }
        input.target = self; input.action = #selector(commitSearch)
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        icon.contentTintColor = .secondaryLabelColor
        icon.setAccessibilityElement(false)
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "清除窗口搜索")
        clearButton.isBordered = false
        clearButton.imagePosition = .imageOnly
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.target = self; clearButton.action = #selector(clearSearch)
        clearButton.isHidden = true
        clearButton.setAccessibilityLabel("清除窗口搜索")
        clearButton.toolTip = "清除窗口搜索"
        for child in [icon, input, clearButton] { addSubview(child) }
        focusIndicator.fillColor = NSColor.clear.cgColor
        layer?.addSublayer(focusIndicator)
        updateSurface()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func accessibilityChildren() -> [Any]? { clearButton.isHidden ? [input] : [input, clearButton] }
    var searchButtonBounds: NSRect { NSRect(x: 10, y: bounds.midY - 7, width: 14, height: 14) }
    var cancelButtonBounds: NSRect { NSRect(x: bounds.width - 26, y: bounds.midY - 9, width: 18, height: 18) }
    var searchTextBounds: NSRect { NSRect(x: 32, y: bounds.midY - 9, width: max(0, bounds.width - 62), height: 18) }
    override func layout() {
        super.layout()
        icon.frame = searchButtonBounds
        input.frame = searchTextBounds
        clearButton.frame = cancelButtonBounds
        updateSurface()
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateSurface() }
    override func mouseDown(with event: NSEvent) { focus() }
    func focus() { window?.makeFirstResponder(input) }
    func controlTextDidBeginEditing(_ notification: Notification) { editing = true; updateSurface() }
    func controlTextDidEndEditing(_ notification: Notification) { editing = false; updateSurface() }
    func controlTextDidChange(_ notification: Notification) {
        clearButton.isHidden = input.stringValue.isEmpty
        _ = sendAction(action, to: target)
    }
    @objc private func commitSearch() { _ = sendAction(action, to: target) }
    @objc private func clearSearch() { stringValue = ""; _ = sendAction(action, to: target); focus() }
    private func updateSurface() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.cornerRadius = bounds.height / 2
            let strong = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            layer?.backgroundColor = WorkspaceColors.surface.cgColor
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(strong ? 0.45 : 0.10).cgColor
            layer?.borderWidth = strong ? 1 : 0.5
            focusIndicator.frame = bounds
            focusIndicator.path = CGPath(roundedRect: bounds.insetBy(dx: -2, dy: -2),
                cornerWidth: bounds.height / 2 + 2, cornerHeight: bounds.height / 2 + 2, transform: nil)
            focusIndicator.strokeColor = (accent ?? .controlAccentColor).withAlphaComponent(0.55).cgColor
            focusIndicator.lineWidth = strong ? 3 : 2.5
            focusIndicator.opacity = editing ? 1 : 0
        }
        CATransaction.commit()
    }
}

/// The toolbar item list and this view's size remain identical on all pages.
@MainActor
final class WorkspaceToolbarActions: NSView {
    static let size = NSSize(width: 284, height: 36)
    let pageSearch: NSButton
    let searchField = CapsuleSearchField(frame: NSRect(x: 0, y: 2, width: 198, height: 32))
    private let refresh: NSButton
    private let add: NSButton
    private let category: NSButton
    private var transitioning = false
    private let settingsButton: NSButton
    var liquidFeedbackEnabled = false {
        didSet {
            for button in [refresh, add, category, settingsButton, pageSearch] {
                (button as? LiquidControlButton)?.liquidFeedbackEnabled = liquidFeedbackEnabled
            }
        }
    }
    var accent: NSColor? { didSet { searchField.accent = accent; for button in [refresh, add, category, settingsButton, pageSearch] { button.contentTintColor = accent } } }

    init(target: AnyObject, search: Selector, refresh: Selector, add: Selector, category: Selector, settings: Selector? = nil) {
        func button(_ symbol: String, _ label: String, _ action: Selector, x: CGFloat) -> NSButton {
            let button = LiquidControlButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: target, action: action)
            button.frame = NSRect(x: x, y: 2, width: 32, height: 32)
            // Native .glass/.circular bezel silhouettes differ on macOS 26.
            // Draw the stable circular surface in our layer; AppKit owns input.
            button.isBordered = false
            button.drawsSurface = true
            button.imagePosition = .imageOnly
            button.toolTip = label
            button.setAccessibilityLabel(label)
            return button
        }
        self.refresh = button("arrow.clockwise", "刷新窗口（⌘R）", refresh, x: 248)
        pageSearch = button("magnifyingglass", "搜索（⌘F）", search, x: 128)
        self.add = button("plus", "添加应用（⌘O）", add, x: 168)
        self.category = button("folder.badge.plus", "新建分类（⇧⌘N）", category, x: 248)
        self.settingsButton = button("gearshape", "设置（⌘,）", settings ?? category, x: 208)
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        searchField.placeholderString = "搜索窗口或文件夹"
        searchField.setAccessibilityLabel("搜索窗口或文件夹")
        searchField.target = target; searchField.action = search
        for child in [searchField, self.refresh, self.add, self.category, settingsButton, pageSearch] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var intrinsicContentSize: NSSize { Self.size }
    override func hitTest(_ point: NSPoint) -> NSView? {
        transitioning && bounds.contains(point) ? self : super.hitTest(point)
    }
    func show(_ mode: WorkspaceMode) {
        transition(to: CGFloat(mode.rawValue))
    }
    func transition(to position: CGFloat) {
        let p = min(3, max(0, position))
        transitioning = p != p.rounded()
        settingsButton.isHidden = false
        // Fade out before fading in: the search field and app icons share a slot.
        let windowAlpha = max(0, 1 - p * 3)
        let appAlpha = max(0, 1 - abs(1 - p) * 3)
        let fileAlpha = max(0, 1 - abs(2 - p) * 3)
        pageSearch.isHidden = p <= 0.66
        pageSearch.alphaValue = min(1, max(0, p * 3 - 2))
        let hint = p < 1.5 ? "搜索应用（⌘F）" : p < 2.5 ? "全局文件查找（⌘F）" : "搜索日程（⌘F）"
        pageSearch.toolTip = hint
        pageSearch.setAccessibilityLabel(hint)
        refresh.isHidden = max(windowAlpha, fileAlpha) == 0
        refresh.alphaValue = max(windowAlpha, fileAlpha)
        let refreshTitle = p > 1.5 ? "刷新当前文件夹（⌘R）" : "刷新窗口（⌘R）"
        refresh.toolTip = refreshTitle; refresh.setAccessibilityLabel(refreshTitle)
        for child in [searchField] {
            child.isHidden = windowAlpha == 0
            child.alphaValue = windowAlpha
        }
        for child in [add, category] {
            child.isHidden = appAlpha == 0
            child.alphaValue = appAlpha
        }
    }
}
