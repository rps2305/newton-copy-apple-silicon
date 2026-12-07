import Foundation

/// One contact read from a vCard (2.1/3.0/4.0), limited to the fields that are written to the Newton.
public struct VCardContact: Equatable {
    public var first = "", last = "", company = "", title = ""
    /// `kind` is a Newton phone class: phone, homePhone, workPhone, faxPhone or mobilePhone.
    public var phones: [Phone] = []
    public var email = "", street = "", city = "", region = "", postalCode = "", country = ""
    public struct Phone: Equatable { public let kind, number: String; public init(kind: String, number: String) { self.kind = kind; self.number = number } }
    public init() {}

    public var displayName: String {
        let n = [first, last].filter { !$0.isEmpty }.joined(separator: " ")
        return n.isEmpty ? company : n
    }

    /// Cards without a person's name are left out (company cards are not supported yet).
    public static func parse(_ text: String) -> [VCardContact] {
        var lines: [String] = []
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n") {
            if let f = line.first, f == " " || f == "\t", !lines.isEmpty { lines[lines.count - 1] += line.dropFirst() }
            else if lines.last?.hasSuffix("=") == true, lines.last!.uppercased().contains("QUOTED-PRINTABLE") { lines[lines.count - 1] = lines.last!.dropLast() + line }
            else { lines.append(line) }
        }
        var out: [VCardContact] = []
        var card: VCardContact?
        var fullName = ""
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let head = line[..<colon].split(separator: ";").map { $0.uppercased() }
            var value = String(line[line.index(after: colon)...])
            let key = head.first?.split(separator: ".").last.map(String.init) ?? ""   // drops groups like "item1."
            let params = head.dropFirst().joined(separator: ";")
            if key == "BEGIN" { card = VCardContact(); fullName = ""; continue }
            guard var c = card else { continue }
            if params.contains("QUOTED-PRINTABLE") { value = quotedPrintable(value) }
            let parts = fields(value)
            let whole = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            func part(_ i: Int) -> String { i < parts.count ? parts[i].trimmingCharacters(in: .whitespacesAndNewlines) : "" }
            switch key {
            case "N": c.last = part(0); c.first = part(1)
            case "FN": fullName = whole
            case "ORG": c.company = part(0)
            case "TITLE": c.title = whole
            case "TEL" where !whole.isEmpty:
                let kind = params.contains("FAX") ? "faxPhone" : params.contains("CELL") ? "mobilePhone"
                    : params.contains("WORK") ? "workPhone" : params.contains("HOME") ? "homePhone" : "phone"
                c.phones.append(Phone(kind: kind, number: value.hasPrefix("tel:") ? String(value.dropFirst(4)) : whole))
            case "EMAIL" where c.email.isEmpty: c.email = whole
            case "ADR" where c.street.isEmpty && c.city.isEmpty:
                c.street = part(2); c.city = part(3); c.region = part(4); c.postalCode = part(5); c.country = part(6)
            case "END":
                if c.first.isEmpty && c.last.isEmpty && !fullName.isEmpty && fullName != c.company {
                    let words = fullName.split(separator: " ")
                    c.last = String(words.last ?? ""); c.first = words.dropLast().joined(separator: " ")
                }
                if !c.first.isEmpty || !c.last.isEmpty { out.append(c) }
                card = nil; continue
            default: break
            }
            card = c
        }
        return out
    }

    /// Splits on unescaped semicolons and resolves \n \, \; \\.
    private static func fields(_ s: String) -> [String] {
        var out = [""], escaped = false
        for ch in s {
            if escaped { out[out.count - 1].append(ch == "n" || ch == "N" ? "\n" : ch); escaped = false }
            else if ch == "\\" { escaped = true }
            else if ch == ";" { out.append("") }
            else { out[out.count - 1].append(ch) }
        }
        return out
    }

    private static func quotedPrintable(_ s: String) -> String {
        var bytes: [UInt8] = []
        let u = Array(s.utf8)
        var i = 0
        while i < u.count {
            if u[i] == UInt8(ascii: "="), i + 2 < u.count, let b = UInt8(String(decoding: u[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) { bytes.append(b); i += 3 }
            else { bytes.append(u[i]); i += 1 }
        }
        return String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? s
    }
}
