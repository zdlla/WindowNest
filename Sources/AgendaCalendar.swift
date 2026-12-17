import SwiftUI

/// System reminders have no writable WorkEntry and never enter the local write queue.
struct AgendaItem: Identifiable, Equatable {
    let id: String
    let local: WorkEntry?
    let reminderID: String?
    let title: String
    let details: String
    let due: Date?
    let allDay: Bool
    var done: Bool
    let by: String
    let rawNotes: String
    let rawTitle: String
    let originalDate: DateComponents?

    init(_ row: WorkEntry) {
        by = row.by
        rawNotes = row.notes
        rawTitle = row.title
        originalDate = nil
        local = row
        reminderID = nil
        id = "local-" + row.id.uuidString
        title = row.title
        details = row.details
        due = row.due
        allDay = false
        done = row.done
    }

    init(identifier: String, title: String, notes: String, components: DateComponents?, done: Bool,
         timeZone: TimeZone = .current) {
        local = nil
        reminderID = identifier
        id = "reminder-" + identifier
        self.title = title.isEmpty ? "无标题提醒" : title
        rawTitle = title
        rawNotes = notes
        originalDate = components
        let lines = notes.components(separatedBy: "\n")
        if let line = lines.first, line.hasPrefix("安排人：") || line.hasPrefix("安排人:") {
            by = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            details = lines.dropFirst(lines.dropFirst().first == "" ? 2 : 1).joined(separator: "\n")
        } else {
            by = ""
            details = notes
        }
        self.done = done
        allDay = components != nil && components?.hour == nil
        guard var parts = components, parts.year != nil, parts.month != nil, parts.day != nil else {
            due = nil
            return
        }
        var cal = parts.calendar ?? Calendar(identifier: .gregorian)
        // An all-day or floating reminder must stay on its original civil date.
        cal.timeZone = allDay ? timeZone : parts.timeZone ?? timeZone
        parts.calendar = cal
        parts.timeZone = cal.timeZone
        due = cal.date(from: parts)
    }
}

enum AgendaSpan: String, CaseIterable {
    case week = "1 周", threeWeeks = "3 周", month = "月", all = "全部时间"
}
enum AgendaFilter: String {
    case all = "全部", pending = "待办", today = "今天", completed = "已完成"
}

struct AgendaPeriod: Hashable {
    var span: AgendaSpan = .threeWeeks
    var anchor: Date?
    var selected: Date?

    func dates(now: Date, calendar cal: Calendar) -> Range<Date>? {
        let start = cal.startOfDay(for: anchor ?? now)
        switch span {
        case .all: return nil
        case .month:
            guard let month = cal.dateInterval(of: .month, for: start) else { return nil }
            return month.start..<month.end
        case .week, .threeWeeks:
            guard let end = cal.date(byAdding: .day, value: span == .week ? 7 : 21, to: start) else { return nil }
            return start..<end
        }
    }
    mutating func step(_ direction: Int, now: Date, calendar cal: Calendar) {
        guard let range = dates(now: now, calendar: cal) else { return }
        anchor = span == .month ? cal.date(byAdding: .month, value: direction, to: range.lowerBound)
            : cal.date(byAdding: .day, value: direction * (span == .week ? 7 : 21), to: range.lowerBound)
        selected = nil
    }
    mutating func zoom(_ next: AgendaSpan, now: Date, calendar cal: Calendar) {
        let focus = selected ?? anchor
        span = next
        anchor = next == .all ? nil : focus
        selected = nil
        if let anchor, cal.isDate(anchor, inSameDayAs: now) { self.anchor = nil }
    }
    mutating func reveal(_ date: Date, now: Date, calendar cal: Calendar) {
        selected = nil
        if let range = dates(now: now, calendar: cal), !range.contains(date) {
            anchor = cal.startOfDay(for: date)
        }
    }
}

struct AgendaResults {
    let range: Range<Date>?
    let days: [Date]
    let counts: [Date: Int]
    let rows: [AgendaItem]
    let total: Int
    let completed: Int
    let outside: Int
    let undated: Int

