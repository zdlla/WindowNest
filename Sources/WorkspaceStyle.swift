import SwiftUI
import AppKit

/// Shared visual roles; each workspace retains its own structure and interaction.
enum WorkspaceStyle {
    static let gutter: CGFloat = 32
    static let gap: CGFloat = 24
    static let sectionGap: CGFloat = 28
    static let canvas = Color(nsColor: WorkspaceColors.canvas)
    static let surface = Color(nsColor: WorkspaceColors.surface)
    static let chrome = Color(nsColor: WorkspaceColors.chrome)
    static let secondary = Color(nsColor: .labelColor).opacity(0.72)
    static let action = Color(nsColor: .linkColor)
    static let title = Font.system(size: 28, weight: .semibold)
    static let section = Font.system(size: 18, weight: .semibold)
}

struct WorkspaceHeading: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(WorkspaceStyle.title)
            Text(subtitle).font(.system(size: 13)).foregroundStyle(WorkspaceStyle.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WorkspaceSearchSurface: ViewModifier {
    @Environment(\.workspaceAccent) private var accent
    @EnvironmentObject private var preferences: AppearanceStore
    let focused: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder func body(content: Content) -> some View {
        Group {
            if preferences.settings.effectiveEffects == .clearGlass {
                content.clearGlassSurface(in: Capsule())
            } else {
                content.background(WorkspaceStyle.surface, in: Capsule())
            }
        }
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.45 : 0.10), lineWidth: contrast == .increased ? 1 : 0.5).allowsHitTesting(false))
        .overlay(Capsule().strokeBorder(accent.opacity(0.55), lineWidth: contrast == .increased ? 3 : 2.5)
            .padding(-3).opacity(focused ? 1 : 0).allowsHitTesting(false))
        .animation(.easeOut(duration: 0.14), value: focused)
    }
}

extension View {
    func workspaceSearchSurface(focused: Bool) -> some View { modifier(WorkspaceSearchSurface(focused: focused)) }
}

/// Animate the selection surface alone, never the layout of its content.
private struct WorkspaceSelection<S: InsettableShape>: ViewModifier {
    @Environment(\.workspaceAccent) private var accent
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduced
    @EnvironmentObject private var preferences: AppearanceStore
    let shape: S
    let selected: Bool
    let namespace: Namespace.ID?
    func body(content: Content) -> some View {
        let simple = reduced || preferences.settings.effectiveEffects == .minimal
        let strong = contrast == .increased
        let fill = shape.fill(accent.opacity(strong ? 0.25 : 0.15))
        content.background {
            if selected {
                if let namespace, !simple {
                    fill.matchedGeometryEffect(id: "activeTab", in: namespace)
                } else { fill }
            }
        }
        .overlay {
            if selected && namespace == nil {
                shape.strokeBorder(accent.opacity(strong ? 0.72 : 0.25), lineWidth: strong ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(shape)
        .nativeHoverFeedback(in: shape, selected: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension View {
    func workspaceTab(_ selected: Bool, in namespace: Namespace.ID) -> some View {
        modifier(WorkspaceSelection(shape: Capsule(), selected: selected, namespace: namespace))
    }
    func workspaceSidebarRow(_ selected: Bool) -> some View {
        modifier(WorkspaceSelection(shape: RoundedRectangle(cornerRadius: 9, style: .continuous), selected: selected, namespace: nil))
    }
    func workspaceTabMotion<Value: Equatable>(_ value: Value) -> some View {
        modifier(WorkspaceTabMotion(value: value))
    }
    func workspaceCompactAction(_ title: String) -> some View {
        buttonStyle(NativePressStyle(scaleLabel: true)).nativeHoverFeedback(in: Circle())
            .help(title).accessibilityLabel(title)
    }
}

private struct WorkspaceTabMotion<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @EnvironmentObject private var preferences: AppearanceStore
    let value: Value
    func body(content: Content) -> some View {
        content.animation(WorkspaceMotion.selection(reduced || preferences.settings.effectiveEffects == .minimal), value: value)
    }
}

/// The incoming content stays in its own layout slot. No second copy of a file
/// list, responder chain or directory monitor is kept around during navigation.
private struct WorkspaceArrival<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduced
    @EnvironmentObject private var preferences: AppearanceStore
    func body(content: Content) -> some View {
        let simple = reduced || preferences.settings.effectiveEffects == .minimal
        content.keyframeAnimator(initialValue: Double(1), trigger: value) { view, alpha in
            view.opacity(alpha)
        } keyframes: { _ in
            MoveKeyframe(simple ? 0.85 : 0.62)
            CubicKeyframe(1, duration: simple ? 0.10 : 0.20)
        }
    }
}
extension View {
    func workspaceArrival<Value: Equatable>(on value: Value) -> some View {
        modifier(WorkspaceArrival(value: value))
    }
}
