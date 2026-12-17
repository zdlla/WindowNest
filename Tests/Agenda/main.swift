import Foundation
import EventKit
import AppKit

func testPaper() {
    let items = (0..<4).map { i -> AgendaItem in
        var row = WorkEntry()
        row.title = "示例" + String(i)
        return AgendaItem(row)
    }
    var queue = PaperQueue()
    queue.hold(items[1], at: 1)
    queue.begin(items[1].id)
    queue.hold(items[2], at: 2)
    precondition(queue.displaying([items[0], items[3]]) == items)
    precondition(queue.displaying(items) == items)
    queue.finish(items[1].id, removing: true)
    precondition(queue.displaying([items[0], items[3]]) == [items[0],items[2],items[3]])
    queue.finish(items[2].id)
    precondition(queue.displaying([]).isEmpty)
    queue.hold(items[0], at: 0)
    precondition(queue.displaying([]) == [items[0]])
    queue.finish(items[0].id)
    precondition(queue.displaying([]).isEmpty)
    let wave = try! Data(contentsOf: URL(fileURLWithPath: "Resources/PaperFlick.wav"))
    precondition(wave.count == 44 + 5232 * 2)
    let sound = NSSound(data: wave)!
    precondition(abs(sound.duration - 0.218) < 0.002)
    let peak = stride(from: 44, to: wave.count, by: 2).map { i in
        abs(Int(Int16(bitPattern: UInt16(wave[i]) | UInt16(wave[i+1]) << 8)))
    }.max()!
    precondition((2500...2800).contains(peak))
    precondition(PaperRip.gain(0.8, elapsed: 0.25) == 0)
    precondition(PaperRip.gain(0.8, elapsed: 0.33) == 0.8)
    precondition(PaperRip.gain(-1, elapsed: 1) == 0 && PaperRip.gain(2, elapsed: 1) == 1)
    print("Passed paper completion, concurrent rows, last item and rip audio tests")
}
testPaper()

@MainActor func testAgenda() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("work-agenda.json")
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    let store = AgendaStore(file: file, defaults: defaults)
    let day = DateComponents(year:2026, month:12, day:16)
    let source = AgendaItem(identifier:"fixture", title:"测试", notes:"备注第一行\n\n第二段", components:day, done:false)
    precondition(!store.toggleReminder(source), "A stale reminder must not trigger feedback")
    var edit = ReminderEdit(source)
    precondition(edit.allDay && edit.components == day && edit.notes == source.details)
    edit.by = "李老师"
    edit.title = "测试修改"
    edit.date.addTimeInterval(86400)
    precondition(edit.components?.hour == nil && edit.components?.day == 17)
    let again = AgendaItem(identifier:"fixture",title:edit.title,notes:edit.notes,components:edit.components,done:false)
    precondition(again.by == "李老师" && again.details == source.details && again.allDay)
    edit = ReminderEdit(again)
    edit.by = ""
    precondition(edit.notes == source.rawNotes)
    edit.allDay = false
    precondition(edit.components?.hour != nil)
    edit.scheduled = false
    precondition(edit.components == nil)
    let noDate = AgendaItem(identifier:"free",title:"未排期",notes:"",components:nil,done:true)
    var free = ReminderEdit(noDate)
    free.title = "改标题"
    precondition(!free.scheduled && free.components == nil)
    free.setDay(source.due!)
    precondition(free.scheduled && free.components?.hour != nil && free.components?.day == day.day)
    var dated = ReminderEdit(source)
    dated.setDay(Calendar.current.date(byAdding: .day, value: 1, to: dated.date)!)
    precondition(dated.components?.hour == nil && dated.components != day)
    dated.setClock(free.date)
    precondition(!dated.allDay && dated.components?.minute == free.components?.minute)
    dated.scheduled = false
    precondition(dated.components == nil)
    print("Reminder edit tests passed")
    var timing = WorkEntry()
    let originalTiming = try JSONDecoder().decode(WorkEntry.self, from: JSONEncoder().encode(timing))
    precondition(originalTiming.alarmDate == timing.due)
    timing.leadMinutes = 30
    precondition(timing.alarmOffset == -1800)
    timing.customAlarm = timing.due.addingTimeInterval(-600)
    timing.due.addTimeInterval(3600)
    let saved = try JSONDecoder().decode(WorkEntry.self, from: JSONEncoder().encode(timing))
    precondition(saved.alarmOffset == -4200 && saved.alarmDate == timing.customAlarm)
    // Unsaved test object only. Never write to the user's reminder lists.
    let isolatedStore = EKEventStore()
    let reminder = EKReminder(eventStore: isolatedStore)
    var checkTiming = originalTiming
    checkTiming.updateAlarm(on: reminder)
    precondition(reminder.alarms?.first?.relativeOffset == 0)
    reminder.addAlarm(EKAlarm(relativeOffset: -7200))
    checkTiming.reminderID = "fixture"
    checkTiming.leadMinutes = 30
    checkTiming.updateAlarm(on: reminder)
    checkTiming.syncedOffset = checkTiming.alarmOffset
    checkTiming.updateAlarm(on: reminder)
    precondition(reminder.alarms?.map(\.relativeOffset).sorted() == [-7200,-1800])
    checkTiming.customAlarm = checkTiming.due.addingTimeInterval(-900)
    checkTiming.updateAlarm(on: reminder)
    precondition(reminder.alarms?.map(\.relativeOffset).sorted() == [-7200,-900])
    var v = WorkEntry()
    v.title = "  "
    precondition(!store.save(v))
    v.title = "  交付报告  "
    v.by = "项目负责人"
    v.details = "校核图表\n确认数据"
    v.due = Date(timeIntervalSince1970: 1800000005)
    precondition(store.save(v))
    let reload = AgendaStore(file: file, defaults: defaults)
    precondition(reload.rows.count == 1)
    let first = reload.rows[0]
    precondition(first.id == v.id && first.title == "交付报告" && first.due.timeIntervalSince1970 == 1800000000)
    precondition(first.notes == "安排人：项目负责人\n\n校核图表\n确认数据")
    precondition(first.pending && first.eventID == nil)
    let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
    precondition(attrs[.posixPermissions] as? Int == 0o600)
    v.done = true
    v.due = v.due.addingTimeInterval(3600)
    precondition(reload.save(v) && reload.rows.count == 1)
    precondition(reload.rows[0].done && reload.rows[0].title == "交付报告" && reload.rows[0].marker == first.marker)
    await reload.remove(v, alsoReminder: false)
    precondition(reload.rows.isEmpty)
    var legacy = v
    legacy.eventID = "fixture-event"
    legacy.pending = false
    try JSONEncoder().encode([legacy]).write(to: file)
    defaults.set("old-calendar", forKey: "agenda.calendar")
    let migrated = AgendaStore(file: file, defaults: defaults)
    precondition(migrated.target.isEmpty && migrated.rows[0].legacyOnly && !migrated.rows[0].needsSync)
    precondition(migrated.save(legacy) && !migrated.rows[0].needsSync)
    precondition(migrated.queueLegacy(legacy.id) && !migrated.queueLegacy(legacy.id))
    precondition(migrated.rows[0].needsSync && migrated.rows[0].reminderID == nil)
    precondition(first.scheduledTime.calendar?.identifier == .gregorian && first.scheduledTime.date == first.due)
    try Data("invalid".utf8).write(to: file)
    let bad = AgendaStore(file: file, defaults: defaults)
    precondition(!bad.save(v))
    print("Agenda tests passed")
}
try await testAgenda()

