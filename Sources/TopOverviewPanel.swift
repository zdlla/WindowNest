import AppKit

/// A mouse-operated overview, never a keyboard destination. SwiftUI controls
/// may request key status even in a .nonactivatingPanel; that style alone
/// only prevents application activation, not key-focus stealing.
@MainActor
final class TopOverviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

import SwiftUI

enum OverviewResizeEvent {
    case begin(CGPoint), drag(CGPoint), finish(CGPoint), reset
}

/// NSView gets the rest of a mouse sequence even after leaving its bounds.
/// No nested event loop, key-window changes or input synthesis.
struct OverviewResizeGrip: NSViewRepresentable {
    let action: (OverviewResizeEvent) -> Void
    final class Grip: NSView {
        var action: ((OverviewResizeEvent) -> Void)?
        private var tracking: NSTrackingArea?
        private var highlighted = false { didSet { needsDisplay = true } }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area); tracking = area
        }
        override func mouseEntered(with event: NSEvent) { highlighted = true }
        override func mouseExited(with event: NSEvent) { highlighted = false }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { action?(.reset) }
            else { action?(.begin(NSEvent.mouseLocation)) }
        }
        override func mouseDragged(with event: NSEvent) { action?(.drag(NSEvent.mouseLocation)) }
        override func mouseUp(with event: NSEvent) { action?(.finish(NSEvent.mouseLocation)) }
        override func draw(_ dirtyRect: NSRect) {
            (highlighted ? NSColor.controlAccentColor : .secondaryLabelColor).setStroke()
            let lines = NSBezierPath()
            lines.lineWidth = highlighted ? 2 : 1.5
            lines.lineCapStyle = .round
            for offset in [CGFloat(0), 5] {
                lines.move(to: CGPoint(x: 5 + offset, y: 9))
                lines.line(to: CGPoint(x: 16, y: 20 - offset))
            }
            lines.stroke()
        }
    }
    func makeNSView(context: Context) -> Grip {
        let grip = Grip()
        grip.action = action
        grip.toolTip = "拖动调整速览宽高，双击恢复默认大小"
        grip.setAccessibilityElement(true)
        grip.setAccessibilityRole(.growArea)
        grip.setAccessibilityLabel("调整速览大小")
        return grip
    }
    func updateNSView(_ view: Grip, context: Context) { view.action = action }
}
