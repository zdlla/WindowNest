import SwiftUI
import AppKit
import EventKit

@MainActor
final class AgendaController: NSObject, NSWindowDelegate {
    let store = AgendaStore()
    private var panel: NSPanel?
    func showPinned() {
        UserDefaults.standard.set(true, forKey: "agenda.pin")
        show()
        applyPin(true)
    }
    func show(activate: Bool = true) {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 410, height: 530),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            p.title = "工作日程"
            p.titlebarAppearsTransparent = true
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.isMovableByWindowBackground = true
            p.delegate = self
            let host = NSHostingController(rootView: AgendaView(store: store, pin: { [weak self] in self?.applyPin($0) }))
            host.sizingOptions = []
            p.contentViewController = host
            p.contentMinSize = NSSize(width: 360, height: 420)
            p.center()
            p.setFrameAutosaveName("WindowNest.WorkAgenda")
            panel = p
            applyPin(UserDefaults.standard.object(forKey: "agenda.pin") as? Bool ?? true)
        }
        if activate { NSApp.activate(); panel?.makeKeyAndOrderFront(nil) }
        else { panel?.orderFront(nil) }
    }
    private func applyPin(_ on: Bool) {
        panel?.level = on ? .floating : .normal
        panel?.collectionBehavior = on ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.moveToActiveSpace]
        UserDefaults.standard.set(on, forKey: "agenda.restore")
    }
    func windowWillClose(_ notification: Notification) {
        UserDefaults.standard.set(false, forKey: "agenda.restore")
    }
}