func testRecognition() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 10))!
    func parse(_ s: String, _ day: Int, _ hour: Int = 18, _ minute: Int = 0, start: Date? = nil) -> AgendaParser {
        let a = AgendaParser(s, now: start ?? now, zone: cal.timeZone)
        let d = cal.dateComponents([.day,.hour,.minute], from: a.due)
        if d.day != day || d.hour != hour || d.minute != minute { print("Unexpected:",s,d); exit(1) }
        return a
    }
    let first = parse("张老师让我下周二下午三点半前提交周报，附上最新数据",15,15,30)
    precondition(first.by == "张老师" && first.title == "提交周报" && first.details == "附上最新数据")
    let labeled = parse("工作标题：年度总结\n安排人：李主任\n工作内容：整理数据和图表\n交付时间：下周一 09:05",14,9,5)
    precondition(labeled.title == "年度总结" && labeled.by == "李主任" && labeled.details == "整理数据和图表")
    _ = parse("明天交初稿",13)
    _ = parse("后天上午十点开会",14,10)
    _ = parse("晚上8点发邮件",12,20)
    _ = parse("王总安排整理材料",12)
    _ = parse("整理材料",12,23,59,start:now.addingTimeInterval(12*3600))
    _ = parse("下星期一上午九点一刻开会",14,9,15)
    _ = parse("2026年12月31日 17:45 提交报告",31,17,45)
    _ = parse("下周一交材料",21,start:now.addingTimeInterval(2*86400))
    _ = parse("下周二交材料",5,start:cal.date(from:DateComponents(year:2026,month:12,day:31)))
    precondition(!parse("2月30日提交",12).hint.isEmpty)
    let a = parse("安排人：张三，明天下午三点提交方案",13,15)
    precondition(a.by == "张三" && a.title == "提交方案")
    let b = parse("下周二前完成项目初稿，李主任安排的",15)
    precondition(b.by == "李主任" && b.title == "完成项目初稿")
    let c = parse("王经理说让我在后天上午九点前整理反馈",14,9)
    precondition(c.by == "王经理" && c.title == "整理反馈")
    let d = parse("标题：月报，内容：明天下午2点交财务，安排人：小李",13,14)
    precondition(d.by == "小李" && d.title == "月报")
    print("Agenda recognition tests passed")
}
testRecognition()