    init(items: [AgendaItem], period: AgendaPeriod, filter: AgendaFilter, search: String, now: Date, calendar cal: Calendar) {
        let bounds = period.dates(now: now, calendar: cal)
        range = bounds
        var visibleDays = [Date]()
        if let bounds {
            var day = bounds.lowerBound
            while day < bounds.upperBound {
                visibleDays.append(day)
                guard let next = cal.date(byAdding: .day, value: 1, to: day), next > day else { break }
                day = next
            }
        }
        days = visibleDays
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var matches = [AgendaItem](), totals = [Date: Int]()
        var skipped = 0, unscheduled = 0
        // Status tabs affect the rows and day badges, not the denominator.
        var count = 0, done = 0
        for item in items {
            if filter == .today {
                guard let due = item.due, cal.isDate(due, inSameDayAs: now) else { continue }
            }
            guard term.isEmpty || item.title.localizedCaseInsensitiveContains(term)
                || item.by.localizedCaseInsensitiveContains(term) || item.details.localizedCaseInsensitiveContains(term) else { continue }
            let visible = filter == .all || (filter == .completed ? item.done : !item.done)
            if let bounds {
                guard let due = item.due else {
                    if visible { unscheduled += 1 }
                    continue
                }
                guard bounds.contains(due) else {
                    if visible { skipped += 1 }
                    continue
                }
                let day = cal.startOfDay(for: due)
                if visible { totals[day, default: 0] += 1 }
                if let selected = period.selected, !cal.isDate(selected, inSameDayAs: day) { continue }
            }
            count += 1
            if item.done { done += 1 }
            if visible { matches.append(item) }
        }
        total = count
        completed = done
        outside = skipped
        undated = unscheduled
        counts = totals
        rows = matches.sorted {
            guard let first = $0.due, let second = $1.due else { return $0.due == nil && $1.due != nil }
            return filter == .completed && bounds == nil ? first > second : first < second
        }
    }
}

struct AgendaProgress: View {
    let results: AgendaResults
    var showPending = false
    @Environment(\.agendaAppearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let done = results.completed
        let total = results.total
        let summary = "待办 \(total - done) 项，已完成 \(done) 项，共 \(total) 项"
        HStack(spacing: 6) {
            if total > 0 {
                ZStack {
                    Circle().stroke(.secondary.opacity(0.22), lineWidth: 2)
                    Circle().trim(from: 0, to: CGFloat(done) / CGFloat(total))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }.frame(width: 11, height: 11)
                if showPending { Text("待办 \(total - done)  ·") }
                Text("已完成 \(done)/\(total)")
            } else {
                Text("0 项")
            }
        }
        .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        .contentTransition(.numericText())
        .animation(reduced || appearance.minimal ? nil : .easeOut(duration: 0.22), value: done)
        .animation(reduced || appearance.minimal ? nil : .easeOut(duration: 0.22), value: total)
        .accessibilityElement(children: .ignore).accessibilityLabel(summary).help(summary)
    }
}

