import SwiftUI
import AppKit
import EventKit

@MainActor
final class AgendaController<Root: View>: NSObject, NSPopoverDelegate {
    private let makeRoot: (AgendaStore) -> Root
    init(makeRoot: @escaping (AgendaStore) -> Root) { self.makeRoot = makeRoot }
    let store = AgendaStore()
    private lazy var popover: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        let host = NSHostingController(rootView: makeRoot(store))
        host.sizingOptions = []
        host.sceneBridgingOptions = []
        popover.contentViewController = host
        return popover
    }()

    func popoverDidShow(_ notification: Notification) { store.setVisible(true, popover: true) }
    func popoverDidClose(_ notification: Notification) { store.setVisible(false, popover: true) }

    func toggle(from button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let window = button.window else { return }
        let available = window.screen?.visibleFrame.height ?? 700
        popover.contentSize = NSSize(width: 410, height: min(580, max(260, available - 42)))
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}

struct AgendaAppearance: EnvironmentKey {
    static let defaultValue = AgendaAppearance(glass: false, minimal: false)
    let glass: Bool
    let minimal: Bool
}
extension EnvironmentValues {
    var agendaAppearance: AgendaAppearance {
        get { self[AgendaAppearance.self] }
        set { self[AgendaAppearance.self] = newValue }
    }
}

private struct AgendaPrimaryAction: ViewModifier {
    @Environment(\.agendaAppearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), appearance.glass, !opaque, contrast != .increased {
            content.buttonStyle(.glassProminent)
        } else { content.buttonStyle(.borderedProminent) }
    }
}

private struct AgendaCompletionButton: View {
    let title: String
    let done: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.agendaAppearance) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    var body: some View {
        let label = done ? "标为未完成" : "标记完成"
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Color.accentColor, lineWidth: contrast == .increased ? 2 : 1.4)
                Circle().fill(Color.accentColor)
                    .padding(3)
                    .scaleEffect(done ? 1 : hovered && enabled ? 0.72 : 0)
                    .opacity(done ? 1 : 0.24)
            }
            .frame(width: 17, height: 17)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(CompletionPress(simple: reduced || appearance.minimal))
        .onHover { hovered = $0 }
        .animation(reduced || appearance.minimal ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: done)
        .animation(reduced || appearance.minimal ? nil : .easeOut(duration: 0.12), value: hovered)
        .accessibilityLabel("\(label)，\(title)")
        .accessibilityValue(done ? "已完成" : "待办")
        .help(label)
    }
    private struct CompletionPress: ButtonStyle {
        let simple: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.scaleEffect(configuration.isPressed && !simple ? 0.84 : 1)
                .animation(simple ? nil : .spring(duration: 0.18, bounce: 0.25), value: configuration.isPressed)
        }
    }
}

