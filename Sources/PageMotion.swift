import Foundation

/// Sample the lens from the pager itself. The same gesture in reverse exactly
/// retraces the deformation, including when a swipe is interrupted mid-flight.
struct PageLens {
    let stretch: CGFloat
    let intensity: CGFloat
    let center: CGFloat

    init(position: CGFloat, simple: Bool) {
        let fraction = position - floor(position)
        let wave = simple ? 0 : sin(.pi * fraction)
        // Narrow briefly near the slot, then return to the resting width.
        let squeeze = sin(.pi * wave)
        stretch = 12 * wave * wave - 5 * squeeze * squeeze
        intensity = wave * wave
        center = 0.14 + 0.72 * fraction
    }
}

/// Critically damped motion: carries release velocity without a decorative bounce.
/// The analytic step is independent of refresh rate, including after a delayed frame.
struct PageMotion {
    var position: Double
    var velocity: Double
    let destination: Double
    let response: Double

    init(position: Double, velocity: Double = 0, destination: Double, response: Double = 20) {
        self.position = position
        self.velocity = max(-6, min(6, velocity))
        self.destination = destination
        self.response = response
    }
    var isSettled: Bool { abs(position - destination) < 0.0005 && abs(velocity) < 0.008 }
    mutating func advance(by elapsed: TimeInterval) {
        guard elapsed > 0 else { return }
        let offset = position - destination
        let coefficient = velocity + response * offset
        let decay = exp(-response * elapsed)
        position = destination + (offset + coefficient * elapsed) * decay
        velocity = (velocity - response * coefficient * elapsed) * decay
    }
}

/// Pressing a tab previews a lens, not a page. Preserve the grab offset at
/// first and gradually center the lens under the pointer as it travels.
struct PageScrub {
    let start: CGFloat
    let initialX: CGFloat
    let slot: CGFloat
    let last: CGFloat

    init(index: Int, x: CGFloat, width: CGFloat, count: Int) {
        start = CGFloat(index)
        initialX = x
        slot = (width - 8) / CGFloat(count)
        last = CGFloat(count - 1)
    }
    func position(at x: CGFloat) -> CGFloat {
        let delta = (x - initialX) / slot
        let pointer = (x - 4) / slot - 0.5
        let blend = min(1, abs(delta) * 1.7)
        let p = (start + delta) * (1 - blend) + pointer * blend
        if p < 0 { return max(-0.08, p * 0.18) }
        if p > last { return last + min(0.08, (p - last) * 0.18) }
        return p
    }
    func destination(at point: CGPoint, in bounds: CGRect) -> Int? {
        guard point.x.isFinite, point.y >= bounds.minY - 12, point.y <= bounds.maxY + 12 else { return nil }
        if abs(point.x - initialX) < 3 { return Int(start) }
        return Int(max(0, min(last, floor((point.x - 4) / slot))))
    }
}
