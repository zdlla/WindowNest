import Foundation

@MainActor func testAgenda() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("work-agenda.json")
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    let store = AgendaStore(file: file, defaults: defaults)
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
    precondition(reload.rows[0].eventTitle == "✓ 交付报告" && reload.rows[0].marker == first.marker)
    await reload.remove(v, alsoCalendar: false)
    precondition(reload.rows.isEmpty)
    try Data("invalid".utf8).write(to: file)
    let bad = AgendaStore(file: file, defaults: defaults)
    precondition(!bad.save(v))
    print("Agenda tests passed")
}
try await testAgenda()
