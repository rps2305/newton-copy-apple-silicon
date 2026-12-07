import Foundation

/// Typed views on decoded soup entries. The original NSOF value is always kept (`raw`).
public struct Contact: Identifiable, Equatable {
    public var id: Int
    public var kind: String
    public var firstName: String, lastName: String, company: String
    public var phones: [String]
    public var email: String?
    public var address: String?, city: String?, region: String?, postalCode: String?, country: String?
    public var birthday: Date?
    public var notes: String?
    public var raw: NSOFValue

    public var displayName: String {
        let n = [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
        return n.isEmpty ? (company.isEmpty ? "(unnamed)" : company) : n
    }

    public init?(_ v: NSOFValue) {
        guard let kind = Exporters.text(v["class"]), ["person", "company", "owner", "worksite"].contains(kind) else { return nil }
        self.kind = kind
        id = Exporters.int(v["_uniqueID"]) ?? 0
        firstName = Exporters.text(v["name"]?["first"]) ?? ""
        lastName = Exporters.text(v["name"]?["last"]) ?? ""
        company = Exporters.text(v["company"]) ?? ""
        phones = Exporters.items(v["phones"]).compactMap { Exporters.text($0) }
        email = Exporters.text(v["email"])
        address = Exporters.text(v["address"]); city = Exporters.text(v["city"]); region = Exporters.text(v["region"])
        postalCode = Exporters.text(v["postal_code"]); country = Exporters.text(v["country"])
        birthday = Exporters.int(v["bday"]).flatMap { $0 > 0 ? Exporters.date(fromNewtonMinutes: $0) : nil }
        notes = Exporters.text(v["notes"])
        raw = v
    }
    public static func == (a: Contact, b: Contact) -> Bool { a.id == b.id && a.raw == b.raw }
}

public struct CalendarItem: Identifiable, Equatable {
    public var id: Int
    public var title: String
    public var start: Date
    public var durationMinutes: Int
    public var location: String?
    public var raw: NSOFValue

    public init?(_ v: NSOFValue) {
        guard let start = Exporters.int(v["mtgStartDate"]) else { return nil }
        id = Exporters.int(v["_uniqueID"]) ?? start
        title = Exporters.text(v["mtgText"]) ?? "(no title)"
        self.start = Exporters.date(fromNewtonMinutes: start)
        durationMinutes = Exporters.int(v["mtgDuration"]) ?? 0
        location = Exporters.text(v["mtgLocation"]?["company"])
        raw = v
    }
    public var end: Date { start.addingTimeInterval(Double(durationMinutes) * 60) }
    public static func == (a: CalendarItem, b: CalendarItem) -> Bool { a.id == b.id && a.raw == b.raw }
}

public struct TodoItem: Identifiable, Equatable {
    public var id: String
    public var text: String
    public var priority: Int
    public var done: Bool
    public var date: Date?

    public static func items(from v: NSOFValue) -> [TodoItem] {
        guard Exporters.text(v["class"]) == "todo" else { return [] }
        let date = Exporters.int(v["Date"]).map { Exporters.date(fromNewtonMinutes: $0) }
        let entryID = Exporters.int(v["_uniqueID"]) ?? 0
        return Exporters.items(v["topics"]).enumerated().map { i, t in
            var done = false
            if case .bool(true)? = t["mtgDone"] { done = true }
            return TodoItem(id: "\(entryID)-\(i)", text: Exporters.text(t["text"]) ?? "", priority: Exporters.int(t["mtgPriority"]) ?? 0, done: done, date: date)
        }
    }
}

public struct StoreInfo: Identifiable, Equatable {
    public var id: String { name }
    public var name: String, kind: String
    public var totalSize: Int, usedSize: Int
    public init?(_ v: NSOFValue) {
        guard let n = Exporters.text(v["name"]) else { return nil }
        name = n
        kind = Exporters.text(v["kind"]) ?? ""
        totalSize = Exporters.int(v["TotalSize"]) ?? 0
        usedSize = Exporters.int(v["UsedSize"]) ?? 0
    }
}

/// A polygon/ellipse-style shape from a note ("poly" item). The "points" binary was decoded from observation on a real
/// eMate/MessagePad: big-endian Int16 values = [format(=1), count, then count × (y, x)] relative to viewBounds.
/// Checked against the bounds (width/height match the point extents); other formats are rejected rather than guessed.
public struct NoteShape: Equatable {
    public var left: Int, top: Int, right: Int, bottom: Int
    public var points: [(x: Int, y: Int)]
    public static func == (a: NoteShape, b: NoteShape) -> Bool {
        a.left == b.left && a.top == b.top && a.right == b.right && a.bottom == b.bottom && a.points.elementsEqual(b.points) { $0 == $1 }
    }

