import Foundation

/// A document from the `NewtWorks` soup. Databases are stored as plain objects and can be shown; the text of papers and
/// the cells of spreadsheets are compressed large binaries, which are not decoded.
public struct NewtWorksDocument {
    public enum Kind: String { case database = "Database", paper = "Paper", drawing = "Drawing", other = "Other (not decoded)" }
    public var id = 0
    public let title: String
    public let kind: Kind
    public let className: String
    public let modified: Date?
    /// Database column names and rows; empty for other kinds.
    public let columns: [String]
    public let rows: [[String]]

    public init?(_ v: NSOFValue) {
        guard case .frame = v else { return nil }
        className = v["class"]?.textValue ?? ""
        title = v["title"]?.textValue ?? "Untitled"
        modified = Exporters.int(v["_modTime"]).map { Exporters.date(fromNewtonMinutes: $0) }
        switch className {
        case let c where c.hasPrefix("DB:"): kind = .database
        case "paper": kind = .paper
        case "drawPaper": kind = .drawing
        default: kind = .other
        }
        let fields = kind == .database ? v["fields"].map(Exporters.items) ?? [] : []
        columns = fields.map { $0["name"]?.textValue ?? "?" }
        let types = fields.map { $0["type"]?.textValue ?? "" }
        rows = kind != .database ? [] : (v["records"].map(Exporters.items) ?? []).map { record in
            (record["fields"].map(Exporters.items) ?? []).enumerated().map { i, value in
                Self.text(value, type: i < types.count ? types[i] : "")
            }
        }
    }

    static func text(_ v: NSOFValue, type: String) -> String {
        if type == "date", let m = Exporters.int(v) {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
            return f.string(from: Exporters.date(fromNewtonMinutes: m))
        }
        switch v {
        case .null: return ""
        case .int(let n): return String(n)
        case .bool(let b): return b ? "true" : "false"
        case .array(let a, _): return a.map { text($0, type: "") }.joined(separator: ", ")
        case .binary(let d, let cls) where d.count == 8 && (cls ?? "").lowercased() == "real":
            let x = Double(bitPattern: d.reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
            return x == x.rounded() && abs(x) < 1e15 ? String(Int(x)) : String(x)
        default: return v.textValue ?? "(not decoded)"
        }
    }

    public var csv: String {
        func quote(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return ([columns] + rows).map { $0.map(quote).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }
}