struct AgendaView: View {
    @ObservedObject var store: AgendaStore
    let pin: (Bool) -> Void
    var embedded = false
    @State private var owner = UUID()
    @State private var fresh = WorkEntry()
    @State private var syncAfterEdit = false
    @FocusState private var searchFocused: Bool
    @AppStorage("agenda.pin") private var pinned = true
    @State private var draft: WorkEntry?
    @State private var deletion: WorkEntry?
    @State private var filter = 0
    @State private var search = ""
    @State private var selecting = ""
    private var pending: Int { store.rows.filter(\.pending).count }
    private func commit(_ value: WorkEntry) -> Bool {
        guard store.save(value) else { return false }
        Task { await store.sync(owner: owner) }
        return true
    }
    var body: some View {
        HStack(spacing: 0) {
            if embedded {
                VStack(alignment: .leading, spacing: 0) {
                    AgendaEditor(item: fresh, existing: false, inline: true, clear: { fresh = WorkEntry() }) { value in
                        guard commit(value) else { return false }
                        fresh = WorkEntry()
                        filter = 0
                        search = ""
                        return true
                    }.id(fresh.id).disabled(store.busy)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 6).padding(.top, 6)
                Divider()
            }
            column.padding(.top, embedded ? 28 : 8)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("WindowNest.AgendaSearch"))) { _ in
            if embedded { searchFocused = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("WindowNest.AgendaSync"))) { _ in
            if embedded { Task { await store.sync(owner: owner) } }
        }
    }
    private var column: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    TimelineView(.everyMinute) { clock in Text(clock.date.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "zh_CN")))) }
                        .font(.title2.bold())
                    Text("待办 \(store.rows.filter { !$0.done }.count)  ·  已完成 \(store.rows.filter { $0.done }.count)")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if embedded {
                    Button { pin(true) } label: { Label("常驻小窗", systemImage: "pin") }.controlSize(.large)
                } else {
                Button {
                    pinned.toggle(); pin(pinned)
                } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned ? Color.accentColor : .secondary)
                        .frame(width: 26, height: 28)
                }.buttonStyle(.plain).help(pinned ? "取消常驻置顶" : "常驻置顶，跨桌面显示")
                Button { draft = WorkEntry() } label: { Label("新建", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut("n")
                    .disabled(store.busy)
                }
            }.padding(.horizontal, 18).padding(.bottom, 14)
            Picker("筛选", selection: $filter) {
                Text("待办").tag(0); Text("今天").tag(1); Text("已完成").tag(2)
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 16)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("查找标题、安排人或内容", text: $search).focused($searchFocused).textFieldStyle(.plain)
                if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain) }
            }.padding(9).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
                .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            TimelineView(.everyMinute) { clock in
                list(clock.date)
            }
            Divider()
            if !store.message.isEmpty {
                HStack {
                    Text(store.message).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    if store.needsPermission {
                        Button("打开设置") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                        }
                    }
                }.padding(.horizontal, 14).padding(.top, 8)
            }
            HStack {
                Button { Task { await store.sync(owner: owner, selectCalendar: true) } } label: {
                    Label(store.calendarName.isEmpty ? "选择日历" : store.calendarName, systemImage: "calendar").lineLimit(1)
                }.buttonStyle(.borderless).help("选择新工作写入的日历")
                Spacer()
                if store.busy { ProgressView().controlSize(.small) }
                else if pending > 0 {
                    Button("同步 \(pending) 项") { Task { await store.sync(owner: owner) } }
                } else if !store.rows.isEmpty {
                    Label("已写入", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary).font(.callout)
                }
            }.padding(.horizontal, 16).frame(height: 44).disabled(store.busy)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $draft, onDismiss: {
            if syncAfterEdit { syncAfterEdit = false; Task { await store.sync(owner: owner) } }
        }) { value in
            AgendaEditor(item: value, existing: store.rows.contains { $0.id == value.id }, save: { v in
                if store.save(v) {
                    syncAfterEdit = true
                    draft = nil
                    filter = v.done ? 2 : 0
                    search = ""
                    return true
                }
                return false
            })
        }
        .sheet(isPresented: Binding(get: { store.chooser == owner }, set: { if !$0 && store.chooser == owner { store.chooser = nil } })) {
            VStack(alignment: .leading, spacing: 15) {
                Text("写入 Mac 日历").font(.title2.bold())
                Text("请选用私人日历。工作标题、安排人和内容对有权查看该日历的人可见。已有事件会保留在原日历。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Picker("目标日历", selection: $selecting) {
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
                            store.choose(c); Task { await store.sync(owner: owner) }
                        }
                    }.disabled(selecting.isEmpty).keyboardShortcut(.defaultAction)
                }
            }.padding(22).frame(width: 360)
            .onAppear { selecting = store.choices.contains(where: { $0.calendarIdentifier == store.target }) ? store.target : "" }
        }
        .alert("删除这项工作？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { row in
            Button("取消", role: .cancel) {}
            Button("仅删除本机记录", role: .destructive) { Task { await store.remove(row, alsoCalendar: false) } }
            if row.eventID != nil {
                Button("同时删除日历事件", role: .destructive) { Task { await store.remove(row, alsoCalendar: true) } }
            }
        } message: { Text($0.title) }
    }
    private func list(_ now: Date) -> some View {
        let cal = Calendar.current
        let rows = store.rows.filter { row in
            (filter == 2 ? row.done : !row.done && (filter == 0 || cal.isDate(row.due, inSameDayAs: now))) &&
            (search.isEmpty || (row.title + "\n" + row.notes).localizedCaseInsensitiveContains(search))
        }.sorted { filter == 2 ? $0.due > $1.due : $0.due < $1.due }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                    let late = !row.done && row.due < now
                    if i == 0 || !cal.isDate(rows[i-1].due, inSameDayAs: row.due) {
                        Text(row.due.formatted(.dateTime.year().month().day().weekday().locale(Locale(identifier: "zh_CN"))))
                            .font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 14)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        Button {
                            var v = row; v.done.toggle(); _ = commit(v)
                        } label: {
                            Image(systemName: row.done ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(row.done ? Color.green : .secondary)
                        }.help(row.done ? "重新打开" : "标记完成")
                        Button { draft = row } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(row.title).font(.body.weight(.medium)).strikethrough(row.done).lineLimit(2)
                                if !row.details.isEmpty { Text(row.details).lineLimit(2).foregroundStyle(.secondary).font(.callout) }
                                HStack(spacing: 8) {
                                    Text((late ? "已逾期 " : "") + String(format: "%02d:%02d", cal.component(.hour, from: row.due), cal.component(.minute, from: row.due)))
                                        .foregroundStyle(late ? Color.red : Color.accentColor).monospacedDigit().fixedSize()
                                    if !row.by.isEmpty { Label(row.by, systemImage: "person").lineLimit(1) }
                                    if row.pending { Image(systemName: "clock.arrow.circlepath").help("等待同步") }
                                }.font(.callout).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        Menu {
                            Button("编辑") { draft = row }
                            Button("删除…", role: .destructive) { deletion = row }
                        } label: { Image(systemName: "ellipsis").frame(width: 20,height: 20) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }.buttonStyle(.plain).disabled(store.busy).padding(.vertical, 11)
                    Divider().padding(.leading, 28)
                }
            }.padding(.horizontal, 18)
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(search.isEmpty ? ["暂无待办","今天没有待办","暂无已完成工作"][filter] : "未找到匹配的工作",
                    systemImage: search.isEmpty ? "checklist" : "magnifyingglass",
                    description: Text(search.isEmpty ? "点「新建」记录工作与交付时间" : "换个关键词试试"))
            }
        }
    }
}

struct AgendaEditor: View {
    @State var item: WorkEntry
    let existing: Bool
    var inline = false
    var clear: (() -> Void)? = nil
    let save: (WorkEntry) -> Bool
    @Environment(\.dismiss) var dismiss
    @State private var failed = false
    @FocusState private var focus: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing ? "编辑日程" : "新建日程").font(.title2.bold())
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
            DatePicker("交付时间", selection: $item.due, displayedComponents: [.date, .hourAndMinute])
                .environment(\.locale, Locale(identifier:"zh_CN"))
            Text(failed ? "未能保存，请检查本机文件权限。" : "日历事件从交付时间开始，持续 15 分钟。\n安排人和内容将写入备注。")
                .font(.callout).foregroundStyle(failed ? Color.red : .secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if inline { Button("清空") { clear?() } } else { Button("取消") { dismiss() }.keyboardShortcut(.cancelAction) }
                Spacer()
                Button(inline ? "添加日程" : "保存") { failed = !save(item) }.buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                    .disabled(item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width: 392).controlSize(.large).onAppear { focus = !inline }
    }
}
