import Foundation

/// WRITES to the Newton: adds ONE new entry (a plain-text note or a contact) to a soup of the internal store. It never changes or deletes entries.
/// Command codes (`adde` → `adid`) as defined in Newton Research's DockProtocol.h; the code here is written independently.
/// The note frame follows typed notes read back from a real Newton (class/viewStationery `paperroll`, one `para`).
public final class EntryWriter {
    public enum Event: Equatable { case sending, added(id: Int), failed(String) }
    private enum Phase { case idle, stores, store, soup, adding, done }
    public static let maxCharacters = 4000

    private let entry: NSOFValue
    private let soup: String
    private var phase: Phase = .idle

    /// `now` is stored as local wall-clock minutes since 1904, as the Newton does.
    public init?(text: String, now: Date = Date(), timeZone: TimeZone = .current) {
        guard let clean = Self.clean(text) else { return nil }
        let minutes = (Int(now.timeIntervalSince1970) + timeZone.secondsFromGMT(for: now) + 2_082_844_800) / 60
        entry = Self.entry(text: clean, minutes: minutes)
        soup = "Notes"
    }

    /// The frame of a new note, or nil if the text is empty or too long.
    public static func note(text: String, now: Date = Date(), timeZone: TimeZone = .current) -> NSOFValue? {
        clean(text).map { entry(text: $0, minutes: (Int(now.timeIntervalSince1970) + timeZone.secondsFromGMT(for: now) + 2_082_844_800) / 60) }
    }
    public static func contactFrame(_ c: VCardContact) -> NSOFValue { contactEntry(c) }

    /// A new entry of any of the kinds above.
    public init(newEntry: NSOFValue, soup: String) { entry = newEntry; self.soup = soup }

    public init(contact: VCardContact) { entry = Self.contactEntry(contact); soup = "Names" }

    static func contactEntry(_ c: VCardContact) -> NSOFValue {
        func clean(_ s: String) -> String { String(s.replacingOccurrences(of: "\n", with: " ").prefix(200)) }
        func text(_ s: String) -> NSOFValue { s.isEmpty ? .null : .string(clean(s)) }
        /// A string object of a special class (UTF-16BE, NUL-terminated), as the Newton stores phone numbers.
        func tagged(_ s: String, _ cls: String) -> NSOFValue {
            .binary(Data((Array(clean(s).utf16) + [0]).flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }), classSymbol: cls)
        }
        return .frame([
            ("class", .symbol("person")), ("cardType", .int(1)), ("version", .int(2)),
            ("name", .frame([("class", .symbol("person")), ("first", text(c.first)), ("last", text(c.last))])),
            ("sorton", tagged(c.last.isEmpty ? c.first : c.last, "name")),
            ("company", text(c.company)), ("title", text(c.title)),
            ("address", text(c.street)), ("city", text(c.city)), ("region", text(c.region)),
            ("postal_code", text(c.postalCode)), ("country", text(c.country)),
            ("phones", .array(c.phones.prefix(8).map { tagged($0.number, $0.kind) }, classSymbol: nil)),
            ("email", c.email.isEmpty ? .null : tagged(c.email, "string.email"))])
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
            for u in soup.utf16 { name.append(UInt8(u >> 8)); name.append(UInt8(u & 0xff)) }
            name.append(contentsOf: [0, 0])
            return ([DockPacket(command: .setCurrentSoup, payload: name)], [])
        case (.soup, .result):
            guard p.payload.count >= 4, code(p) == 0 else { return stop("Could not open \(soup) (error \(code(p))). Nothing was added.") }
            phase = .adding
            return ([DockPacket(command: .addEntry, payload: NSOFEncoder.encode(entry))], [.sending])
        case (.adding, .addedID):
            guard p.payload.count >= 4 else { return stop("Unreadable answer: check \(soup) on the Newton.") }
            phase = .done
            return ([DockPacket(command: .operationDone)], [.added(id: Int(code(p)))])
        case (.adding, .result):
            return stop("The Newton did not add the entry (error \(code(p))).")
        default:
            return ([], [])
        }
    }
}