struct AgendaView: View {
    @Environment(\.agendaAppearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ObservedObject var store: AgendaStore
    var openPopover: () -> Void = {}
    var embedded = false
    @State private var owner = UUID()
    @State private var fresh = WorkEntry()
    @State private var paper = PaperQueue()
    @AppStorage(PaperRip.preference) private var paperSound = true
    @AppStorage(PaperRip.volumeKey) private var paperVolume = PaperRip.defaultVolume
    @State private var syncAfterEdit = false
    @FocusState private var searchFocused: Bool
    @State private var draft: WorkEntry?
    @State private var deletion: WorkEntry?
    @State private var filter: AgendaFilter?
    @State private var period = AgendaPeriod()
    @State private var editingReminder: AgendaItem?
    private var status: AgendaFilter { filter ?? (embedded ? .all : .pending) }
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }
    @State private var search = ""
    @State private var selecting = ""
    private var pending: Int { store.rows.filter(\.needsSync).count }
    private func commit(_ value: WorkEntry) -> Bool {
        guard store.save(value) else { return false }
        Task { await store.sync(owner: owner) }
        return true
    }
    var body: some View {
        HStack(spacing: 0) {
            if embedded {
                VStack(alignment: .leading, spacing: 0) {
                    ScrollView {
                    AgendaEditor(store: store, item: fresh, existing: false, inline: true, clear: { fresh = WorkEntry() }) { value in
                        guard commit(value) else { return false }
                        fresh = WorkEntry()
                        filter = .pending
                        period.reveal(value.due, now: Date(), calendar: calendar)
                        search = ""
                        return true
                    }.id(fresh.id).disabled(store.busy)
                    }.frame(width: 392)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 6).padding(.top, 6)
                Divider()
            }
            ZStack {
                if !embedded, let item = editingReminder {
                    ScrollView { reminderEditor(item) }
                } else if !embedded, let value = draft {
                    ScrollView {
                        AgendaEditor(store: store, item: value, existing: store.rows.contains { $0.id == value.id },
                                     cancel: { draft = nil }) { edited in
                            guard commit(edited) else { return false }
                            filter = edited.done ? .completed : .pending
                            search = ""
                            draft = nil
                            return true
                        }.id(value.id).disabled(store.busy)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(reduced || appearance.minimal ? .opacity :
                        .scale(scale: 0.955, anchor: .topTrailing).combined(with: .opacity))
                } else if !embedded && store.chooser == owner {
                    ScrollView { listPicker }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    TimelineView(.everyMinute) { clock in column(clock.date) }.padding(.top, 16)
                        .transition(.opacity)
                }
            }
            .animation(reduced || appearance.minimal ? .easeOut(duration: 0.12) :
                .spring(response: 0.32, dampingFraction: 0.76), value: !embedded && draft != nil)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("WindowNest.AgendaSearch"))) { _ in
            if embedded { searchFocused = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("WindowNest.AgendaSync"))) { _ in
            if embedded { Task { await store.sync(owner: owner) } }
        }
    }
    private func column(_ now: Date) -> some View {
        let items = store.items
        let scope = embedded ? period : AgendaPeriod(span: .all)
        let results = AgendaResults(items: items, period: scope, filter: status, search: search, now: now, calendar: calendar)
        return VStack(spacing: 0) {
            if embedded {
                AgendaCalendar(period: $period, results: results, now: now, calendar: calendar, openPopover: openPopover)
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(now.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                            .font(.title2.bold())
                        AgendaProgress(results: results, showPending: true)
                    }
                    Spacer()
                    Button { draft = WorkEntry() } label: { Label("新建", systemImage: "plus") }
                        .modifier(AgendaPrimaryAction()).controlSize(.large).keyboardShortcut("n")
                        .disabled(store.busy)
                }.padding(.horizontal, 18).padding(.bottom, 14)
            }
            ViewThatFits(in: .horizontal) {
                if embedded {
                    HStack(spacing: 12) {
                        filters.frame(width: 190)
                        searchField.frame(minWidth: 172)
                    }
                }
                VStack(spacing: 10) { filters; searchField }
            }.padding(.horizontal, 16).padding(.bottom, 10)
            if results.outside + results.undated > 0 {
                HStack {
                    Text("范围外 \(results.outside) 项 · 未排期 \(results.undated) 项")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("查看全部时间") { period = AgendaPeriod(span: .all) }.buttonStyle(.link)
                }.font(.callout).padding(.horizontal, 18).padding(.bottom, 8)
            }
            Divider()
            list(results.rows, now: now)
                .id(ListScope(period: scope, filter: status, search: search))
                .onChange(of: ListScope(period: scope, filter: status, search: search)) { _, _ in paper = PaperQueue() }
                .onDisappear { paper = PaperQueue() }
            Divider()
            if !store.message.isEmpty || !store.readError.isEmpty {
                HStack {
                    Text(store.message.isEmpty ? store.readError : store.message).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    if store.needsPermission {
                        Button("打开设置") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
                        }
                    }
                }.padding(.horizontal, 14).padding(.top, 8)
            }
            HStack {
                Button { Task { await store.sync(owner: owner, selectList: true) } } label: {
                    Label(store.listName.isEmpty ? "选择提醒列表" : store.listName, systemImage: "checklist").lineLimit(1)
                }.buttonStyle(.borderless).help("选择要显示和同步的提醒列表")
                Spacer()
                if store.busy || store.reading {
                    ProgressView().controlSize(.small)
                } else if pending > 0 || !store.target.isEmpty {
                    Button { Task { await store.sync(owner: owner) } } label: {
                        Label(pending > 0 ? "同步 \(pending) 项" : "同步", systemImage: "arrow.triangle.2.circlepath")
                    }.fixedSize().help("读取所选列表并同步窗匣任务")
                }
            }.padding(.horizontal, 16).frame(height: 44).disabled(store.busy)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: Binding(get: { embedded ? editingReminder : nil }, set: { if embedded { editingReminder = $0 } })) { item in
            reminderEditor(item)
        }
        .sheet(item: Binding(get: { embedded ? draft : nil }, set: { if embedded { draft = $0 } }), onDismiss: {
            if syncAfterEdit { syncAfterEdit = false; Task { await store.sync(owner: owner) } }
        }) { value in
            AgendaEditor(store: store, item: value, existing: store.rows.contains { $0.id == value.id }, save: { v in
                if store.save(v) {
                    syncAfterEdit = true
                    draft = nil
                    filter = v.done ? .completed : .pending
                    period.reveal(v.due, now: Date(), calendar: calendar)
                    search = ""
                    return true
                }
                return false
            })
        }
        .sheet(isPresented: Binding(get: { embedded && store.chooser == owner }, set: { if embedded && !$0 && store.chooser == owner { store.chooser = nil } })) {
            listPicker
        }
        .alert("删除这项工作？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { row in
            Button("取消", role: .cancel) {}
            Button("仅删除本机记录", role: .destructive) { Task { await store.remove(row, alsoReminder: false) } }
            if row.reminderID != nil {
                Button("同时删除提醒事项", role: .destructive) { Task { await store.remove(row, alsoReminder: true) } }
            }
        } message: { row in
            Text(row.reminderID == nil ? row.title :
                "\(row.title)\n仅删除本机记录时，所选列表中的原提醒仍会显示。")
        }
    }
    private var listPicker: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("选择提醒列表").font(.title2.bold())
            Text("显示此列表的已有提醒，并将新任务写入这里。点圆圈会同步更改提醒的完成状态。共享列表中的成员可见新任务和备注。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("提醒列表", selection: $selecting) {
                Text("请选择").tag("")
                ForEach(store.choices, id: \.calendarIdentifier) { c in
                    Text("\(c.title) · \(c.source.title)").tag(c.calendarIdentifier)
                }
            }
            HStack {
                Button("暂不选择") { store.chooser = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("确定并同步") {
                    if let c = store.choices.first(where: { $0.calendarIdentifier == selecting }) {
                        store.choose(c)
                        filter = embedded ? .all : .pending
                        search = ""
                        period = AgendaPeriod(span: .all)
                        Task { await store.sync(owner: owner) }
                    }
                }.disabled(selecting.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 360)
        .onAppear { selecting = store.choices.contains(where: { $0.calendarIdentifier == store.target }) ? store.target : "" }
    }
    private var filters: some View {
        LiquidSegments<AgendaFilter>(title: "筛选",
            values: embedded ? [.all, .pending, .completed] : [.pending, .today, .completed],
            selection: Binding(get: { status }, set: { filter = $0 }), text: { $0.rawValue })
    }
    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("查找标题、安排人或内容", text: $search).focused($searchFocused).textFieldStyle(.plain)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("清除搜索")
            }
        }.padding(.horizontal, 12).frame(height: embedded ? 36 : 30).background(.quaternary.opacity(0.55), in: Capsule())
            .overlay(Capsule().strokeBorder(searchFocused ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: searchFocused ? 2 : 1))
    }
    private struct ListScope: Hashable {
        let period: AgendaPeriod
        let filter: AgendaFilter
        let search: String
    }
    private func toggle(_ item: AgendaItem, at index: Int) {
        guard !store.busy, paper.entries[item.id] == nil else { return }
        if let row = item.local {
            guard store.rows.contains(row) else { return }
            var changed = row
            changed.done.toggle()
            guard store.save(changed) else { return }
            let linked = row.reminderID != nil
            if !row.done {
                paper.hold(item, at: index)
                if !linked { celebrate(item.id) }
            }
            Task {
                await store.sync(owner: owner) { written in
                    if linked, !row.done, row.id == written, paper.entries[item.id]?.tearing == false {
                        celebrate(item.id)
                    }
                }
                if linked, paper.entries[item.id]?.tearing == false { releaseSlip(item.id) }
            }
        } else if store.toggleReminder(item), !item.done {
            paper.hold(item, at: index)
            celebrate(item.id)
        }
    }

    private func releaseSlip(_ id: String) {
        paper.finish(id, removing: status == .pending || status == .today)
    }

    private func celebrate(_ id: String) {
        if paperSound { PaperRip.play(volume: paperVolume) }
        guard !reduced, !appearance.minimal else { releaseSlip(id); return }
        withAnimation(.linear(duration: PaperRip.duration), completionCriteria: .logicallyComplete) {
            paper.begin(id)
        } completion: {
            withAnimation(.easeOut(duration: 0.13)) { releaseSlip(id) }
        }
    }

    private func list(_ current: [AgendaItem], now: Date) -> some View {
        let cal = calendar
        let rows = paper.displaying(current)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, item in
                    if i == 0 || rows[i-1].due.map(cal.startOfDay(for:)) != item.due.map(cal.startOfDay(for:)) {
                        Text(item.due?.formatted(.dateTime.year().month().day().weekday().locale(Locale(identifier: "zh_CN"))) ?? "未排期")
                            .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.top, i == 0 ? 11 : 6).padding(.leading, 2)
                    }
                    let entry = paper.entries[item.id]
                    AgendaSlip(progress: entry?.tearing == true ? 1 : 0) {
                        AgendaCompletionButton(title: item.title, done: item.done || entry != nil) {
                            toggle(item, at: i)
                        }
                    } detail: {
                        if let row = item.local { localRow(row, now: now) }
                        else { reminderRow(item, now: now) }
                    }
                    .id(item.done)
                    .disabled(store.busy && entry == nil)
                    .allowsHitTesting(entry == nil)
                    .accessibilityHidden(entry != nil)
                    .transition(.opacity)
                }
            }.padding(.horizontal, 15).padding(.bottom, 12)
        }
        .overlay {
            if rows.isEmpty && !store.reading {
                VStack(spacing: 6) {
                    Image(systemName: search.isEmpty ? "calendar" : "magnifyingglass").font(.title2)
                    Text(!search.isEmpty ? "未找到匹配的工作" : embedded && period.selected != nil ? "这一天暂无匹配日程" :
                         status == .today ? "今天没有待办" : status == .completed ? "暂无已完成工作" :
                         status == .pending ? "暂无待办" : "暂无日程")
                        .font(.headline)
                }.foregroundStyle(.secondary)
            }
        }
    }
    private func slipTitle(_ text: String, done: Bool) -> some View {
        Text(text).font(.system(size: 13, weight: done ? .regular : .semibold))
            .foregroundStyle(done ? Color.secondary : Color.primary)
            .strikethrough(done).lineLimit(2)
    }

    private func deadline(_ date: Date, allDay: Bool, done: Bool, now: Date) -> some View {
        let late = !done && date < (allDay ? calendar.startOfDay(for: now) : now)
        let time = allDay ? "全天" : String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
        return Text((late ? "已逾期 " : "") + time)
            .foregroundStyle(late ? Color.red : done ? Color.secondary : Color.accentColor)
            .monospacedDigit().fixedSize()
    }

    private func reminderRow(_ item: AgendaItem, now: Date) -> some View {

        return HStack(alignment: .top, spacing: 6) {
            Button {
                editingReminder = item
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        slipTitle(item.title, done: item.done)
                        if !item.details.isEmpty {
                            Text(item.details).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        HStack {
                            if let due = item.due {
                                deadline(due, allDay: item.allDay, done: item.done, now: now)
                            }
                            if !item.by.isEmpty { Label(item.by, systemImage: "person").lineLimit(1) }
                            Text(store.listName.isEmpty ? "提醒事项" : store.listName).lineLimit(1)
                                .foregroundStyle(.secondary)
                        }.font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("编辑提醒事项")
            Button { editingReminder = item } label: {
                Image(systemName: "pencil").frame(width: 22, height: 22).accessibilityLabel("编辑提醒事项")
            }.buttonStyle(.borderless).help("修改标题、安排人和截止日期")
        }.padding(.vertical, 10)
            .overlay { AgendaRightClick { if !store.busy { editingReminder = item } } }
    }
    private func reminderEditor(_ item: AgendaItem) -> some View {
        SystemReminderEditor(store: store, edit: ReminderEdit(item), cancel: { editingReminder = nil }) { edit in
            guard store.saveReminder(edit) else { return false }
            editingReminder = nil
            search = ""
            if embedded {
                if edit.scheduled { period.reveal(edit.date, now: Date(), calendar: calendar) }
                else { period = AgendaPeriod(span: .all) }
            } else if status == .today { filter = .pending }
            return true
        }.id(item.id)
    }
    private func localRow(_ row: WorkEntry, now: Date) -> some View {
        return HStack(alignment: .top, spacing: 6) {
            Button { draft = row } label: {
                VStack(alignment: .leading, spacing: 5) {
                    slipTitle(row.title, done: row.done)
                    if !row.details.isEmpty { Text(row.details).lineLimit(2).foregroundStyle(.secondary).font(.callout) }
                    HStack(spacing: 8) {
                        deadline(row.due, allDay: false, done: row.done, now: now)
                        if !row.by.isEmpty { Label(row.by, systemImage: "person").lineLimit(1) }
                        if !row.done && row.alarmOffset != 0 {
                            Label(row.alarmDate.formatted(.dateTime.month().day().hour().minute()), systemImage: "bell").lineLimit(1)
                        }
                        if row.needsSync {
                            Image(systemName: "icloud.and.arrow.up")
                                .accessibilityLabel("本机已保存，待同步").help("本机已保存，待同步至提醒事项")
                        }
                        else if row.reminderID != nil { Image(systemName: "checkmark.icloud").help("已同步至提醒事项") }
                    }.font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            if row.legacyOnly {
                Button("补建提醒") {
                    if store.queueLegacy(row.id) { Task { await store.sync(owner: owner) } }
                }.foregroundStyle(Color.accentColor).fixedSize()
                 .help("保留原日历事件，另建一条提醒事项")
            }
            Menu {
                Button("编辑") { draft = row }
                Button("删除…", role: .destructive) { deletion = row }
            } label: { Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 22, height: 22).accessibilityLabel("更多操作") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }.buttonStyle(.plain).padding(.vertical, 10)
            .overlay { AgendaRightClick { if !store.busy { draft = row } } }
    }
}

struct AgendaEditor: View {
    @ObservedObject var store: AgendaStore
    @State var item: WorkEntry
    let existing: Bool
    var inline = false
    var clear: (() -> Void)? = nil
    var cancel: (() -> Void)? = nil
    let save: (WorkEntry) -> Bool
    @Environment(\.dismiss) var dismiss
    @State private var failed = false
    @State private var sentence = ""
    @State private var applied = ""
    @State private var previous: AgendaParser?
    @FocusState private var typing: Bool

    // Only update values still owned by recognition. Keep manual corrections.
    private func recognize(force: Bool = false) {
        guard !existing, force || applied != sentence else { return }
        let raw = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = raw.isEmpty ? nil : AgendaParser(raw)
        if force || item.title == (previous?.title ?? "") { item.title = next?.title ?? "" }
        if force || item.by == (previous?.by ?? "") { item.by = next?.by ?? "" }
        if force || item.details == (previous?.details ?? "") { item.details = next?.details ?? "" }
        if force || item.due == (previous?.due ?? initialDue) { item.due = next?.due ?? initialDue }
        previous = next
        applied = sentence
    }
    @State private var initialDue = Date()
    private var quickEntry: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("一句话新建", systemImage: "text.viewfinder").fontWeight(.medium).foregroundStyle(Color.accentColor)
                Spacer()
                if !sentence.isEmpty {
                    Button("重新识别") { recognize(force: true) }.buttonStyle(.link)
                        .help("用识别结果重新填写全部字段")
                }
            }
            TextField("张老师让我下周二下午三点交周报", text: $sentence, axis: .vertical)
                .lineLimit(1...3).focused($typing)
                .task(id: sentence) {
                    do { try await Task.sleep(for: .milliseconds(240)) } catch { return }
                    recognize()
                }
            if let hint = previous?.hint, !hint.isEmpty {
                Text(hint).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
    @State private var manualDue = false
    private var alarmControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            Picker("提醒时间", selection: Binding<Int>(
                get: { item.customAlarm == nil ? (item.leadMinutes ?? 0) : -1 },
                set: { minutes in
                    item.customAlarm = minutes < 0 ? item.alarmDate : nil
                    item.leadMinutes = minutes > 0 ? minutes : nil
                })) {
                Text("交付时").tag(0)
                Text("提前 10 分钟").tag(10)
                Text("提前 30 分钟").tag(30)
                Text("提前 1 小时").tag(60)
                Text("提前 1 天").tag(1440)
                Text("自定义…").tag(-1)
            }.fixedSize()
            if item.customAlarm != nil {
                DatePicker("自定义时间", selection: Binding(get: { item.alarmDate }, set: { item.customAlarm = $0 }),
                           displayedComponents: [.date, .hourAndMinute])
                    .environment(\.locale, Locale(identifier: "zh_CN"))
            }
            TimelineView(.everyMinute) { clock in
                VStack(alignment: .leading, spacing: 4) {
                    if !item.done && item.alarmDate < clock.date {
                        Text(item.due < clock.date ? "交付时间已过，请检查交付和提醒时间。" : "提醒时间已过，请重新选择。").foregroundStyle(.orange)
                    } else if item.alarmDate > item.due {
                        Text("提醒时间晚于交付时间。").foregroundStyle(.orange)
                    }
                    if EKEventStore.authorizationStatus(for: .reminder) != .fullAccess {
                        Text("提醒事项未授权 · 仅保存到本机时不会提醒").foregroundStyle(.orange)
                    } else if store.target.isEmpty && item.reminderID == nil {
                        Text("选择提醒列表并同步后，系统才能提醒。").foregroundStyle(.secondary)
                    } else {
                        Text("保存后同步至系统提醒事项").foregroundStyle(.secondary)
                    }
                }
            }.font(.callout)
        }
    }
    private func refreshDefault() {
        guard !existing, !manualDue, previous?.due == nil, item.due <= Date() else { return }
        item.due = WorkEntry().due
        initialDue = item.due
    }
    @FocusState private var focus: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(existing ? "编辑日程" : "新建日程").font(.title2.bold())
            if !existing { quickEntry }
            VStack(alignment: .leading) {
                Text("工作标题").fontWeight(.medium)
                TextField("需要交付什么？", text: $item.title).focused($focus)
            }
            VStack(alignment: .leading) {
                Text("安排人").fontWeight(.medium)
                TextField("谁安排的？", text: $item.by)
            }
            VStack(alignment: .leading) {
                Text("工作内容").fontWeight(.medium)
                TextEditor(text: $item.details).font(.body).frame(height: 78).padding(6)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(.quaternary))
            }
            DatePicker("交付时间", selection: Binding(get: { item.due }, set: { manualDue = true; item.due = $0 }), displayedComponents: [.date, .hourAndMinute])
                .environment(\.locale, Locale(identifier:"zh_CN"))
            if !item.legacyOnly { alarmControls }
            if failed { Text("未能保存，请检查本机文件权限。").foregroundStyle(.red) }
            else if item.legacyOnly { Text("旧日历事件会保留。保存后可在列表中点“补建提醒”。") }
            HStack {
                if inline { Button("清空") { clear?() } } else { Button("取消") { if let cancel { cancel() } else { dismiss() } }.keyboardShortcut(.cancelAction) }
                Spacer()
                Button(inline ? "添加日程" : "保存") { recognize(); failed = !save(item) }.modifier(AgendaPrimaryAction()).keyboardShortcut("s", modifiers: .command)
                    .disabled(item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width: 392).controlSize(.large).onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshDefault() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("WindowNest.AgendaVisible"))) { _ in refreshDefault() }
        .onAppear { initialDue = item.due; refreshDefault(); focus = existing; typing = !inline && !existing }
    }
}

