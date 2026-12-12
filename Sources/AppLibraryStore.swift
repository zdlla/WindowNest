import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct InstalledApplication: Identifiable {
    var id: String { path }
    let name: String
    let path: String
    let bundleID: String?
    let recordID = UUID()
    let names: [String]
    let metadata: String

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
    static func compact(_ value: String) -> String {
        value.filter { $0.isLetter || $0.isNumber }
    }
    init(name: String, path: String, bundleID: String?, aliases: [String] = []) {
        self.name = name
        self.path = path
        self.bundleID = bundleID
        let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        var keys = Set<String>()
        let labels = Set([name, stem] + aliases)
        for label in labels where !label.isEmpty {
            let value = Self.normalized(label)
            keys.insert(value)
            keys.insert(Self.compact(value))
            let words = value.split { !$0.isLetter && !$0.isNumber }
            if words.count >= 2 { keys.insert(String(words.compactMap(\.first))) }
            if label.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }),
               let latin = label.applyingTransform(.mandarinToLatin, reverse: false) {
                let syllables = Self.normalized(latin)
                keys.insert(Self.compact(syllables))
                keys.insert(String(syllables.split(separator: " ").compactMap(\.first)))
            }
        }
        names = keys.filter { !$0.isEmpty }
        metadata = Self.normalized((bundleID ?? "") + " " + String(path.dropLast(4)))
    }

    static func read(_ url: URL) throws -> InstalledApplication {
        let url = url.standardizedFileURL.resolvingSymlinksInPath()
        guard url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              let executable = bundle.executableURL, FileManager.default.fileExists(atPath: executable.path) else { throw LibraryError.invalidApplication }
        let display = bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.localizedInfoDictionary?["CFBundleName"] as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        let keys = ["CFBundleName", "CFBundleDisplayName"]
        var aliases = keys.compactMap { bundle.infoDictionary?[$0] as? String }
        aliases += keys.compactMap { bundle.localizedInfoDictionary?[$0] as? String }
        let fileLabel = FileManager.default.displayName(atPath: url.path)
        aliases.append(fileLabel.hasSuffix(".app") ? String(fileLabel.dropLast(4)) : fileLabel)
        // System apps may keep translations in a single table rather than .lproj files.
        func dictionary(_ relative: String) -> [String: Any]? {
            guard let url = bundle.resourceURL?.appendingPathComponent(relative),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 2_097_152,
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        }
        let table = dictionary("InfoPlist.loctable")
        for language in ["zh-Hans", "zh_CN", "zh-Hant", "zh_TW", "en", "en_US", "Base"] {
            let localized = table?[language] as? [String: Any] ?? dictionary("\(language).lproj/InfoPlist.strings")
            aliases += keys.compactMap { localized?[$0] as? String }
        }
        return InstalledApplication(name: display, path: url.path, bundleID: bundle.bundleIdentifier, aliases: aliases)
    }

    static func discover(roots: [URL], additional: [URL]) -> [InstalledApplication] {
        var found = [String: InstalledApplication]()
        func include(_ url: URL) {
            guard url.pathExtension.lowercased() == "app", found[url.path] == nil,
                  let app = try? read(url) else { return }
            found[app.path] = app
        }
        for root in roots {
            guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walker where url.pathExtension.lowercased() == "app" {
                walker.skipDescendants()
                include(url)
            }
        }
        for url in additional { include(url) }
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func indexedApps() -> [URL] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["-0", "kMDItemContentType == 'com.apple.application-bundle'"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
            if process.isRunning { process.terminate() }
        }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return bytes.split(separator: 0).compactMap { part in
            let path = String(decoding: part, as: UTF8.self)
            guard path.hasSuffix(".app"), !path.contains(".app/"), !path.contains("/Contents/"),
                  !path.contains("/."), !path.contains("/Library/Developer/"),
                  !path.hasPrefix("/System/Volumes/"), !path.hasPrefix("/System/Library/"),
                  !path.contains("/Library/Caches/"), !path.contains("/Backups.backupdb/") else { return nil }
            return URL(fileURLWithPath: path)
        }
    }
}

