import SwiftUI
import AppKit

extension ThemeAccent {
    var nsColor: NSColor {
        guard self != .system else { return .controlAccentColor }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex: UInt32
            switch self {
            case .system: return .controlAccentColor
            case .blue: hex = dark ? 0x419CFF : 0x0068DA
            case .purple: hex = dark ? 0xBB93FF : 0x7040BE
            case .pink: hex = dark ? 0xFF80B5 : 0xB42E68
            case .orange: hex = dark ? 0xFFB264 : 0xA34D00
            case .green: hex = dark ? 0x73D9A1 : 0x187548
            }
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
    }
    var color: Color { Color(nsColor: nsColor) }
}
private struct WorkspaceCompatibilityKey:EnvironmentKey {static let defaultValue=true}
extension EnvironmentValues {
    var workspaceCompatibility:Bool {
        get {self[WorkspaceCompatibilityKey.self]}
        set {self[WorkspaceCompatibilityKey.self]=newValue}
    }
}
@MainActor
final class AppearanceStore: ObservableObject {
    @Published private(set) var settings: AppearanceSettings
    @Published var error: String?
    private let repository: AppearanceRepository
    private var writable = true
    private var pendingSave: Task<Void, Never>?
    init(repository: AppearanceRepository = .standard) {
        self.repository = repository
        do { settings = try repository.load() }
        catch { settings = AppearanceSettings(); writable = false; self.error = "未能读取外观设置，原文件已保留。\(error.localizedDescription)" }
    }
    func update(_ mutation: (inout AppearanceSettings) -> Void) {
        guard writable else { return }
        var next = settings; mutation(&next)
        guard next != settings else { return }
        pendingSave?.cancel(); pendingSave = nil
        do { try repository.save(next); settings = next }
        catch { self.error = "未能保存设置：\(error.localizedDescription)" }
    }

    func updateLive(_ mutation: (inout AppearanceSettings) -> Void) {
        guard writable else { return }
        var next = settings; mutation(&next)
        guard next != settings else { return }
        settings = next
        pendingSave?.cancel()
        pendingSave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        guard writable, pendingSave != nil else { return }
        pendingSave?.cancel(); pendingSave = nil
        do { try repository.save(settings) }
        catch { self.error = "未能保存设置：\(error.localizedDescription)" }
    }
}
struct ThemedWorkspace<Content: View>: View {
    @ObservedObject var preferences: AppearanceStore
    let content: Content
    var body: some View {
        content.environmentObject(preferences).environment(\.workspaceAccent, preferences.settings.accent.color)
            .environment(\.workspaceCompatibility, preferences.settings.compatibilityMode)
            .environment(\.minimalTabs, preferences.settings.motionEffects == .minimal)
            .environment(\.agendaAppearance, AgendaAppearance(glass: preferences.settings.effectiveEffects.usesGlass,
                minimal: preferences.settings.motionEffects == .minimal))
            .tint(preferences.settings.accent.color).accentColor(preferences.settings.accent.color)
    }
}
private struct MotionPreview: View {
    @State private var selected = "窗口"
    var body: some View {
        LiquidSegments(title: "切换动效预览", values: ["窗口", "应用", "文件", "日程"],
                       selection: $selected, text: { $0 }).frame(width: 252)
    }
}

