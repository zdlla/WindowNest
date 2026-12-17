import SwiftUI
import AppKit

private struct HorizontalLibraryScrollRegion: NSViewRepresentable {
    let enabled: Bool
    func makeNSView(context: Context) -> PageGestureExclusion { PageGestureExclusion() }
    func updateNSView(_ view: PageGestureExclusion, context: Context) { view.enabled = enabled }
}

/// An independent launcher page: no NavigationSplitView and no window-browser sidebar.
struct AppLibraryPage: View {
    @Environment(\.workspaceAccent) private var accent
    @ObservedObject var store: WindowStore
    @ObservedObject var library: AppLibraryStore
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var preferences: AppearanceStore
    @StateObject private var presentation = FolderPresentation()
    @FocusState private var searchFocused: Bool

    private var expanded: Bool { presentation.scope != nil }
    private var motion: FolderMotionPlan { FolderMotionPlan(reduced: reducedMotion || preferences.settings.compatibilityMode, effects: preferences.settings.motionEffects) }
    private var folders: [AppFolder] {
        library.library.categories.map { category in
            let scope = LibraryScope.category(category.id)
            return AppFolder(id: scope, name: category.name, symbol: category.symbol,
                applications: library.library.applications(in: scope))
        } + [AppFolder(id: .uncategorized, name: "未分类", symbol: "tray", applications: library.library.applications(in: .uncategorized))]
    }
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                background
                canvas(width: geometry.size.width)
                    .blur(radius: presentation.visible && !motion.simple && !preferences.settings.compatibilityMode && !reduceTransparency ? (preferences.settings.effectiveEffects == .clearGlass ? 3 : preferences.settings.effectiveEffects.usesGlass ? 10 : 5) : 0)
                    .animation(.easeInOut(duration: motion.simple ? 0.12 : 0.28), value: presentation.visible)
                    .allowsHitTesting(!expanded).accessibilityHidden(expanded)
            }.overlayPreferenceValue(FolderOrigins.self) { anchors in
                if let scope = presentation.scope {
                    GeometryReader { proxy in
                        let size = proxy.size
                        let width = min(720, size.width - 70)
                        let height = min(560, size.height - 50)
                        let origin = anchors[scope].map { proxy[$0] }
                            .flatMap { CGRect(origin: .zero, size: size).contains(CGPoint(x: $0.midX, y: $0.midY)) ? $0 : nil }
                        let moving = !presentation.visible && !motion.simple
                        ZStack {
                            Color.black.opacity(presentation.visible ? (colorScheme == .dark ? 0.20 : 0.09) : 0)
                                .animation(.easeInOut(duration: motion.simple ? 0.12 : 0.22), value: presentation.visible)
                                .contentShape(Rectangle()).onTapGesture { closeFolder() }
                            ExpandedFolderPanel(library: library, scope: scope, visible: presentation.visible,
                                motion: motion, close: closeFolder)
                                .frame(width: width, height: height)
                                .scaleEffect(x: moving ? origin.map { $0.width / width } ?? motion.panelScale : 1,
                                             y: moving ? origin.map { $0.height / height } ?? motion.panelScale : 1)
                                .offset(x: moving ? origin.map { $0.midX - size.width / 2 } ?? 0 : 0,
                                        y: moving ? origin.map { $0.midY - size.height / 2 } ?? 0 : 0)
                                .animation(presentation.visible ? .smooth(duration: 0.32) : .easeInOut(duration: 0.24), value: presentation.visible)
                                .opacity(presentation.visible ? 1 : 0)
                                .animation(motion.simple ? .easeOut(duration: 0.12) : presentation.visible
                                    ? .easeOut(duration: 0.09) : .easeIn(duration: 0.09).delay(0.15), value: presentation.visible)
                                .allowsHitTesting(presentation.visible)
                                .id(scope)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 900, minHeight: 600)
        .onChange(of: library.scope) { _, scope in
            if scope == .all { presentation.dismiss(after: motion.removalDelay) }
            else { presentation.show(scope) }
        }
        .onAppear { if library.scope != .all { presentation.show(library.scope) } }
        .onChange(of: library.query) { _, value in
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { library.loadCatalog() }
        }
        .onDisappear { presentation.reset() }
        .sheet(isPresented: $library.showAddApplications) { AddApplicationsSheet(library: library) }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("WindowNest.FocusSearch"))) { _ in
            guard store.mode == .applications else { return }
            if expanded { closeFolder() }
            searchFocused = true
        }
        .onExitCommand {
            if expanded { closeFolder() }
            else if !library.query.isEmpty { library.query = "" }
            else { NSApp.keyWindow?.close() }
        }
        .alert("窗匣", isPresented: Binding(get: { library.message != nil || store.message != nil }, set: { if !$0 { library.message = nil; store.message = nil } })) {
            Button("好") { library.message = nil; store.message = nil }
        } message: { Text(library.message ?? store.message ?? "") }
    }

    private var background: some View {
        ZStack {
            WorkspaceStyle.canvas
            if preferences.settings.effectiveEffects.usesGlass && colorScheme == .dark {
                LinearGradient(colors: [accent.opacity(0.065), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }.ignoresSafeArea()
    }

    private func canvas(width: CGFloat) -> some View {
        let layout = FolderGridLayout(width: width)
        let searchResults = library.searchResults
        let savedIDs = Set(library.library.applications.map(\.id))
        return ScrollView {
            VStack(alignment: .leading, spacing: WorkspaceStyle.sectionGap) {
                HStack(alignment: .center, spacing: 24) {
                    WorkspaceHeading(title: "应用资源库", subtitle: "已收纳 \(library.library.applications.count) 个应用 · \(library.library.categories.count) 个分类")
                    HStack(spacing: 9) {
                        Image(systemName: "magnifyingglass").foregroundStyle(WorkspaceStyle.secondary)
                        TextField("搜索本机应用或分类", text: $library.query).textFieldStyle(.plain)
                            .focused($searchFocused).accessibilityLabel("搜索应用资源库")
                        if !library.query.isEmpty {
                            Button { library.query = ""; searchFocused = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(WorkspaceStyle.secondary) }
                                .buttonStyle(.plain).accessibilityLabel("清除应用搜索")
                        } else { Text("⌘F").font(.system(size: 11)).foregroundStyle(WorkspaceStyle.secondary) }
                    }.font(.system(size: 13)).padding(.horizontal, 14).frame(width: 292, height: 36)
                        .workspaceSearchSurface(focused: searchFocused)
                }
                if library.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pinnedSection
                    VStack(alignment: .leading, spacing: 16) {
                        Text("应用分类").font(WorkspaceStyle.section)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: WorkspaceStyle.gap, alignment: .leading), count: layout.columns), alignment: .leading, spacing: 28) {
                            ForEach(folders) { folder in
                                AppFolderTile(library: library, folder: folder,
                                    side: layout.side, iconSize: layout.icon) { openFolder(folder.id) }
                            }
                        }
                    }
                } else if searchResults.isEmpty && library.catalogLoading {
                    ProgressView("正在查找本机应用…").frame(maxWidth: .infinity).padding(.vertical, 60)
                } else if searchResults.isEmpty {
                    VStack(spacing: 13) {
                        Image(systemName: "magnifyingglass").font(.system(size: 32, weight: .light)).foregroundStyle(WorkspaceStyle.secondary)
                        Text("没有找到匹配的应用").font(WorkspaceStyle.section)
                        Text("试试中英文名或拼音，也可以手动添加。").font(.system(size: 13)).foregroundStyle(WorkspaceStyle.secondary)
                        Button("选择应用…") { library.chooseFiles(category: nil) }.libraryButton()
                    }.frame(maxWidth: .infinity).padding(.vertical, 60)
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("搜索结果 · \(searchResults.count)").font(WorkspaceStyle.section)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 124, maximum: 155), spacing: 24)], spacing: 20) {
                            ForEach(searchResults, id: \.path) { app in
                                ApplicationTile(library: library, app: app, discovered: !savedIDs.contains(app.id))
                            }
                        }
                    }
                }
            }.padding(.horizontal, WorkspaceStyle.gutter).padding(.top, 28).padding(.bottom, 32)
        }
    }
    private var pinnedSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("常用应用").font(WorkspaceStyle.section)
                Spacer()
                Button { library.beginPinning() } label: { Label("固定应用", systemImage: "plus").font(.system(size: 13, weight: .medium)) }
                    .libraryButton().foregroundStyle(accent).accessibilityLabel("添加常用应用")
            }
            if library.library.pinnedApplications.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "pin").font(.system(size: 18)).frame(width: 24)
                    Text("右键应用选择“固定到常用应用”，或拖入应用图标。")
                        .font(.system(size: 13))
                    Spacer()
                }.foregroundStyle(WorkspaceStyle.secondary).padding(.horizontal, 16).frame(height: 56)
                    .background(WorkspaceStyle.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        ForEach(library.library.pinnedApplications) { app in
                            ApplicationTile(library: library, app: app, pinned: true).frame(width: 96)
                        }
                    }
                }.frame(height: 126)
                    .background {
                        GeometryReader { geometry in
                            HorizontalLibraryScrollRegion(enabled: CGFloat(library.library.pinnedApplications.count) * 120 - 24 > geometry.size.width)
                        }
                    }
            }
        }.onDrop(of: [.fileURL, .text], isTargeted: nil) { library.acceptDrop($0, category: nil, pin: true) }
    }
    private func openFolder(_ scope: LibraryScope) {
        searchFocused = false
        library.scope = scope
    }
    private func closeFolder() { library.scope = .all }
}
