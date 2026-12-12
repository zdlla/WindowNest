import SwiftUI

/// Animate the rendered control without changing its layout slot or neighbors.
private struct LiquidControlFeedback<S: InsettableShape>: ViewModifier {
    let shape: S
    @EnvironmentObject private var preferences: AppearanceStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @LocalState private var hovered = false
    private var active: Bool { hovered && enabled }
    private var glass: Bool { active && preferences.settings.effectiveEffects.usesGlass }
    func body(content: Content) -> some View {
        content
            .overlay(shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.05), .white.opacity(0.20)],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                .opacity(glass ? 1 : 0).allowsHitTesting(false))
            .overlay(shape.fill(.primary.opacity(active && !glass ? 0.055 : 0)).allowsHitTesting(false))
            .brightness(glass ? 0.025 : 0)
            .shadow(color: .black.opacity(glass ? 0.10 : 0), radius: glass ? 7 : 0, y: glass ? 3 : 0)
            .scaleEffect(glass && !reduceMotion ? 1.025 : 1)
            .animation(WorkspaceMotion.hover(reduceMotion || preferences.settings.effectiveEffects == .minimal), value: active)
            .onHover { hovered = $0 }
    }
}
extension View {
    func liquidControlFeedback<S: InsettableShape>(in shape: S) -> some View {
        modifier(LiquidControlFeedback(shape: shape))
    }
}