func testAgendaCalendar() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    func date(_ y: Int, _ m: Int, _ d: Int, _ hour: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }
    let now = date(2026,12,12,15)
    var period = AgendaPeriod()
    let original = period.dates(now: now, calendar: cal)!
    precondition(original == date(2026,12,12)..<date(2027,1,2))
    let local = WorkEntry(title: "本机工作", by: "安排人甲", due: now, reminderID: "owned", pending: false)
    func reminder(_ key: String, _ due: Date?, _ done: Bool = false, marker: URL? = nil) -> ReminderSnapshot {
        ReminderSnapshot(identifier: key, marker: marker, title: "工作" + key, notes: "原备注",
            components: due.map { cal.dateComponents([.year,.month,.day,.hour,.minute], from: $0) }, done: done)
    }
    let examples = [
        reminder("owned", now), reminder("changedID", now, marker: local.marker),
        reminder("old", date(2025,6,1), true), reminder("late", date(2026,12,11)),
        reminder("morning", date(2026,12,12,9)), reminder("last", date(2027,1,1,23), true),
        reminder("outside", date(2027,1,2)), reminder("floating", nil)
    ]
    let imported = ReminderSnapshot.imported(examples + examples, excluding: [local])
    precondition(imported.count == 6 && imported.allSatisfy { $0.local == nil && $0.reminderID != nil })
    precondition(AgendaItem(local).reminderID == nil)
    var toggled = imported.first { $0.reminderID == "morning" }!
    let originalItem = toggled
    toggled.done = true
    func visible(_ filter: AgendaFilter) -> [AgendaItem] {
        AgendaResults(items: [toggled], period: period, filter: filter, search: "", now: now, calendar: cal).rows
    }
    precondition(visible(.pending).isEmpty && visible(.completed) == [toggled])
    toggled.done = false
    precondition(visible(.completed).isEmpty && visible(.pending) == [originalItem])
    precondition(imported == ReminderSnapshot.imported(examples, excluding: [local]))
    precondition(ReminderSnapshot.imported([], excluding: [local]).isEmpty)
    func results(_ status: AgendaFilter = .all, _ query: String = "") -> AgendaResults {
        AgendaResults(items: [AgendaItem(local)] + imported, period: period, filter: status, search: query, now: now, calendar: cal)
    }
    let three = results()
    precondition(three.total == 3 && three.completed == three.rows.filter(\.done).count)
    precondition(results(.pending).completed == three.completed && results(.completed).total == three.total)
    precondition(results(.pending, "安排人甲").total == 1)
    precondition(results(.today).total == 2)
    precondition(three.days.count == 21 && three.rows.count == 3 && three.counts[date(2026,12,12)] == 2)
    precondition(three.outside == 3 && three.undated == 1)
    precondition(results(.all,"安排人甲").rows.count == 1 && results(.all,"原备注").rows.count == 2)
    period.selected = date(2027,1,1)
    precondition(results(.pending).completed == 1 && results(.pending).total == 1)
    precondition(results().rows.map(\.title) == ["工作last"] && results(.pending).rows.isEmpty)
    period.step(1, now: now, calendar: cal)
    precondition(period.selected == nil && results().days.first == original.upperBound && results().rows.count == 1)
    period.step(-1, now: now, calendar: cal)
    precondition(results().days == three.days)
    period.zoom(.week, now: now, calendar: cal)
    precondition(results().days.count == 7)
    period.reveal(date(2028,2,29), now: now, calendar: cal)
    period.zoom(.month, now: now, calendar: cal)
    precondition(results().days.count == 29)
    period.step(1, now: now, calendar: cal)
    precondition(results().days.first == date(2028,3,1) && results().days.count == 31)
    period.zoom(.all, now: now, calendar: cal)
    precondition(results().rows.count == 7 && results().rows.first?.due == nil)
    precondition(results(.completed).rows.count == 2 && results(.pending).rows.count == 5)
    precondition(results(.today).rows.count == 2 && results(.all,"floating").rows.count == 1)
    let allDay = AgendaItem(identifier: "day", title: "全天", notes: "",
        components: DateComponents(timeZone: TimeZone(identifier: "America/New_York"), year: 2026, month: 12, day: 12),
        done: false, timeZone: cal.timeZone)
    precondition(allDay.allDay && allDay.due == original.lowerBound)
    cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let dst = AgendaPeriod().dates(now: date(2026,3,1), calendar: cal)!
    precondition(dst.upperBound == date(2026,3,22) && dst.upperBound.timeIntervalSince(dst.lowerBound) == 21*86400-3600)
    print("Agenda range, DST, leap month, history, undated, filters and reminder deduplication passed")
}
testAgendaCalendar()