struct WorkspaceSettingsView: View {
    @AppStorage(PaperRip.preference) private var paperSound = true
    @AppStorage(PaperRip.volumeKey) private var paperVolume = PaperRip.defaultVolume
    @ObservedObject var preferences: AppearanceStore
    @ObservedObject var windows: WindowStore
    var shortcuts: GlobalShortcutController? = nil
    var quickFolders: QuickFolderStore? = nil
    var desktopBoxes: DesktopFileBoxController? = nil
    var loginItem:LoginItemController? = nil
    var updates:UpdateController? = nil
    var onPreviewTopOverview: (() -> Void)? = nil
    var onShowTriggerRegion: (() -> Void)? = nil
    private func binding<Value>(_ key: WritableKeyPath<AppearanceSettings, Value>) -> Binding<Value> {
        Binding(get: { preferences.settings[keyPath: key] }, set: { value in preferences.update { $0[keyPath: key] = value } })
    }
    private func liveBinding(_ key: WritableKeyPath<AppearanceSettings, Double>) -> Binding<Double> {
        Binding(get: { preferences.settings[keyPath: key] }, set: { value in preferences.updateLive { $0[keyPath: key] = value } })
    }
    var body: some View {
        Form {
            if let loginItem { LoginItemSettings(controller:loginItem) }
            if let updates { UpdateSettings(controller:updates) }
            if let shortcuts { GlobalShortcutSettings(preferences: preferences, controller: shortcuts) }
            Section {
                LabeledContent("外观") {
                    LiquidSegments(title: "外观", values: ThemeAppearance.allCases,
                                   selection: binding(\.appearance), text: { $0.title }).frame(width: 280)
                }
                Picker("主题颜色", selection: binding(\.accent)) {
                    ForEach(ThemeAccent.allCases) { accent in
                        Label { Text(accent.title) } icon: { Circle().fill(accent.color).frame(width: 12, height: 12) }.tag(accent)
                    }
                }
            } header: { Text("外观") }
            Section {
                Toggle("兼容优先模式", isOn:binding(\.compatibilityMode))
                Text("使用不透明外观和应用图标，暂停窗匣的实时玻璃、背景模糊与窗口截图。窗口切换和文件操作仍可使用。")
                    .font(.system(size:12)).foregroundStyle(WorkspaceStyle.secondary)
            } header:{Text("显示兼容性")} footer:{
                Text("排查系统显示异常期间建议保持开启。原有主题、特效和缩略图偏好保留，关闭此选项后恢复。")
            }
            Section {
                LabeledContent("整体特效") {
                    LiquidSegments(title: "整体特效", values: WorkspaceEffects.allCases,
                                   selection: binding(\.effects), text: { $0.title }).frame(width: 280)
                }.disabled(preferences.settings.compatibilityMode)
                Text(preferences.settings.compatibilityMode ? "兼容模式下暂停实时玻璃和背景模糊，关闭后恢复所选材质。" : preferences.settings.effects.detail).font(.system(size: 12)).foregroundStyle(WorkspaceStyle.secondary)
                LabeledContent("切换动效预览") { MotionPreview() }
                Toggle("完成日程时播放撕纸声", isOn: $paperSound)
                if paperSound {
                    LabeledContent("撕纸音量") {
                        HStack(spacing: 10) {
                            Slider(value: $paperVolume, in: 0.05...1, step: 0.05)
                                .frame(width: 150).accessibilityLabel("撕纸音量")
                            Text(paperVolume, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                            Button { PaperRip.play(volume: paperVolume) } label: {
                                Label("试听", systemImage: "speaker.wave.1")
                            }.help("试听日程完成音效")
                        }
                    }
                }
            } header: { Text("动态与材质") } footer: {
                Text("始终尊重系统的“减少动态效果”和“减少透明度”设置。")
            }
            Section {
                Toggle("显示窗口缩略图", isOn: binding(\.previewsEnabled)).disabled(preferences.settings.compatibilityMode)
                Text(windows.previewStatus).font(.system(size: 12)).foregroundStyle(WorkspaceStyle.secondary)
                if !preferences.settings.compatibilityMode && !windows.previewPermissionGranted {
                    Button("授权屏幕录制…") { windows.requestPreviewPermission() }.libraryButton()
                }
            } header: { Text("窗口") } footer: { Text("兼容模式下使用应用图标。关闭兼容模式后，缩略图仅在窗口页或顶部速览可见时生成，保存在内存中。") }
            Section {
                Toggle("启用顶部窗口速览", isOn: binding(\.topOverviewEnabled))
                if preferences.settings.topOverviewEnabled {
                    adjustment("窗格宽度", value: liveBinding(\.topOverviewPanelWidthPercent), range: 10...100, step: 1,
                        display: "\(Int(preferences.settings.topOverviewPanelWidthPercent.rounded()))%")
                    adjustment("窗格高度", value: liveBinding(\.topOverviewHeightPercent), range: 5...90, step: 1,
                        display: "\(Int(preferences.settings.topOverviewHeightPercent.rounded()))%")
                    Text("拖动速览右下角调整宽高，双击恢复默认大小。窗格保持居中，最小宽度随屏幕调整。高度低于 10% 或空间不足时仅显示图标和名称。")
                        .font(.system(size: 11)).foregroundStyle(WorkspaceStyle.secondary)
                    Text("仅在所选区域内触发；鼠标可以直接顶到该区域的屏幕上沿。").font(.system(size: 11)).foregroundStyle(WorkspaceStyle.secondary)
                    LabeledContent("触发位置") {
                        LiquidSegments(title: "触发位置", values: TopOverviewPosition.allCases,
                                       selection: binding(\.topOverviewPosition), text: { $0.title }).frame(width: 280)
                    }
                    adjustment("触发区宽度", value: liveBinding(\.topOverviewWidthPercent), range: 10...100, step: 5,
                        display: "\(Int(preferences.settings.topOverviewWidthPercent))%")
                    adjustment("触发区高度", value: liveBinding(\.topOverviewDepth), range: 4...64, step: 2,
                        display: "\(Int(preferences.settings.topOverviewDepth)) 点")
                    adjustment("停留时间", value: liveBinding(\.topOverviewDelay), range: 0...1.5, step: 0.05,
                        display: preferences.settings.topOverviewDelay == 0 ? "立即" : String(format: "%.2f 秒", preferences.settings.topOverviewDelay))
                    Text("区域高度从屏幕顶边向下计算，高亮范围就是实际触发范围。需要整个顶边触发时，将区域宽度设为 100%。设置会自动保存。")
                        .font(.system(size: 11)).foregroundStyle(WorkspaceStyle.secondary)
                }
                HStack {
                    Text("范围清楚，随时呼出").font(.system(size: 12)).foregroundStyle(WorkspaceStyle.secondary)
                    Spacer()
                    Button("显示区域") { onShowTriggerRegion?() }
                        .disabled(!preferences.settings.topOverviewEnabled).libraryButton()
                    Button("立即预览") { onPreviewTopOverview?() }
                        .disabled(!preferences.settings.topOverviewEnabled).libraryButton()
                }
            } header: { Text("顶部速览") } footer: {
                Text("调整触发位置、宽度或高度时，屏幕会高亮实际触发区域，4 秒后自动消失；也可点击“显示区域”再次查看。默认中央 20%、停留 0.2 秒。窗口多时横向浏览，移出自动收起，拖动时不触发。")
            }
            if let quickFolders { QuickFolderSettings(store: quickFolders) }
            if let desktopBoxes { DesktopBoxSettings(controller:desktopBoxes) }
            if let error = preferences.error { Text(error).foregroundStyle(.red).font(.system(size: 12)) }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
            .background(WorkspaceStyle.canvas).padding(8)
            .frame(width: 520, height: min(760, max(500, (NSScreen.main?.visibleFrame.height ?? 840) - 80)))
            .onDisappear { preferences.flush() }
    }

    private func adjustment(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, display: String) -> some View {
        HStack(spacing: 12) {
            Text(title).frame(width: 76, alignment: .leading)
            Slider(value: value, in: range, step: step).accessibilityLabel(title)
            Text(display).monospacedDigit().foregroundStyle(WorkspaceStyle.secondary).frame(width: 64, alignment: .trailing)
        }
    }
}
