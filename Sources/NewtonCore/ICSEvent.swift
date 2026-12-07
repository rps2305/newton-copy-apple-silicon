import Foundation

/// One non-repeating, timed event from an iCalendar file.
public struct ICSEvent: Equatable {
    public let title: String
    public let startMinutes, duration: Int

    /// Repeating and all-day events are left out. Times with `Z` are converted to `timeZone`; others are taken as written.
    public static func parse(_ text: String, timeZone: TimeZone = .current) -> [ICSEvent] {
        var lines: [String] = []
        for l in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if let f = l.first, f == " " || f == "\t", !lines.isEmpty { lines[lines.count - 1] += l.dropFirst() } else { lines.append(l) }
        }
        func minutes(_ v: String) -> Int? {
            let utc = v.hasSuffix("Z")
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyyMMdd'T'HHmmss"
            guard let d = f.date(from: utc ? String(v.dropLast()) : v) else { return nil }
            return (Int(d.timeIntervalSince1970) + (utc ? timeZone.secondsFromGMT(for: d) : 0) + 2_082_844_800) / 60
        }
        var out: [ICSEvent] = [], title = "", start: Int?, end: Int?, repeats = false, inEvent = false, nested = 0
        for l in lines {
            if l == "BEGIN:VEVENT" { inEvent = true; title = ""; start = nil; end = nil; repeats = false; continue }
            guard inEvent, let c = l.firstIndex(of: ":") else { continue }
            let key = l[..<c].split(separator: ";").first.map(String.init) ?? "", v = String(l[l.index(after: c)...])
            if key == "BEGIN" { nested += 1; continue }
            if key == "END" && v != "VEVENT" { nested -= 1; continue }
            if nested > 0 { continue }
            switch key {
            case "SUMMARY": title = v.replacingOccurrences(of: "\\n", with: " ").replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";")
            case "DTSTART": start = minutes(v)
            case "DTEND": end = minutes(v)
            case "RRULE", "RDATE": repeats = true
            case "END":
                inEvent = false
                if !repeats, let s = start { out.append(ICSEvent(title: String(title.prefix(200)), startMinutes: s, duration: max(0, (end ?? s + 60) - s))) }
            default: break
            }
        }
        return out
    }
}
