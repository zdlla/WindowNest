import SwiftUI

/// One row fades out, switches its data, then fades in. No duplicate screenshot
/// trees, interpolated card positions, or stale selection tasks on quick clicks.
@MainActor
final class WindowFilterTransition: ObservableObject {
    @Published private(set) var displayedApp: String?
    @Published private(set) var contentVisible = true
    @Published private(set) var offset: CGFloat = 0
    private var task: Task<Void, Never>?
    private var generation: UInt64 = 0

    func select(_ app: String?, animated: Bool, simple: Bool, order: [String] = []) {
        generation &+= 1
        let token = generation
        task?.cancel(); task = nil
        if !animated || displayedApp == app {
            displayedApp = app; contentVisible = true; offset = 0
            return
        }
        let direction = InteractionMotion.filterDirection(from: displayedApp, to: app, order: order)
        offset = simple ? 0 : -direction * 6
        contentVisible = false
        task = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(WorkspaceMotion.exitMilliseconds(simple))) } catch { return }
            guard !Task.isCancelled, let self, self.generation == token else { return }
            // Replace one tree while invisible; never interpolate unrelated
            // window positions or retain a second set of screenshot views.
            var transaction = Transaction(); transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.displayedApp = app
                self.offset = simple ? 0 : direction * 8
            }
            await Task.yield()
            guard !Task.isCancelled, self.generation == token else { return }
            withAnimation(WorkspaceMotion.filter(visible: true, simple: simple)) {
                self.contentVisible = true
                self.offset = 0
            }
            self.task = nil
        }
    }
}

/// The exit duration and the data handoff share one clock in both layouts.
enum WorkspaceMotion {
    static func exitMilliseconds(_ simple: Bool) -> Int { simple ? 60 : 85 }
    static func filter(visible: Bool, simple: Bool) -> Animation {
        if !visible { return .easeOut(duration: Double(exitMilliseconds(simple)) / 1000) }
        return simple ? .easeOut(duration: 0.10) : .spring(response: 0.29, dampingFraction: 0.82)
    }
    static func selection(_ simple: Bool) -> Animation {
        simple ? .easeOut(duration: 0.10) : .spring(response: 0.32, dampingFraction: 0.73)
    }
    static func hover(_ simple: Bool) -> Animation { .easeOut(duration: simple ? 0.09 : 0.15) }
    static func press(_ simple: Bool, down: Bool) -> Animation {
        if simple { return .easeOut(duration: 0.08) }
        return down ? .easeOut(duration: 0.085) : .spring(response: 0.26, dampingFraction: 0.62)
    }
}

extension View {
    @MainActor func windowFilterFeedback(_ state: WindowFilterTransition, selection: String?, simple: Bool) -> some View {
        opacity(state.contentVisible ? 1 : 0)
            .offset(x: simple ? 0 : state.offset)
            .animation(WorkspaceMotion.filter(visible: state.contentVisible, simple: simple), value: state.contentVisible)
            .allowsHitTesting(state.contentVisible && state.displayedApp == selection)
    }
}