/// Only intercept secondary clicks. Primary clicks and scrolling stay with SwiftUI.
private struct AgendaRightClick: NSViewRepresentable {
    let edit: () -> Void
    final class HitArea: NSView {
        var edit: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            else { return nil }
            return super.hitTest(point)
        }
        override func rightMouseDown(with event: NSEvent) { edit?() }
        override func mouseDown(with event: NSEvent) { edit?() }
    }
    func makeNSView(context: Context) -> HitArea { HitArea() }
    func updateNSView(_ view: HitArea, context: Context) { view.edit = edit }
}

private struct SystemReminderEditor: View {
    @ObservedObject var store: AgendaStore
    @State var edit: ReminderEdit
    let cancel: () -> Void
    let save: (ReminderEdit) -> Bool
    @State private var error = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑提醒事项").font(.title2.bold())
            Text("工作标题").fontWeight(.medium)
            TextField("工作标题", text: $edit.title, axis: .vertical).lineLimit(1...4)
            Text("安排人").fontWeight(.medium)
            TextField("谁安排的？", text: $edit.by)
            HStack {
                Text("截止时间").fontWeight(.medium)
                Spacer()
                Text(!edit.scheduled ? "未排期" : edit.allDay ? "全天" : "已指定时间")
                    .font(.callout).foregroundStyle(.secondary)
            }
            VStack(spacing: 10) {
                HStack {
                    Image(systemName: "calendar").foregroundStyle(.secondary)
                    DatePicker("截止日期", selection: Binding(get: { edit.date }, set: { edit.setDay($0) }),
                               displayedComponents: .date)
                    Spacer()
                    Image(systemName: "clock").foregroundStyle(.secondary)
                    DatePicker("截止时刻", selection: Binding(get: { edit.date }, set: { edit.setClock($0) }),
                               displayedComponents: .hourAndMinute)
                }.labelsHidden().datePickerStyle(.compact)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                HStack {
                    Button("今天") { edit.setDay(Date()) }
                    Button("明天") { edit.setDay(Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()) }
                    Button(edit.scheduled && edit.allDay ? "指定时间" : "全天") {
                        edit.allDay = !edit.scheduled || !edit.allDay
                        edit.scheduled = true
                    }
                    Spacer()
                    if edit.scheduled {
                        Button("清除日期") { edit.scheduled = false }
                    } else {
                        Button("使用此时间") { edit.setClock(edit.date) }
                    }
                }.controlSize(.regular).buttonStyle(.borderless)
            }.padding(12).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            if !edit.original.details.isEmpty {
                ScrollView { Text(edit.original.details).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(height:72)
            }
            Text("保存到原提醒事项，安排人记录在备注中。").font(.callout).foregroundStyle(.secondary)
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button("保存") { if !save(edit) { error = store.message } }
                    .keyboardShortcut(.defaultAction).modifier(AgendaPrimaryAction())
                    .disabled(store.busy || edit.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.frame(width:340).padding(22).controlSize(.large)
    }
}
