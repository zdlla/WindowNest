import Foundation
import Combine
import EventKit

struct WorkEntry: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var by = ""
    var details = ""
    var due = Calendar.current.dateInterval(of: .hour, for: Date())!.end
    var done = false
    var eventID: String?
    var pending = true
    var marker: URL { URL(string: "windownest://agenda/" + id.uuidString)! }
    var eventTitle: String { (done ? "✓ " : "") + title }
    var notes: String {
        [by.isEmpty ? "" : "安排人：" + by, details].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    mutating func clean() {
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        by = by.trimmingCharacters(in: .whitespacesAndNewlines)
        details = details.trimmingCharacters(in: .whitespacesAndNewlines)
        due = Date(timeIntervalSince1970: floor(due.timeIntervalSince1970 / 60) * 60)
    }
}

@MainActor
final class AgendaStore: ObservableObject {
    @Published private(set) var rows = [WorkEntry]()
    @Published var message = ""
    @Published var busy = false
    @Published var choices = [EKCalendar]()
    @Published var target: String
    @Published var calendarName = ""
    @Published var needsPermission = false
    @Published var chooser: UUID?
    private let file: URL
    private let defaults: UserDefaults
    private var loadFailed = false
    private lazy var events = EKEventStore()

    init(file: URL = URL.applicationSupportDirectory.appending(path: "WindowNest/work-agenda.json"), defaults: UserDefaults = .standard) {
        self.file = file
        self.defaults = defaults
        target = defaults.string(forKey: "agenda.calendar") ?? ""
        if FileManager.default.fileExists(atPath: file.path) {
            do { rows = try JSONDecoder().decode([WorkEntry].self, from: Data(contentsOf: file)) }
            catch { loadFailed = true; message = "读取工作日程失败，已停止写入以保护原文件。" }
        }
        if !target.isEmpty && EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            calendarName = events.calendar(withIdentifier: target)?.title ?? ""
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
            next[i] = value
        } else { next.append(value) }
        return persist(next)
    }
    private func access() async -> Bool {
        needsPermission = false
        if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
            do {
                if try await events.requestFullAccessToEvents() { events.reset() }
            } catch { message = error.localizedDescription }
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            message = "未获日历完整访问权限。任务保留在本机，授权后请重试。"
            needsPermission = true
            return false
        }
        return true
    }
    private func presentChoices(_ owner: UUID) {
        choices = events.calendars(for: .event).filter { $0.allowsContentModifications }
        guard !choices.isEmpty else { message = "没有可写日历，请在系统日历中添加后重试。"; return }
        chooser = owner
    }
    func choose(_ calendar: EKCalendar) {
        target = calendar.calendarIdentifier
        calendarName = calendar.title
        defaults.set(target, forKey: "agenda.calendar")
        chooser = nil
    }
    private func linked(_ row: WorkEntry) -> EKEvent? {
        guard let id = row.eventID, let e = events.event(withIdentifier: id),
              e.url == row.marker, !e.hasRecurrenceRules, !e.hasAttendees else { return nil }
        return e
    }
    func sync(owner: UUID = UUID(), selectCalendar: Bool = false) async {
        guard !busy, !loadFailed else { return }
        busy = true
        defer { busy = false }
        message = ""
        guard await access() else { return }
        if selectCalendar { presentChoices(owner); return }
        var next = rows
        for i in next.indices where next[i].pending {
            let r = next[i]
            let e: EKEvent
            if r.eventID != nil {
                guard let old = linked(r) else {
                    message = "无法核对「\(r.title)」的原事件。请检查日历，已暂停此项以避免重复。"
                    continue
                }
                e = old
            } else {
                guard let c = events.calendar(withIdentifier: target), c.allowsContentModifications else {
                    presentChoices(owner); return
                }
                // Recover an event saved just before a crash or a failed local write.
                let q = events.predicateForEvents(withStart: r.due.addingTimeInterval(-60), end: r.due.addingTimeInterval(60), calendars: [c])
                if let found = events.events(matching: q).first(where: { $0.url == r.marker }) {
                    guard !found.hasRecurrenceRules, !found.hasAttendees else { message = "关联事件已变更，请检查日历。"; continue }
                    e = found
                } else {
                    e = EKEvent(eventStore: events)
                    e.calendar = c
                    e.url = r.marker
                }
            }
            e.title = r.eventTitle
            e.notes = r.notes
            e.startDate = r.due
            e.endDate = r.due.addingTimeInterval(15 * 60)
            e.isAllDay = false
            do {
                try events.save(e, span: .thisEvent)
                guard let id = e.eventIdentifier else { message = "日历未返回事件编号，请重试。"; continue }
                next[i].eventID = id
                next[i].pending = false
                guard persist(next) else { return }
            } catch { events.reset(); message = "同步失败：" + error.localizedDescription }
        }
    }
    func remove(_ row: WorkEntry, alsoCalendar: Bool) async {
        guard !busy, !loadFailed else { return }
        busy = true
        defer { busy = false }
        if alsoCalendar && row.eventID != nil {
            guard await access() else { return }
            guard let e = linked(row) else { message = "未找到可安全移除的关联事件，可选择仅删除本机记录。"; return }
            do { try events.remove(e, span: .thisEvent) }
            catch { message = error.localizedDescription; return }
        }
        message = ""
        persist(rows.filter { $0.id != row.id })
    }
}
