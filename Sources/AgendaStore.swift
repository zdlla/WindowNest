import Foundation
import Combine
import EventKit

struct WorkEntry: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var by = ""
    var details = ""
    var due: Date = {
        let now = Date(), cal = Calendar.current
        let next = cal.dateInterval(of: .hour, for: now)?.end ?? now
        return cal.isDate(next, inSameDayAs: now) ? next : (cal.date(bySettingHour: 23, minute: 59, second: 0, of: now) ?? now)
    }()
    // Missing fields in pre-0.22.16 records mean a reminder at delivery.
    var leadMinutes: Int?
    var customAlarm: Date?
    var syncedOffset: TimeInterval?
    var alarmOffset: TimeInterval {
        if let customAlarm { return customAlarm.timeIntervalSince(due) }
        return -Double(leadMinutes ?? 0) * 60
    }
    var alarmDate: Date { due.addingTimeInterval(alarmOffset) }
    func updateAlarm(on reminder: EKReminder) {
        // Preserve alarms added separately in Reminders.
        let previous = syncedOffset ?? 0
        if reminderID == nil || previous != alarmOffset {
            let alarms = reminder.alarms ?? []
            if previous != alarmOffset, let old = alarms.first(where: {
                $0.absoluteDate == nil && $0.structuredLocation == nil && $0.relativeOffset == previous
            }) { reminder.removeAlarm(old) }
            if !alarms.contains(where: { $0.absoluteDate == nil && $0.structuredLocation == nil && $0.relativeOffset == alarmOffset }) {
                reminder.addAlarm(EKAlarm(relativeOffset: alarmOffset))
            }
        }
    }
    var done = false
    var eventID: String? // Legacy only. Never use this to update or delete an event.
    var reminderID: String?
    var creatingInList: String?
    var legacyOnly: Bool { eventID != nil && reminderID == nil && creatingInList == nil }
    var needsSync: Bool { pending && !legacyOnly }
    var scheduledTime: DateComponents {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: due)
    }
    var pending = true
    var marker: URL { URL(string: "windownest://agenda/" + id.uuidString)! }
    var notes: String {
        [by.isEmpty ? "" : "安排人：" + by, details].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    mutating func clean() {
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        by = by.trimmingCharacters(in: .whitespacesAndNewlines)
        details = details.trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = customAlarm {
            customAlarm = Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 60) * 60)
        }
        due = Date(timeIntervalSince1970: floor(due.timeIntervalSince1970 / 60) * 60)
    }
}

struct ReminderSnapshot {
    let identifier: String
    let marker: URL?
    let title: String
    let notes: String
    let components: DateComponents?
    let done: Bool

    var item: AgendaItem {
        AgendaItem(identifier: identifier, title: title, notes: notes, components: components, done: done)
    }

    static func imported(_ snapshots: [Self], excluding rows: [WorkEntry]) -> [AgendaItem] {
        var seen = Set(rows.compactMap(\.reminderID))
        let markers = Set(rows.map(\.marker))
        return snapshots.compactMap { value in
            guard seen.insert(value.identifier).inserted,
                  value.marker.map(markers.contains) != true else { return nil }
            return value.item
        }
    }
}

@MainActor
final class AgendaStore: ObservableObject {
    @Published private(set) var rows = [WorkEntry]()
    @Published private(set) var imported: [AgendaItem] = []
    @Published private(set) var reading = false
    @Published private(set) var readError = ""
    @Published var message = ""
    @Published var busy = false
    @Published var choices = [EKCalendar]()
    @Published var target: String
    @Published var listName = ""
    @Published var needsPermission = false
    @Published var chooser: UUID?
    private let file: URL
    private let defaults: UserDefaults
    private var loadFailed = false
    private lazy var events = EKEventStore()

    var items: [AgendaItem] { rows.map(AgendaItem.init) + imported }
    private var readGeneration = 0
    private var observer: AnyCancellable?
    private var mainVisible = false
    private var popoverVisible = false

