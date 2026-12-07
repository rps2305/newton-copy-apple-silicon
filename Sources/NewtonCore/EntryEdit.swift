import Foundation

/// The parts of an entry that the app lets you change. Everything else in the frame is carried over untouched.
public struct EditField: Identifiable, Equatable {
    public enum Kind: Equatable { case text, multiline, yesNo, dateTime, minutes }
    public enum Step: Equatable, Hashable { case slot(String), index(Int) }
    public let path: [Step]
    public let label: String
    public let kind: Kind
    public var value: String
    public var id: String { path.map { "\($0)" }.joined(separator: "/") }
}

public enum EntryEdit {
    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd HH:mm"; f.isLenient = false
        return f
    }()
    public static func dateText(_ minutes: Int) -> String { stamp.string(from: Exporters.date(fromNewtonMinutes: minutes)) }
    public static func minutes(fromDateText s: String) -> Int? { stamp.date(from: s).map { (Int($0.timeIntervalSince1970) + 2_082_844_800) / 60 } }

    public static func fields(of e: NSOFValue, soup: String) -> [EditField] {
        var out: [EditField] = []
        func add(_ path: [EditField.Step], _ label: String, _ kind: EditField.Kind = .text) {
            let v = value(e, path)
            let shown: String
            switch kind {
            case .yesNo: shown = v == .bool(true) ? "yes" : "no"
            case .dateTime: shown = v.flatMap(Exporters.int).map(dateText) ?? ""
            case .minutes: shown = v.flatMap(Exporters.int).map(String.init) ?? "0"
            default: shown = (v?.textValue ?? "").replacingOccurrences(of: "\r", with: "\n")
            }
            out.append(EditField(path: path, label: label, kind: kind, value: shown))
        }
        let items = { (slot: String) in e[slot].map(Exporters.items) ?? [] }
        switch soup {
        case "Names" where ["person", "owner", "company"].contains(e["class"]?.textValue ?? ""):
            if e["name"] != nil { add([.slot("name"), .slot("first")], "First name"); add([.slot("name"), .slot("last")], "Last name") }
            for (slot, label) in [("company", "Company"), ("title", "Title"), ("address", "Street"), ("city", "City"), ("region", "Region"),
                                  ("postal_code", "Postal code"), ("country", "Country"), ("email", "E-mail")] where e[slot] != nil { add([.slot(slot)], label) }
            for i in items("phones").indices { add([.slot("phones"), .index(i)], "Phone \(i + 1)") }
        case "Calendar" where e["class"]?.textValue == "meeting" && e["repeatType"] == nil:
            add([.slot("mtgText")], "Title"); add([.slot("mtgStartDate")], "Start (yyyy-mm-dd hh:mm)", .dateTime); add([.slot("mtgDuration")], "Duration in minutes", .minutes)
        case "To Do List":
            for (i, t) in items("topics").enumerated() where t["text"]?.textValue != nil {
                add([.slot("topics"), .index(i), .slot("text")], "To-do \(i + 1)"); add([.slot("topics"), .index(i), .slot("mtgDone")], "Done", .yesNo)
            }
        case "Notes":
            for (i, p) in items("data").enumerated() where p["text"]?.textValue != nil && p["styles"] == nil {
                add([.slot("data"), .index(i), .slot("text")], "Text", .multiline)
            }
            for (i, t) in items("topics").enumerated() where t["text"]?.textValue != nil && t["styles"] == nil { add([.slot("topics"), .index(i), .slot("text")], "Line \(i + 1)") }
        default: break
        }
        return out
    }

    /// Applies the fields whose value differs from the entry. Returns nil if nothing changed or a date or number is unreadable.
    public static func apply(_ fields: [EditField], to entry: NSOFValue, soup: String) -> NSOFValue? {
        let before = Dictionary(uniqueKeysWithValues: self.fields(of: entry, soup: soup).map { ($0.id, $0) })
        var out = entry, changed = false
        for f in fields {
            guard let old = before[f.id], old.value != f.value else { continue }
            let new: NSOFValue
            switch f.kind {
            case .yesNo: new = f.value == "yes" ? .bool(true) : .null
            case .dateTime: guard let m = minutes(fromDateText: f.value) else { return nil }; new = .int(m)
            case .minutes: guard let n = Int(f.value), n >= 0, n < 100_000 else { return nil }; new = .int(n)
            default: new = string(f.value.replacingOccurrences(of: "\n", with: "\r"), like: value(entry, f.path))
            }
            out = set(out, f.path[...], new); changed = true
            // Names sorts on a copy of the last name.
            if f.path == [.slot("name"), .slot("last")], out["sorton"] != nil { out = set(out, [.slot("sorton")][...], string(f.value, like: out["sorton"])) }
        }
        return changed ? out : nil
    }

    /// Keeps the class of the string being replaced (phone type, e-mail, …).
    static func string(_ s: String, like old: NSOFValue?) -> NSOFValue {
        if case .binary(_, let cls?)? = old {
            return .binary(Data((Array(s.utf16) + [0]).flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }), classSymbol: cls)
        }
        return .string(s)
    }

    public static func value(_ v: NSOFValue, _ path: [EditField.Step]) -> NSOFValue? {
        path.reduce(Optional(v)) { cur, step in
            switch (cur, step) {
            case (let c?, .slot(let s)): return c[s]
            case (.array(let a, _)?, .index(let i)): return i < a.count ? a[i] : nil
            default: return nil
            }
        }
    }

    public static func set(_ v: NSOFValue, _ path: ArraySlice<EditField.Step>, _ new: NSOFValue) -> NSOFValue {
        guard let step = path.first else { return new }
        switch (v, step) {
        case (.frame(var slots), .slot(let s)):
            if let i = slots.firstIndex(where: { $0.key == s }) { slots[i].value = set(slots[i].value, path.dropFirst(), new) }
            else { slots.append((s, set(.null, path.dropFirst(), new))) }
            return .frame(slots)
        case (.array(var a, let c), .index(let i)) where i < a.count:
            a[i] = set(a[i], path.dropFirst(), new); return .array(a, classSymbol: c)
        default: return v
        }
    }

    // MARK: new entries

    public static func newEvent(title: String, startMinutes: Int, duration: Int) -> NSOFValue {
        .frame([("class", .symbol("meeting")), ("viewStationery", .symbol("meeting")), ("version", .int(2)),
                ("mtgText", .string(title)), ("mtgStartDate", .int(startMinutes)), ("mtgDuration", .int(duration)),
                ("mtgAlarm", .null), ("mtgIconType", .null), ("viewBounds", .null), ("NotesData", .null)])
    }

    public static func todoTopic(_ text: String, unique: Int = Int.random(in: 1...500_000_000)) -> NSOFValue {
        .frame([("text", .string(text)), ("mtgDone", .null), ("mtgPriority", .int(0)), ("source", .int(0)), ("unique", .int(unique)),
                ("viewBounds", .frame([("left", .int(43)), ("top", .int(5)), ("right", .int(300)), ("bottom", .int(29))]))])
    }
    public static func newTodoDay(_ text: String, dayMinutes: Int) -> NSOFValue {
        .frame([("class", .symbol("todo")), ("Date", .int(dayMinutes)), ("needsSort", .null), ("topics", .array([todoTopic(text)], classSymbol: nil))])
    }
}