struct ApplicationSearch {
    let terms: [String]
    init(_ query: String) {
        terms = InstalledApplication.normalized(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }
    func rank(_ app: InstalledApplication, saved: String = "") -> Int? {
        var score = 0
        for term in terms {
            if app.names.contains(term) { continue }
            if app.names.contains(where: { $0.hasPrefix(term) }) { score += 1 }
            else if app.names.contains(where: { $0.contains(term) }) { score += 2 }
            else if saved.contains(term) { score += 3 }
            else if app.metadata.contains(term) { score += 4 }
            else { return nil }
        }
        return score
    }

    func results(library: AppLibrary, catalog: [InstalledApplication]) -> [SavedApplication] {
        guard !terms.isEmpty else { return [] }
        var byPath = Dictionary(catalog.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var hits: [(Int, SavedApplication)] = []
        var seen = Set<String>()
        for row in library.applications where seen.insert(row.path).inserted {
            let app = byPath.removeValue(forKey: row.path) ?? InstalledApplication(name: row.name, path: row.path, bundleID: row.bundleID)
            let category = library.categories.first { $0.id == row.categoryID }?.name ?? "未分类"
            if let score = rank(app, saved: InstalledApplication.normalized(row.name + " " + category)) {
                hits.append((score, row))
            }
        }
        for app in catalog where byPath.removeValue(forKey: app.path) != nil {
            if let score = rank(app) {
                hits.append((score, SavedApplication(id: app.recordID, name: app.name, path: app.path, bundleID: app.bundleID, categoryID: nil)))
            }
        }
        return hits.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
}

@MainActor
final class AppLibraryStore: ObservableObject {
    @Published private(set) var library: AppLibrary
    @Published var scope: LibraryScope = .all
    @Published var query = ""
    @Published var showAddApplications = false
    @Published var catalog: [InstalledApplication] = []
    @Published var catalogLoading = false
    @Published var message: String?
    @Published var notice: String?
    @Published var runningBundleIDs: Set<String> = []
    @Published var pickerQuery = ""
    @Published var pickerSelection: Set<String> = []
    @Published var pickerCategory: UUID?
    @Published var pickerPins = false
    var onLaunch: (() -> Void)?
    let repository: LibraryRepository
    let undoManager = UndoManager()
    private var writable = true
    private var icons: [String: NSImage] = [:]
    private var observers: [NSObjectProtocol] = []

    init(repository: LibraryRepository? = nil) {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("WindowNest", isDirectory: true)
        self.repository = repository ?? LibraryRepository(url: folder.appendingPathComponent("library.json"))
        do { library = try self.repository.load() }
        catch { library = AppLibrary(); writable = false; message = "\(LibraryError.unreadableLibrary.localizedDescription)\n\(error.localizedDescription)" }
        refreshRunning()
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshRunning() }
            })
        }
    }

    var title: String {
        switch scope {
        case .all: return "全部应用"
        case .uncategorized: return "未分类"
        case let .category(id): return library.categories.first { $0.id == id }?.name ?? "应用收纳"
        }
    }
    var searchResults: [SavedApplication] {
        ApplicationSearch(query).results(library: library, catalog: catalog)
    }
    var filteredCatalog: [InstalledApplication] {
        let search = ApplicationSearch(pickerQuery)
        return catalog.filter { search.rank($0) != nil }
    }
    func categoryName(_ id: UUID?) -> String { library.categories.first { $0.id == id }?.name ?? "未分类" }
    func count(_ scope: LibraryScope) -> Int {
        library.applications.filter {
            switch scope { case .all: return true; case .uncategorized: return $0.categoryID == nil; case let .category(id): return $0.categoryID == id }
        }.count
    }
    func icon(_ path: String) -> NSImage {
        if let image = icons[path] { return image }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons[path] = image
        return image
    }
    func available(_ app: SavedApplication) -> Bool { FileManager.default.fileExists(atPath: app.path) }

    private func transact(_ mutation: (inout AppLibrary) throws -> Void) {
        guard writable else { message = LibraryError.unreadableLibrary.localizedDescription; return }
        do {
            var next = library
            try mutation(&next)
            try install(next)
        } catch { message = "未能保存收纳更改：\(error.localizedDescription)" }
    }
    private func install(_ next: AppLibrary) throws {
        guard next != library else { return }
        try repository.save(next)
        let previous = library
        library = next
        undoManager.registerUndo(withTarget: self) { target in
            do { try target.install(previous) }
            catch { target.message = "无法撤销更改：\(error.localizedDescription)" }
        }
        undoManager.setActionName("收纳更改")
        if case let .category(id) = scope, !next.categories.contains(where: { $0.id == id }) { scope = .uncategorized }
    }
    func refreshApplications() {
        if !query.isEmpty || showAddApplications { loadCatalog(force: true) }
        icons.removeAll()
        refreshRunning()
        lastCatalogUpdate = -.infinity
        objectWillChange.send()
    }
    func add(_ urls: [URL], category: UUID?, pin: Bool = false, before: UUID? = nil) {
        do {
            let apps = try urls.map(InstalledApplication.read)
            transact { data in
                for app in apps {
                    try data.add(name: app.name, path: app.path, bundleID: app.bundleID, categoryID: pin ? nil : category)
                    guard let id = data.applications.first(where: { $0.path == app.path })?.id else { continue }
                    if pin { data.pinApplication(id: id, before: before) }
                    else if let before { data.placeApplication(id: id, before: before) }
                }
            }
        } catch { message = error.localizedDescription }
    }
    func move(_ id: UUID, to category: UUID?) { transact { try $0.moveApplication(id: id, categoryID: category) } }
    func remove(_ app: SavedApplication) { transact { $0.removeApplication(id: app.id) } }
    func reorder(_ category: AppCategory, offset: Int) { transact { $0.reorderCategory(id: category.id, offset: offset) } }

    func isPinned(_ app: SavedApplication) -> Bool { library.pinnedApplicationIDs.contains(app.id) }
    func pin(_ app: SavedApplication) { transact { $0.pinApplication(id: app.id) } }
    func unpin(_ app: SavedApplication) { transact { $0.unpinApplication(id: app.id) } }
    func reorderApp(_ app: SavedApplication, offset: Int, pinned: Bool = false) {
        transact { data in
            if pinned { data.reorderPinned(id: app.id, offset: offset) }
            else { data.reorderApplication(id: app.id, offset: offset) }
        }
    }
    func orderIndex(_ app: SavedApplication, pinned: Bool = false) -> Int {
        let apps = pinned ? library.pinnedApplications : library.applications(in: app.categoryID.map(LibraryScope.category) ?? .uncategorized)
        return apps.firstIndex(where: { $0.id == app.id }) ?? 0
    }
    func canMove(_ app: SavedApplication, offset: Int, pinned: Bool = false) -> Bool {
        let apps = pinned ? library.pinnedApplications : library.applications(in: app.categoryID.map(LibraryScope.category) ?? .uncategorized)
        return apps.indices.contains(orderIndex(app, pinned: pinned) + offset)
    }
    func sortFolder() { transact { $0.sortApplications(in: scope) } }
    func categoryDialog(editing category: AppCategory? = nil) {
        let alert = NSAlert()
        alert.messageText = category == nil ? "新建应用分类" : "重命名分类"
        alert.informativeText = "按你的使用习惯整理应用。分类和应用图标会自动保存。"
        alert.addButton(withTitle: category == nil ? "创建" : "保存")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(string: category?.name ?? "")
        field.placeholderString = "例如：科研绘图、办公、常用工具"
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 26)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var createdID: UUID?
        transact { data in
            if let category { try data.renameCategory(id: category.id, name: field.stringValue) }
            else { createdID = try data.addCategory(name: field.stringValue, symbol: "folder") }
        }
        if let createdID, library.categories.contains(where: { $0.id == createdID }) { scope = .category(createdID) }
    }
    func deleteCategory(_ category: AppCategory) {
        // Removing a category keeps every app and moves its references to Uncategorized.
        transact { $0.removeCategory(id: category.id) }
        if scope == .category(category.id) { scope = .uncategorized }
    }

    func beginAdding() {
        pickerPins = false
        pickerSelection = []
        pickerQuery = ""
        pickerCategory = scope.categoryID
        showAddApplications = true
        loadCatalog()
    }
    func beginPinning() { beginAdding(); pickerPins = true; pickerCategory = nil }
    func chooseFiles(category: UUID?, pin: Bool = false) {
        let panel = NSOpenPanel()
        panel.title = "选择要收纳的应用"
        panel.prompt = "添加应用"
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK { add(panel.urls, category: category, pin: pin) }
    }
    func addPickerSelection() {
        add(catalog.filter { pickerSelection.contains($0.path) }.map { URL(fileURLWithPath: $0.path) }, category: pickerCategory, pin: pickerPins)
        showAddApplications = false
    }
    private var lastCatalogUpdate: TimeInterval = -.infinity
    func loadCatalog(force: Bool = false) {
        guard !catalogLoading, force || ProcessInfo.processInfo.systemUptime - lastCatalogUpdate > 30 else { return }
        catalogLoading = true
        let roots = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                     URL(fileURLWithPath: "/System/Library/CoreServices/Applications"),
                     FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleURL)
        Task { [weak self] in
            let primary = await Task.detached(priority: .userInitiated) {
                InstalledApplication.discover(roots: roots, additional: running + [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")])
            }.value
            guard let self else { return }
            self.catalog = primary
            let complete = await Task.detached(priority: .utility) {
                let known = Set(primary.map(\.path))
                let extra = InstalledApplication.indexedApps().filter { !known.contains($0.path) }
                let more = InstalledApplication.discover(roots: [], additional: extra)
                return (primary + more.filter { !known.contains($0.path) }).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }.value
            self.catalog = complete
            self.lastCatalogUpdate = ProcessInfo.processInfo.systemUptime
            self.catalogLoading = false
        }
    }

    func launch(_ app: SavedApplication) {
        guard available(app) else { message = "找不到“\(app.name)”。应用可能被移动或移除了，请重新添加它。"; return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: configuration) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                if let error { self.message = "无法打开“\(app.name)”：\(error.localizedDescription)" }
                else { self.onLaunch?() }
            }
        }
    }
    func reveal(_ app: SavedApplication) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)]) }
    private func refreshRunning() { runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) }

    func acceptDrop(_ providers: [NSItemProvider], category: UUID?, pin: Bool = false, before: UUID? = nil) -> Bool {
        let supported = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || $0.canLoadObject(ofClass: NSString.self) }
        for provider in supported {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                    let url: URL?
                    if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                    else if let value = item as? URL { url = value }
                    else if let string = item as? String { url = URL(string: string) }
                    else { url = nil }
                    if let url { Task { @MainActor in self?.add([url], category: category, pin: pin, before: before) } }
                }
            } else {
                _ = provider.loadObject(ofClass: NSString.self) { [weak self] value, _ in
                    guard let text = value as? String, text.hasPrefix("windownest-app:"),
                          let id = UUID(uuidString: String(text.dropFirst("windownest-app:".count))) else { return }
                    Task { @MainActor in
                        guard let self else { return }
                        withAnimation(.easeInOut(duration: 0.18)) {
                            self.transact { data in
                                if pin {
                                    data.pinApplication(id: id, before: before)
                                    if before == nil { data.movePinnedToEnd(id: id) }
                                }
                                else if let before { data.placeApplication(id: id, before: before) }
                                else { try data.moveApplication(id: id, categoryID: category); data.moveApplicationToEnd(id: id) }
                            }
                        }
                    }
                }
            }
        }
        return !supported.isEmpty
    }
}