struct AgendaCalendar: View {
    @Binding var period: AgendaPeriod
    let results: AgendaResults
    let now: Date
    let calendar: Calendar
    let openPopover: () -> Void
    @Namespace private var selectionMotion
    @Environment(\.agendaAppearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var title: String {
        guard let first = results.days.first, let last = results.days.last else { return "全部日程" }
        let a = calendar.dateComponents([.year, .month, .day], from: first)
        let b = calendar.dateComponents([.year, .month, .day], from: last)
        if period.span == .month { return "\(a.year!)年\(a.month!)月" }
        let year = a.year == calendar.component(.year, from: now) ? "" : "\(a.year!)年"
        let end = a.month == b.month ? "" : "\(b.month!)月"
        return "\(year)\(a.month!)月\(a.day!)日 – \(end)\(b.day!)日"
    }

    private var leading: Int {
        guard period.span == .month, let first = results.days.first else { return 0 }
        return (calendar.component(.weekday, from: first) + 5) % 7
    }

    private func arrow(_ direction: Int) -> some View {
        let label = direction < 0 ? "上一段时间" : "下一段时间"
        return Button {
            period.step(direction, now: now, calendar: calendar)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right").frame(width: 16, height: 18)
        }.buttonBorderShape(.circle).accessibilityLabel(label).help(label)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                Text(title).font(.system(size: 20, weight: .semibold)).lineLimit(1)
                    .minimumScaleFactor(0.8).monospacedDigit()
                Spacer(minLength: 0)
                if period.span != .all {
                    arrow(-1)
                    Button("今天") { period = AgendaPeriod(span: period.span) }
                        .help("回到今天所在的时间范围")
                    arrow(1)
                }
                Button(action: openPopover) {
                    Image(systemName: "menubar.rectangle").frame(width: 18, height: 18)
                }.accessibilityLabel("菜单栏日程").help("打开菜单栏日程")
            }
            HStack(spacing: 8) {
                LiquidSegments(title: "时间跨度", values: AgendaSpan.allCases,
                    selection: Binding(get: { period.span }, set: {
                        period.zoom($0, now: now, calendar: calendar)
                    }), text: { $0.rawValue }).frame(maxWidth: 272)
                Spacer(minLength: 0)
                if period.selected != nil {
                    Button("取消选日") { period.selected = nil }.buttonStyle(.link)
                } else {
                    AgendaProgress(results: results).fixedSize()
                }
            }
            if let first = results.days.first {
                let start = period.span == .month ? 1 : calendar.component(.weekday, from: first) - 1
                let month = period.span == .month
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 2) {
                    ForEach(0..<7, id: \.self) { i in
                        let weekday = (start + i) % 7
                        Text(["日","一","二","三","四","五","六"][weekday])
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            .frame(height: 16).accessibilityHidden(true)
                    }
                    ForEach(0..<leading, id: \.self) { _ in Color.clear.frame(height: 1) }
                    ForEach(results.days, id: \.self) { day in
                        dayButton(day, compact: month)
                    }
                }
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 10)
        .animation(reduced || appearance.minimal ? nil : .spring(response: 0.30, dampingFraction: 0.80), value: period.selected)
    }

    private func dayButton(_ date: Date, compact: Bool) -> some View {
        let today = calendar.isDate(date, inSameDayAs: now)
        let selected = period.selected == date
        let count = results.counts[date] ?? 0
        let day = calendar.component(.day, from: date)
        let crossesMonth = day == 1 && date != results.days.first
        let label = crossesMonth ? "\(calendar.component(.month, from: date))月1日" : "\(day)"
        let fullDate = date.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "zh_CN")))
        return Button {
            // Keep an explicitly chosen day visible across midnight.
            if period.anchor == nil, !selected { period.anchor = calendar.startOfDay(for: now) }
            period.selected = selected ? nil : date
        } label: {
            VStack(spacing: 2) {
                Text(label).font(.system(size: crossesMonth ? 11 : 13, weight: today || selected ? .bold : .regular))
                    .monospacedDigit().lineLimit(1)
                    .foregroundStyle(today || selected ? Color.accentColor : Color.primary)
                    .underline(today)
                HStack(spacing: 2) {
                    ForEach(0..<min(count, 3), id: \.self) { _ in
                        Circle().fill(Color.accentColor).frame(width: 4, height: 4)
                    }
                }.frame(height: 4)
            }
            .frame(maxWidth: .infinity).frame(height: compact ? 27 : 34)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(0.18))
                        .strokeBorder(Color.accentColor.opacity(0.7))
                        .matchedGeometryEffect(id: "selectedDay", in: selectionMotion)
                } else if today {
                    RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.opacity(0.075))
                }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("\(today ? "今天，" : "")\(fullDate)，\(count) 项日程")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help("\(fullDate) · \(count) 项日程")
    }
}

struct ReminderEdit {
    let original: AgendaItem
    var title: String
    var by: String
    var scheduled: Bool
    var allDay: Bool
    var date: Date

    init(_ item: AgendaItem) {
        original = item
        title = item.rawTitle
        by = item.by
        scheduled = item.due != nil
        allDay = item.allDay || !scheduled
        let now = Date()
        date = item.due ?? Calendar.current.dateInterval(of: .hour, for: now)?.end ?? now
    }
    mutating func setDay(_ day: Date) {
        let cal = Calendar.current
        let clock = cal.dateComponents([.hour, .minute], from: date)
        date = cal.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: day) ?? day
        if !scheduled { allDay = false }
        scheduled = true
    }
    mutating func setClock(_ value: Date) {
        date = value
        scheduled = true
        allDay = false
    }
    var notes: String {
        let person = by.trimmingCharacters(in: .whitespacesAndNewlines)
        guard person != original.by else { return original.rawNotes }
        if person.isEmpty { return original.details }
        return "安排人：" + person + (original.details.isEmpty ? "" : "\n\n" + original.details)
    }
    var components: DateComponents? {
        guard scheduled else { return nil }
        if original.allDay == allDay && date == original.due { return original.originalDate }
        var calendar = Calendar(identifier: .gregorian)
        let zone = allDay ? nil : original.originalDate?.timeZone
        calendar.timeZone = zone ?? .current
        var parts = calendar.dateComponents(allDay ? [.year,.month,.day] : [.year,.month,.day,.hour,.minute], from: date)
        parts.calendar = calendar
        parts.timeZone = zone
        return parts
    }
}
