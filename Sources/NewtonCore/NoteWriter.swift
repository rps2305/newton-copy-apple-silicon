import Foundation

/// WRITES to the Newton: adds ONE new plain-text note to the internal store's `Notes` soup. It never changes or deletes entries.
/// Command codes (`adde` → `adid`) as defined in Newton Research's DockProtocol.h; the code here is written independently.
/// The note frame follows typed notes read back from a real Newton (class/viewStationery `paperroll`, one `para`).
public final class NoteWriter {
    public enum Event: Equatable { case sending, added(id: Int), failed(String) }
    private enum Phase { case idle, stores, store, soup, adding, done }
    public static let maxCharacters = 4000

    private let entry: NSOFValue
    private var phase: Phase = .idle

    /// `now` is stored as local wall-clock minutes since 1904, as the Newton does.
    public init?(text: String, now: Date = Date(), timeZone: TimeZone = .current) {
        guard let clean = Self.clean(text) else { return nil }
        let minutes = (Int(now.timeIntervalSince1970) + timeZone.secondsFromGMT(for: now) + 2_082_844_800) / 60
        entry = Self.entry(text: clean, minutes: minutes)
    }

    /// Newton line ends are CR; other control characters are dropped. nil if nothing is left or the text is too long.
    public static func clean(_ text: String) -> String? {
        let t = text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
        let kept = String(String.UnicodeScalarView(t.unicodeScalars.filter { $0 == "\r" || $0 == "\t" || ($0.value >= 32 && $0.value != 127) }))
        let blank = kept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return blank || kept.utf16.count > maxCharacters ? nil : kept
    }

    static func entry(text: String, minutes: Int) -> NSOFValue {
        // Rough height: about 30 characters per line on the narrowest screen, 20 points per line.
        let lines = text.split(separator: "\r", omittingEmptySubsequences: false).reduce(0) { $0 + max(1, ($1.count + 29) / 30) }
        let height = lines * 20 + 10
        let para = NSOFValue.frame([
            ("viewStationery", .symbol("para")),
            ("text", .string(text)),
            ("viewBounds", .frame([("left", .int(8)), ("top", .int(4)), ("right", .int(300)), ("bottom", .int(4 + height))]))])
        return .frame([
            ("class", .symbol("paperroll")), ("viewStationery", .symbol("paperroll")),
            ("data", .array([para], classSymbol: nil)),
            ("height", .int(max(200, height + 20))), ("timestamp", .int(minutes))])
    }

    public func start() -> [DockPacket] { phase = .stores; return [DockPacket(command: .getStoreNames)] }

    private func code(_ p: DockPacket) -> Int32 {
        Int32(bitPattern: p.payload.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
    }
    private func stop(_ message: String) -> (send: [DockPacket], events: [Event]) {
        phase = .done
        return ([DockPacket(command: .operationDone)], [.failed(message)])
    }

    public func handle(_ p: DockPacket) -> (send: [DockPacket], events: [Event]) {
        switch (phase, p.command) {
        case (.stores, .storeNames):
            guard case .array(let stores, _)? = try? NSOFDecoder.decode(p.payload),
                  let s = stores.first(where: { $0["name"]?.textValue?.trimmingCharacters(in: .whitespaces) == "Internal" })
            else { return stop("The internal store was not found. Nothing was added.") }
            phase = .store
            let frame = NSOFValue.frame([("name", s["name"] ?? .null), ("kind", s["kind"] ?? .null), ("signature", s["signature"] ?? .null)])
            return ([DockPacket(command: .setCurrentStore, payload: NSOFEncoder.encode(frame))], [])
        case (.store, .result):
            guard p.payload.count >= 4, code(p) == 0 else { return stop("Could not select the internal store (error \(code(p))). Nothing was added.") }
            phase = .soup
            var name = Data()
            for u in "Notes".utf16 { name.append(UInt8(u >> 8)); name.append(UInt8(u & 0xff)) }
            name.append(contentsOf: [0, 0])
            return ([DockPacket(command: .setCurrentSoup, payload: name)], [])
        case (.soup, .result):
            guard p.payload.count >= 4, code(p) == 0 else { return stop("Could not open Notes (error \(code(p))). Nothing was added.") }
            phase = .adding
            return ([DockPacket(command: .addEntry, payload: NSOFEncoder.encode(entry))], [.sending])
        case (.adding, .addedID):
            guard p.payload.count >= 4 else { return stop("Unreadable answer: check Notes on the Newton.") }
            phase = .done
            return ([DockPacket(command: .operationDone)], [.added(id: Int(code(p)))])
        case (.adding, .result):
            return stop("The Newton did not add the note (error \(code(p))).")
        default:
            return ([], [])
        }
    }
}
