import Foundation

/// Converters from decoded Newton soup entries to common formats.
/// Field names follow the entries observed on a real eMate 300 (Names, Calendar, To Do List soups).
public enum Exporters {
    /// Newton time = minutes since 1904-01-01 00:00 (Newton documentation); no time zone is stored.
    public static func date(fromNewtonMinutes m: Int) -> Date { Date(timeIntervalSince1970: Double(m) * 60 - 2_082_844_800) }

    private static var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private static func stamp(_ d: Date, dateOnly: Bool = false) -> String {
        let c = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        let day = String(format: "%04d%02d%02d", c.year!, c.month!, c.day!)
        return dateOnly ? day : day + String(format: "T%02d%02d%02d", c.hour!, c.minute!, c.second!)
    }

    public static func text(_ v: NSOFValue?) -> String? {
        guard let v = v else { return nil }
        guard let s = v.textValue else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
    public static func int(_ v: NSOFValue?) -> Int? { if case .int(let i)? = v { return i }; return nil }
    public static func items(_ v: NSOFValue?) -> [NSOFValue] { if case .array(let a, _)? = v { return a }; return [] }

    // MARK: vCard 3.0

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\r\n", with: "\\n").replacingOccurrences(of: "\n", with: "\\n")
    }

    public static func vCards(_ entries: [NSOFValue]) -> String {
        var out = ""
        for e in entries {
            let cls = text(e["class"]) ?? ""
            guard ["person", "company", "owner", "worksite"].contains(cls) else { continue }
            let first = text(e["name"]?["first"]) ?? "", last = text(e["name"]?["last"]) ?? ""
            let company = text(e["company"])
            let display = [first, last].filter { !$0.isEmpty }.joined(separator: " ")
            guard !display.isEmpty || company != nil else { continue }
            out += "BEGIN:VCARD\r\nVERSION:3.0\r\n"
            out += "N:\(esc(last));\(esc(first));;;\r\n"
            out += "FN:\(esc(display.isEmpty ? company! : display))\r\n"
            if let c = company { out += "ORG:\(esc(c))\r\n" }
            if let t = text(e["title"]) { out += "TITLE:\(esc(t))\r\n" }
            for p in items(e["phones"]) { if let n = text(p) { out += "TEL:\(esc(n))\r\n" } }
            if let m = text(e["email"]) { out += "EMAIL:\(esc(m))\r\n" }
            let street = [text(e["address"]), text(e["address2"])].compactMap { $0 }.joined(separator: "\n")
            if !street.isEmpty || text(e["city"]) != nil {
                out += "ADR:;;\(esc(street));\(esc(text(e["city"]) ?? ""));\(esc(text(e["region"]) ?? ""));\(esc(text(e["postal_code"]) ?? ""));\(esc(text(e["country"]) ?? ""))\r\n"
            }
            if let u = text(e["URL:ICVC:40Hz"]) { out += "URL:\(esc(u))\r\n" }
            if let b = int(e["bday"]), b > 0 { out += "BDAY:\(stamp(date(fromNewtonMinutes: b), dateOnly: true))\r\n" }
            if let n = text(e["notes"]) { out += "NOTE:\(esc(n))\r\n" }
            if let id = int(e["_uniqueID"]) { out += "UID:newton-names-\(id)\r\n" }
            if let m = int(e["_modTime"]) { out += "REV:\(stamp(date(fromNewtonMinutes: m)))Z\r\n" }
            out += "END:VCARD\r\n"
        }
        return out
    }

    // MARK: iCalendar

    public static func iCalendar(_ entries: [NSOFValue]) -> String {
        var out = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//NewtonBridge//EN\r\nCALSCALE:GREGORIAN\r\n"
        for e in entries {
            guard let start = int(e["mtgStartDate"]) else { continue }
            let s = date(fromNewtonMinutes: start)
            out += "BEGIN:VEVENT\r\nUID:newton-calendar-\(int(e["_uniqueID"]) ?? start)@newtonbridge\r\n"
            out += "DTSTAMP:\(stamp(date(fromNewtonMinutes: int(e["_modTime"]) ?? start)))\r\n"
            out += "DTSTART:\(stamp(s))\r\n"                       // floating local time (Newton stores no zone)
            if let d = int(e["mtgDuration"]), d > 0 { out += "DTEND:\(stamp(s.addingTimeInterval(Double(d) * 60)))\r\n" }
            out += "SUMMARY:\(esc(text(e["mtgText"]) ?? "(no title)"))\r\n"
            if let loc = text(e["mtgLocation"]?["company"]) ?? text(e["mtgLocation"]?["name"]?["first"]) { out += "LOCATION:\(esc(loc))\r\n" }
            if let a = int(e["mtgAlarm"]), a >= 0 { out += "BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Reminder\r\nTRIGGER:-PT\(a)M\r\nEND:VALARM\r\n" }
            out += "END:VEVENT\r\n"
        }
        return out + "END:VCALENDAR\r\n"
    }

    // MARK: Markdown (to-do lists)

    public static func todoMarkdown(_ entries: [NSOFValue]) -> String {
        var out = "# To Do List\n\n"
        for e in entries.sorted(by: { (int($0["Date"]) ?? 0) < (int($1["Date"]) ?? 0) }) {
            if let d = int(e["Date"]) {
                out += "## " + ISO8601DateFormatter().string(from: date(fromNewtonMinutes: d)).prefix(10) + "\n\n"
            }
            for t in items(e["topics"]) {
                let done: Bool = { if case .bool(true)? = t["mtgDone"] { return true }; return false }()
                let pr = int(t["mtgPriority"]).map { " (priority \($0))" } ?? ""
                out += "- [\(done ? "x" : " ")] \(text(t["text"]) ?? "")\(pr)\n"
            }
            out += "\n"
        }
        return out
    }

    // MARK: Markdown (notes)

    public static func notesMarkdown(_ entries: [NSOFValue]) -> String {
        var out = "# Notes\n\n"
        for e in entries {
            guard let n = NewtonNote(e) else { continue }
            out += "## \(n.title.isEmpty ? "(untitled)" : n.title)\n\n"
            if let m = n.modified { out += "_Modified: \(stamp(m)) (as stored by the Newton)_\n\n" }
            if !n.body.isEmpty { out += n.body + "\n\n" }
            if n.inkItems > 0 { out += "_\(n.inkItems) drawing/ink item(s) not exported._\n\n" }
        }
        return out
    }

    // MARK: CSV (contacts)

    public static func contactsCSV(_ entries: [NSOFValue]) -> String {
        func q(_ s: String?) -> String { "\"" + (s ?? "").replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var out = "class,first,last,company,phones,email,address,city,region,postal_code,country\n"
        for e in entries {
            let phones = items(e["phones"]).compactMap { text($0) }.joined(separator: " | ")
            let row = [text(e["class"]), text(e["name"]?["first"]), text(e["name"]?["last"]), text(e["company"]), phones,
                       text(e["email"]), text(e["address"]), text(e["city"]), text(e["region"]), text(e["postal_code"]), text(e["country"])]
            out += row.map(q).joined(separator: ",") + "\n"
        }
        return out
    }

    public static func json(_ entries: [NSOFValue]) throws -> Data {
        try JSONSerialization.data(withJSONObject: entries.map { $0.jsonObject }, options: [.prettyPrinted, .sortedKeys])
    }
}
