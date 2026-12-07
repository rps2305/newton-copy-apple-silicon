import Foundation

/// WRITES to the Newton: changes ONE existing entry of the internal store, never deletes.
/// `rete` (fetch by id) → compare with what the app showed → `cent` (changed entry) → `rete` again to check.
/// Command codes as defined in Newton Research's DockProtocol.h; the code here is written independently.
public final class EntryChanger {
    public enum Event: Equatable { case sending, changed, failed(String) }
    private enum Phase { case idle, stores, store, soup, fetch, change, check, done }

    private let soup: String
    private let original: NSOFValue
    private let fields: [EditField]
    private let minutes: Int
    private var expected: NSOFValue = .null
    private var phase: Phase = .idle
    private let id: Int

    public init?(soup: String, original: NSOFValue, fields: [EditField], now: Date = Date(), timeZone: TimeZone = .current) {
        guard let id = Exporters.int(original["_uniqueID"]), EntryEdit.apply(fields, to: original, soup: soup) != nil else { return nil }
        self.id = id; self.soup = soup; self.original = original; self.fields = fields
        minutes = (Int(now.timeIntervalSince1970) + timeZone.secondsFromGMT(for: now) + 2_082_844_800) / 60
    }

    /// The entry as written; valid after `.changed`.
    public var written: NSOFValue { expected }

    public func start() -> [DockPacket] { phase = .stores; return [DockPacket(command: .getStoreNames)] }

    private func code(_ p: DockPacket) -> Int32 { Int32(bitPattern: p.payload.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) }
    private func stop(_ message: String) -> (send: [DockPacket], events: [Event]) {
        phase = .done
        return ([DockPacket(command: .operationDone)], [.failed(message)])
    }
    private var fetchPacket: DockPacket {
        let u = UInt32(truncatingIfNeeded: id)
        return DockPacket(command: .returnEntry, payload: Data([UInt8(u >> 24), UInt8(u >> 16 & 0xff), UInt8(u >> 8 & 0xff), UInt8(u & 0xff)]))
    }

    public func handle(_ p: DockPacket) -> (send: [DockPacket], events: [Event]) {
        switch (phase, p.command) {
        case (.stores, .storeNames):
            guard case .array(let stores, _)? = try? NSOFDecoder.decode(p.payload),
                  let s = stores.first(where: { $0["name"]?.textValue?.trimmingCharacters(in: .whitespaces) == "Internal" })
            else { return stop("The internal store was not found. Nothing was changed.") }
            phase = .store
            let frame = NSOFValue.frame([("name", s["name"] ?? .null), ("kind", s["kind"] ?? .null), ("signature", s["signature"] ?? .null)])
            return ([DockPacket(command: .setCurrentStore, payload: NSOFEncoder.encode(frame))], [])
        case (.store, .result):
            guard p.payload.count >= 4, code(p) == 0 else { return stop("Could not select the internal store. Nothing was changed.") }
            phase = .soup
            var name = Data()
            for u in soup.utf16 { name.append(UInt8(u >> 8)); name.append(UInt8(u & 0xff)) }
            name.append(contentsOf: [0, 0])
            return ([DockPacket(command: .setCurrentSoup, payload: name)], [])
        case (.soup, .result):
            guard p.payload.count >= 4, code(p) == 0 else { return stop("Could not open \(soup). Nothing was changed.") }
            phase = .fetch
            return ([fetchPacket], [])
        case (.fetch, .entry):
            guard NSOFDecoder.canRewrite(p.payload), let now = try? NSOFDecoder.decode(p.payload) else {
                return stop("This entry holds data the app cannot write back faithfully. Nothing was changed.")
            }
            guard now == original else { return stop("The entry on the Newton differs from the one shown (changed there, or it is on the card). Read again. Nothing was changed.") }
            guard var new = EntryEdit.apply(fields, to: now, soup: soup) else { return stop("Nothing to change.") }
            new = EntryEdit.set(new, [.slot("_modTime")][...], .int(minutes))
            expected = new
            phase = .change
            return ([DockPacket(command: .changedEntry, payload: NSOFEncoder.encode(new))], [.sending])
        case (.change, .result):
            guard p.payload.count >= 4, code(p) == 0 else { return stop("The Newton did not accept the change (error \(code(p))).") }
            phase = .check
            return ([fetchPacket], [])
        case (.check, .entry):
            let strip = { (v: NSOFValue) in EntryEdit.set(v, [.slot("_modTime")][...], .null) }
            guard let got = try? NSOFDecoder.decode(p.payload), strip(got) == strip(expected) else {
                return stop("The change was sent, but the entry reads back differently. Check it on the Newton.")
            }
            expected = got; phase = .done
            return ([DockPacket(command: .operationDone)], [.changed])
        case (.fetch, .result): return stop("The entry was not found on the Newton. Nothing was changed.")
        case (.check, .result): return stop("The change was sent but could not be read back. Check it on the Newton.")
        default: return ([], [])
        }
    }
}