    public init?(_ item: NSOFValue) {
        guard case .binary(let d, _)? = item["points"], d.count >= 4, let vb = item["viewBounds"],
              let l = Exporters.int(vb["left"]), let t = Exporters.int(vb["top"]),
              let r = Exporters.int(vb["right"]), let b = Exporters.int(vb["bottom"]) else { return nil }
        let w = [UInt8](d)
        func i16(_ o: Int) -> Int { Int(Int16(bitPattern: UInt16(w[o]) << 8 | UInt16(w[o + 1]))) }
        guard i16(0) == 1 else { return nil }
        let n = i16(2)
        guard n > 0, w.count == 4 + n * 4 else { return nil }
        left = l; top = t; right = r; bottom = b
        points = (0..<n).map { (x: i16(4 + $0 * 4 + 2), y: i16(4 + $0 * 4)) }
    }
}

/// One line of an outline note. `done` is nil for plain lines and false/true for checklist lines
/// (the Newton stores "mtgDone": nil = unchecked box, true = checked box; the key is absent on plain lines).
public struct NoteLine: Equatable {
    public var text: String
    public var level: Int
    public var done: Bool?
}

/// A Notes-soup entry ("paperroll"): a title plus text paragraphs. Ink/sketch/shape items are not decoded.
public struct NewtonNote: Identifiable, Equatable {
    public var id: Int
    public var title: String
    public var paragraphs: [String]
    public var created: Date?
    public var modified: Date?
    public var inkItems: Int
    public var shapes: [NoteShape]
    public var lines: [NoteLine]
    public var raw: NSOFValue

    public var body: String { paragraphs.joined(separator: "\n") }
    public var checklistItems: [NoteLine] { lines.filter { $0.done != nil } }
    public var hasChecklist: Bool { !checklistItems.isEmpty }
    /// Title, else the first text line, else "(drawing)".
    public var displayTitle: String {
        if !title.isEmpty { return title }
        let first = paragraphs.first?.split(separator: "\n").first.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "- []x ")) } ?? ""
        return first.isEmpty ? "(drawing)" : String(first.prefix(40))
    }

    public init?(_ v: NSOFValue) {
        guard Exporters.text(v["class"]) == "paperroll" || v["data"] != nil || v["topics"] != nil else { return nil }
        id = Exporters.int(v["_uniqueID"]) ?? 0
        title = Exporters.text(v["title"]) ?? ""
        var paras: [String] = [], ink = 0
        var shp: [NoteShape] = []
        var lns: [NoteLine] = []
        for item in Exporters.items(v["data"]) {
            if let t = item["text"]?.textValue {
                let cleaned = t.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                paras.append(cleaned.trimmingCharacters(in: .whitespacesAndNewlines))
            } else if let sh = NoteShape(item) { shp.append(sh) }
            else { ink += 1 }
        }
        // Outline notes keep their lines in "topics" (text + indent level + optional checkbox state).
        for t in Exporters.items(v["topics"]) {
            guard let line = t["text"]?.textValue?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty else { continue }
            let level = max((Exporters.int(t["level"]) ?? 1) - 1, 0)
            var done: Bool?
            if let m = t["mtgDone"] { if case .bool(true) = m { done = true } else { done = false } }
            lns.append(NoteLine(text: line, level: level, done: done))
            paras.append(String(repeating: "  ", count: level) + "- " + (done.map { $0 ? "[x] " : "[ ] " } ?? "") + line)
        }
        paragraphs = paras.filter { !$0.isEmpty }
        inkItems = ink
        shapes = shp
        lines = lns
        created = Exporters.int(v["timestamp"]).map { Exporters.date(fromNewtonMinutes: $0) }
        modified = Exporters.int(v["_modTime"]).map { Exporters.date(fromNewtonMinutes: $0) }
        raw = v
    }
}
