import Foundation

/// Pure, local parsing. Relative weeks always start on Monday, independent of locale.
struct AgendaParser {
    var title = "", by = "", details = ""
    var due: Date
    var hint = ""

    private static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let s = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: s.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : s.substring(with: r)
            }
        }
    }
    private static func number(_ s: String) -> Int? {
        if let n = Int(s) { return n }
        let digits = Array("零一二三四五六七八九")
        var n = 0
        for c in s {
            if c == "十" { n = max(1, n) * 10 }
            else if c == "两" { n += 2 }
            else if let v = digits.firstIndex(of: c) { n += v }
            else { return nil }
        }
        return s.isEmpty ? nil : n
    }
    init(_ input: String, now: Date = Date(), zone: TimeZone = .current) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let today = cal.startOfDay(for: now)
        due = today
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,。；;：:、"))
        func clean(_ s: String) -> String { s.trimmingCharacters(in: trim) }
        var body = "", dateField = ""
        let labels = #"(?m)(?:^|[，,；;。\s])\s*(工作标题|任务标题|标题|安排人|指派人|布置人|工作内容|任务内容|内容|交付时间|交付日期|截止时间|截止日期|时间|日期)\s*(?:[:：是为]\s*|[ \t]+)"#
        var rest = input[...]
        var key = ""
        func capture(_ part: Substring, _ key: String) -> String {
            let v = clean(String(part))
            switch key {
            case "工作标题","任务标题","标题": title = v
            case "安排人","指派人","布置人":
                let fields = v.split(maxSplits: 1) { "，,。；;\n".contains($0) }
                by = String(fields.first ?? "")
                if fields.count == 2 { return "，" + fields[1] }
            case "工作内容","任务内容","内容": details = v
            case "": return v
            default: dateField = v
            }
            return ""
        }
        for m in Self.matches(labels, input) {
            guard let r = rest.range(of: m[0]) else { continue }
            body += capture(rest[..<r.lowerBound], key)
            key = m[1]
            rest = rest[r.upperBound...]
        }
        body += capture(rest, key)
        body = clean(body)
        let datePattern = #"大后天|后天|明天|今天|今日|明日|明早|明晚|今晚|今早|(?:下下|下个|下|本|这)?(?:周|星期|礼拜)[一二三四五六日天1-7]|(?<![0-9])(?:[0-9]{4}[年/-])?[0-9]{1,2}[月/-][0-9]{1,2}[日号]?(?![0-9])"#
        let clockPattern = #"(?<![0-9])(?:(凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|夜里|早|晚)\s*)?([0-9]{1,2}|[零一二两三四五六七八九十]{1,3})(?:[:：]([0-9]{1,2})|[点时](半|一刻|三刻|[0-9]{1,2}|[一二三四五六七八九十]{1,3})?分?)(?![0-9])"#
        let explicit = !dateField.isEmpty
        let inferFromFields = !explicit && body.isEmpty
        var text = explicit ? dateField : (inferFromFields ? title + " " + details : body)
        var day = today
        let dates = Self.matches(datePattern, text)
        let picked = dates.last
        var invalid = false
        var period = ""
        if let token = picked?.first {
            let relative = ["今天":0,"今日":0,"今早":0,"今晚":0,"明天":1,"明日":1,"明早":1,"明晚":1,"后天":2,"大后天":3]
            var delta = 0
            if let d = relative[token] {
                delta = d
                if token.hasSuffix("晚") { period = "晚上" }
                if token.hasSuffix("早") { period = "早上" }
            } else if token.contains("周") || token.contains("星期") || token.contains("礼拜") {
                let weekday = (cal.component(.weekday, from: today) + 5) % 7
                let target = (Self.number(String(token.suffix(1))) ?? 7) - 1
                delta = target - weekday
                if token.hasPrefix("下") { delta += token.hasPrefix("下下") ? 14 : 7 }
                else if delta < 0 && !token.hasPrefix("本") && !token.hasPrefix("这") { delta += 7 }
            } else {
                let parts = token.split { !$0.isNumber }.compactMap { Int($0) }
                if parts.count >= 2 {
                    let y = parts.count == 3 ? parts[0] : cal.component(.year, from: now)
                    let md = parts.suffix(2)
                    let components = DateComponents(year: y, month: md.first, day: md.last)
                    if components.isValidDate(in: cal), let d = cal.date(from: components) { day = d }
                    else { invalid = true }
                }
            }
            if delta != 0 { day = cal.date(byAdding: .day, value: delta, to: today) ?? today }
            if let r = text.range(of: token, options: .backwards) { text.removeSubrange(r) }
        }
        let clocks = Self.matches(clockPattern, text)
        var hour: Int?, minute = 0
        if let m = clocks.last {
            if !m[1].isEmpty { period = m[1] }
            hour = Self.number(m[2])
            minute = ["半":30,"一刻":15,"三刻":45][m[4]] ?? Self.number(m[3]+m[4]) ?? 0
            if let r = text.range(of: m[0], options: .backwards) { text.removeSubrange(r) }
        } else if let p = Self.matches("凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|夜里",text).last?.first {
            period = p
            if let r = text.range(of: p, options: .backwards) { text.removeSubrange(r) }
        }
        if let h = hour {
            if ["下午","傍晚","晚上","夜里"].contains(period) && h < 12 || period == "中午" && (1...5).contains(h) { hour = h+12 }
            if (period == "凌晨" || period == "上午") && h == 12 { hour = 0 }
        } else {
            hour = ["凌晨":1,"清晨":7,"早上":9,"上午":9,"中午":12,"下午":15,"傍晚":18,"晚上":20,"夜里":22][period]
        }
        let h = hour ?? 18
        if (0...23).contains(h), (0...59).contains(minute),
           let date = cal.date(bySettingHour: h, minute: minute, second: 0, of: day), cal.isDate(date, inSameDayAs: day) {
            due = date
        } else { invalid = true; due = day }
        if hour == nil && day == today && due < now { due = cal.date(bySettingHour: 23, minute: 59, second: 0, of: today) ?? now }
        if invalid || (!dateField.isEmpty && dates.isEmpty && hour == nil) { hint = "时间无法识别，请手动确认交付时间" }
        else if dates.count > 1 || clocks.count > 1 { hint = "有多个时间，已取最后一项，请核对" }
        else if dates.isEmpty { hint = "未指定日期，按今天交付" }
        if !explicit && !inferFromFields { body = clean(text) }
        if by.isEmpty, let m = Self.matches(#"(?:^|[，,；;\s])(?:由)?([\p{Han}A-Za-z·]{1,8}?)安排的?$"#, body).first, m[0] != body {
            by = m[1]
            body = clean(String(body.dropLast(m[0].count)))
        }
        body = body.replacingOccurrences(of: #"^(?:请于|请在|请|由|最晚|务必|之前|以前|前|截止到|截至|截止|交付时间是|交付时间为|[，,：:\s])+"#, with: "", options: .regularExpression)
        if by.isEmpty {
            let who = #"^([\p{Han}A-Za-z·]{1,10}?)\s*(?:说让我|说要我|通知我|让我在|给我安排了|给我安排|安排我|安排了|安排|让我|要求我|要求|交代我|交代|布置了|布置|指派我|指派|叫我|请我)[，,：:\s]*"#
            if let m = Self.matches(who, body).first {
                by = clean(m[1])
                body = clean(String(body.dropFirst(m[0].count)))
            } else if let m = Self.matches(#"(?:^|[，,；;\s])(?:安排人|指派人|布置人)[：:为是\s]*([\p{Han}A-Za-z·]{1,10})"#,body).first {
                by = m[1]
                body = clean(body.replacingOccurrences(of: m[0], with: ""))
            }
        }
        body = body.replacingOccurrences(of: #"^(?:在|于)(?:之前|前)"#, with: "", options: .regularExpression)
        body = clean(body.replacingOccurrences(of: #"^(?:请于|请在|最晚|之前|以前|前|务必|[，,：:\s])+|(?:[，,\s]*(?:截止|之前|以前|交付时间|交付日期|提交时间|交付|提交))$"#, with: "", options: .regularExpression))
        if !dates.isEmpty || !clocks.isEmpty {
            body = clean(body.replacingOccurrences(of: #"^(?:在|于)(?=之前|前|[，,\s])|(?:，|,)?(?:最晚|请)?(?:于|在)?(?:前|之前)?(?:完成|交付|提交|截止|交)$"#, with: "", options: .regularExpression))
        }
        let clauses = body.split { "，,。；;\n".contains($0) }
        if title.isEmpty {
            let first = clean(String(clauses.first ?? ""))
            let source = first.isEmpty ? details : first
            title = String(source.prefix(32))
            if details.isEmpty { details = first.count > 32 ? body : clean(String(body.dropFirst(first.count))) }
        } else if details.isEmpty { details = body }
    }
}