    func setVisible(_ visible: Bool, popover: Bool = false) {
        let wasVisible = mainVisible || popoverVisible
        if popover { popoverVisible = visible } else { mainVisible = visible }
        let active = mainVisible || popoverVisible
        guard active != wasVisible else { return }
        observer = nil
        if active {
            observer = NotificationCenter.default.publisher(for: .EKEventStoreChanged)
                .debounce(for: .milliseconds(450), scheduler: RunLoop.main)
                .sink { [weak self] _ in self?.reloadVisibleList() }
            reloadVisibleList()
        }
    }

    private func reloadVisibleList() {
        guard !target.isEmpty, !busy, mainVisible || popoverVisible else { return }
        Task { [weak self] in
            guard let self, !self.busy, self.mainVisible || self.popoverVisible else { return }
            await self.readList()
        }
    }

    private func invalidateRead() {
        readGeneration += 1
        reading = false
    }

    private func clearList() {
        invalidateRead()
        imported = []
        readError = ""
    }

    /// Read only the chosen list, including completed and unscheduled reminders.
    /// A fetch which finishes after changing lists may never replace the newer data.
    private func readList() async {
        guard !target.isEmpty else { return }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            clearList()
            readError = "需要提醒事项访问权限，请点同步重新授权。"
            return
        }
        let listID = target
        guard let list = events.calendars(for: .reminder).first(where: { $0.calendarIdentifier == listID }) else {
            clearList()
            listName = ""
            readError = "原提醒列表不可用，请重新选择。"
            return
        }
        listName = list.title
        readGeneration += 1
        let token = readGeneration
        reading = true
        defer { if token == readGeneration { reading = false } }
        let predicate = events.predicateForReminders(in: [list])
        let fetched: [ReminderSnapshot]? = await withCheckedContinuation { continuation in
            events.fetchReminders(matching: predicate) { reminders in
                let snapshot = reminders?.compactMap { value -> ReminderSnapshot? in
                    guard value.calendar?.calendarIdentifier == listID else { return nil }
                    return ReminderSnapshot(identifier: value.calendarItemIdentifier, marker: value.url,
                        title: value.title ?? "", notes: value.notes ?? "", components: value.dueDateComponents,
                        done: value.isCompleted)
                }
                continuation.resume(returning: snapshot)
            }
        }
        guard token == readGeneration, target == listID else { return }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            clearList()
            readError = "提醒事项权限已更改，请重新授权。"
            return
        }
        guard let fetched else {
            readError = "未能读取提醒列表，请重试同步。"
            return
        }
        readError = ""
        let newest = ReminderSnapshot.imported(fetched, excluding: rows)
        if imported != newest { imported = newest }
    }

    init(file: URL = URL.applicationSupportDirectory.appending(path: "WindowNest/work-agenda.json"), defaults: UserDefaults = .standard) {
        self.file = file
        self.defaults = defaults
        target = defaults.string(forKey: "agenda.reminderList") ?? ""
        if FileManager.default.fileExists(atPath: file.path) {
            do { rows = try JSONDecoder().decode([WorkEntry].self, from: Data(contentsOf: file)) }
            catch { loadFailed = true; message = "读取工作日程失败，已停止写入以保护原文件。" }
        }
        if !target.isEmpty && EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
            listName = events.calendar(withIdentifier: target)?.title ?? ""
        }
    }
    @discardableResult
    private func persist(_ next: [WorkEntry]) -> Bool {
        guard !loadFailed else { return false }
        do {
            try PrivateStorage.write(JSONEncoder().encode(next), to: file)
            rows = next
            return true
        } catch { message = "本机保存失败：" + error.localizedDescription; return false }
    }
    func save(_ input: WorkEntry) -> Bool {
        guard !busy else { return false }
        var value = input
        value.clean()
        guard !value.title.isEmpty else { return false }
        value.pending = true
        var next = rows
        if let i = next.firstIndex(where: { $0.id == value.id }) {
            value.eventID = next[i].eventID
            value.reminderID = next[i].reminderID
            value.creatingInList = next[i].creatingInList
            next[i] = value
        } else { next.append(value) }
        return persist(next)
    }
    // Request permission independently of syncing or enumerating reminder lists.
    func requestReminderAccess() async -> Bool {
        needsPermission = false
        message = ""
        let initial = EKEventStore.authorizationStatus(for: .reminder)
        var failure: String?
        if initial == .notDetermined || initial == .writeOnly {
            do {
                if try await events.requestFullAccessToReminders() { events.reset() }
            } catch { failure = error.localizedDescription }
        }
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            return true
        case .restricted:
            message = "系统限制了提醒事项访问，请检查屏幕使用时间或设备管理设置。"
        case .denied, .writeOnly:
            needsPermission = true
            message = "请在“隐私与安全性 → 提醒事项”中允许窗匣完全访问，再重试同步。任务已保留在本机。"
        default:
            message = "未完成提醒事项授权，请点“选择提醒列表”重试。" + (failure ?? "")
        }
        return false
    }
    private func presentChoices(_ owner: UUID) {
        choices = events.calendars(for: .reminder).filter { $0.allowsContentModifications }
        guard !choices.isEmpty else { message = "请先在“提醒事项”中新建可写列表，再重试。"; return }
        chooser = owner
    }
    func choose(_ calendar: EKCalendar) {
        if target != calendar.calendarIdentifier { clearList() }
        target = calendar.calendarIdentifier
        listName = calendar.title
        defaults.set(target, forKey: "agenda.reminderList")
        chooser = nil
    }
    func queueLegacy(_ id: UUID) -> Bool {
        guard !busy, !loadFailed, let i = rows.firstIndex(where: { $0.id == id && $0.legacyOnly }) else { return false }
        var next = rows
        next[i].eventID = nil
        next[i].pending = true
        return persist(next)
    }
    private func linked(_ row: WorkEntry) -> EKReminder? {
        guard let id = row.reminderID, let r = events.calendarItem(withIdentifier: id) as? EKReminder,
              r.url == row.marker, !r.hasRecurrenceRules, r.calendar.allowsContentModifications else { return nil }
        return r
    }
    private func writableReminder(_ item: AgendaItem) -> EKReminder? {
        guard !busy, !target.isEmpty, let id = item.reminderID, imported.contains(item) else {
            message = "列表已变化，请重新打开这条提醒。"
            return nil
        }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            clearList()
            needsPermission = true
            message = "提醒事项权限已更改，请重新授权后同步。"
            return nil
        }
        guard let reminder = events.calendarItem(withIdentifier: id) as? EKReminder,
              reminder.calendarItemIdentifier == id, let list = reminder.calendar,
              list.calendarIdentifier == target else {
            message = "这条提醒已移动或删除，请刷新列表。"
            reloadVisibleList()
            return nil
        }
        guard list.allowsContentModifications else {
            message = "此提醒列表不允许修改。"
            return nil
        }
        // A recurring reminder can have advanced to a different occurrence.
        let current = AgendaItem(identifier: id, title: reminder.title ?? "", notes: reminder.notes ?? "",
                                 components: reminder.dueDateComponents, done: reminder.isCompleted)
        guard current == item else {
            message = "这条提醒已在其他地方更改，请刷新后再试。"
            reloadVisibleList()
            return nil
        }
        return reminder
    }

    func saveReminder(_ edit: ReminderEdit) -> Bool {
        let item = edit.original
        guard let reminder = writableReminder(item), let index = imported.firstIndex(of: item) else { return false }
        let title = edit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { message = "请输入工作标题。"; return false }
        if edit.title != item.rawTitle { reminder.title = title }
        if edit.notes != item.rawNotes { reminder.notes = edit.notes.isEmpty ? nil : edit.notes }
        if edit.components != item.originalDate {
            if let start = reminder.startDateComponents, start == item.originalDate {
                reminder.startDateComponents = edit.components
            }
            reminder.dueDateComponents = edit.components
        }
        do {
            try events.save(reminder, commit: true)
        } catch {
            events.reset()
            message = "未能保存提醒事项：" + error.localizedDescription
            reloadVisibleList()
            return false
        }
        invalidateRead()
        imported[index] = AgendaItem(identifier: reminder.calendarItemIdentifier, title: reminder.title ?? "",
            notes: reminder.notes ?? "", components: reminder.dueDateComponents, done: reminder.isCompleted)
        message = ""
        reloadVisibleList()
        return true
    }

    @discardableResult
    func toggleReminder(_ item: AgendaItem) -> Bool {
        guard let reminder = writableReminder(item), let index = imported.firstIndex(of: item) else { return false }
        reminder.isCompleted = !item.done
        do {
            try events.save(reminder, commit: true)
        } catch {
            events.reset()
            message = "未能更新提醒事项：" + error.localizedDescription
            reloadVisibleList()
            return false
        }
        let needsReload = reading || reminder.hasRecurrenceRules
        invalidateRead()
        imported[index].done = !item.done
        message = ""
        if needsReload { reloadVisibleList() }
        return true
    }

    func sync(owner: UUID = UUID(), selectList: Bool = false,
              didWrite: (UUID) -> Void = { _ in }) async {
        guard !busy, !loadFailed else { return }
        busy = true
        defer { busy = false }
        guard await requestReminderAccess() else { clearList(); return }
        if selectList || (target.isEmpty && !rows.contains(where: \.needsSync)) { presentChoices(owner); return }
        // Refresh even when there are no local writes, or a write fails midway.
        await writePending(owner: owner, didWrite: didWrite)
        if chooser == nil { await readList() }
    }
    private func writePending(owner: UUID, didWrite: (UUID) -> Void) async {
        var next = rows
        for i in next.indices where next[i].needsSync {
            let r = next[i]
            let reminder: EKReminder
            if r.reminderID != nil {
                guard let old = linked(r) else {
                    message = "无法核对关联提醒事项，已暂停此项以避免重复。"
                    continue
                }
                reminder = old
            } else {
                let listID = r.creatingInList ?? target
                guard let list = events.calendars(for: .reminder).first(where: {
                    $0.calendarIdentifier == listID && $0.allowsContentModifications
                }) else {
                    if r.creatingInList != nil { message = "上次写入的列表不可用，请检查提醒事项。"; continue }
                    presentChoices(owner); return
                }
                // Only recover an interrupted creation by its unique local marker.
                var recovered: EKReminder?
                if r.creatingInList != nil {
                    let predicate = events.predicateForReminders(in: [list])
                    let found: [EKReminder]? = await withCheckedContinuation { continuation in
                        events.fetchReminders(matching: predicate) { items in
                            continuation.resume(returning: items?.filter { $0.url == r.marker })
                        }
                    }
                    guard let found, found.count <= 1, found.first?.hasRecurrenceRules != true else {
                        message = "无法确认上次写入结果，已暂停以避免重复。"; continue
                    }
                    recovered = found.first
                } else {
                    next[i].creatingInList = listID
                    guard persist(next) else { return }
                }
                if let recovered { reminder = recovered }
                else {
                    reminder = EKReminder(eventStore: events)
                    reminder.calendar = list
                    reminder.url = r.marker
                }
            }
            reminder.title = r.title
            reminder.notes = r.notes
            reminder.startDateComponents = r.scheduledTime
            reminder.dueDateComponents = r.scheduledTime
            r.updateAlarm(on: reminder)
            if reminder.isCompleted != r.done { reminder.isCompleted = r.done }
            do {
                try events.save(reminder, commit: true)
                next[i].reminderID = reminder.calendarItemIdentifier
                next[i].creatingInList = nil
                next[i].syncedOffset = r.alarmOffset
                next[i].pending = false
                guard persist(next) else { return }
                // Feedback for a linked entry need not wait for a full list read.
                didWrite(r.id)
            } catch { events.reset(); message = "提醒事项同步失败：" + error.localizedDescription; return }
        }
    }
    func remove(_ row: WorkEntry, alsoReminder: Bool) async {
        guard !busy, !loadFailed else { return }
        busy = true
        defer { busy = false }
        if alsoReminder && row.reminderID != nil {
            guard await requestReminderAccess() else { return }
            guard let r = linked(row) else { message = "无法核对关联提醒事项，可选择仅删除本机记录。"; return }
            do { try events.remove(r, commit: true) }
            catch { message = error.localizedDescription; return }
        }
        message = ""
        if persist(rows.filter { $0.id != row.id }) { await readList() }
    }
}
