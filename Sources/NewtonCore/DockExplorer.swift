import Foundation

public enum ExplorerEvent {
    case stores([NSOFValue])
    case soups(store: String, names: NSOFValue)
    case soupStarted(String)
    case entry(NSOFValue, raw: Data)
    case entryUndecodable(raw: Data, reason: String)
    case finished
    case failed(String)
}

/// READ-ONLY dock operations: list stores/soups, or stream the entries of one soup.
/// Uses only: gsto, ssto, gets, ssou, snds (all queries) – never add/delete/empty commands.
public final class DockExplorer {
    public enum Goal { case listSoups, dumpSoups(store: String, soups: [String]) }
    private enum Phase { case idle, stores, selectingStore, soupNames, selectingSoup, entries, done }

    private let goal: Goal
    private var phase: Phase = .idle
    private var stores: [NSOFValue] = []
    private var index = 0
    private var soupIndex = 0

    /// When false (default) card slots are not selected while listing (see isCardSlot).
    public let includeCards: Bool
    public init(goal: Goal, includeCards: Bool = false) { self.goal = goal; self.includeCards = includeCards }

    public func start() -> [DockPacket] {
        phase = .stores
        return [DockPacket(command: .getStoreNames)]
    }

    private func storeName(_ v: NSOFValue) -> String {
        if case .string(let s)? = v["name"] { return s.trimmingCharacters(in: .whitespaces) }
        return ""
    }

    /// Card slots are not selected while listing: selecting an empty slot returned error -10021 and the
    /// Newton then dropped the link (observed on a real eMate 300); its store frame is also ~13 KB.
    private func isCardSlot(_ i: Int) -> Bool { !includeCards && storeName(stores[i]).lowercased().contains("card") }

    private func selectStore(_ i: Int) -> [DockPacket] {
        phase = .selectingStore
        // Echo the store frame (name, kind, signature) exactly as the Newton reported it.
        let s = stores[i]
        let frame = NSOFValue.frame([("name", s["name"] ?? .null), ("kind", s["kind"] ?? .null), ("signature", s["signature"] ?? .null)])
        return [DockPacket(command: .setCurrentStore, payload: NSOFEncoder.encode(frame))]
    }

    /// Returns packets to send and events to show.
    public func handle(_ p: DockPacket) -> (send: [DockPacket], events: [ExplorerEvent]) {
        switch (phase, p.command) {
        case (.stores, .storeNames):
            guard case .array(let items, _)? = try? NSOFDecoder.decode(p.payload) else { return ([], [.failed("cannot decode store list")]) }
            stores = items
            var events: [ExplorerEvent] = [.stores(items)]
            switch goal {
            case .listSoups:
                index = 0
                while index < stores.count && isCardSlot(index) {
                    events.append(.soups(store: storeName(stores[index]), names: .array([], classSymbol: nil))); index += 1
                }
                if index >= stores.count { phase = .done; events.append(.finished); return ([], events) }
                return (selectStore(index), events)
            case .dumpSoups(let store, _):
                guard let i = items.firstIndex(where: { storeName($0).lowercased() == store.lowercased() }) else {
                    phase = .done; events.append(.failed("store '\(store)' not found")); return ([], events)
                }
                index = i
                return (selectStore(i), events)
            }
        case (.selectingStore, .result):
            if !isOK(p), case .listSoups = goal {
                // A store that cannot be selected (e.g. an empty card slot) is skipped, not fatal.
                let name = storeName(stores[index])
                var events: [ExplorerEvent] = [.soups(store: name, names: .array([], classSymbol: nil))]
                if index + 1 < stores.count { index += 1; return (selectStore(index), events) }
                phase = .done; events.append(.finished); return ([], events)
            }
            guard isOK(p) else { return fail(p) }
            switch goal {
            case .listSoups:
                phase = .soupNames
                return ([DockPacket(command: .getSoupNames)], [])
            case .dumpSoups(_, let soups):
                soupIndex = 0
                return (selectSoup(soups[0]), [.soupStarted(soups[0])])
            }
        case (.soupNames, .soupNames):
            let v = (try? NSOFDecoder.decode(p.payload)) ?? .null
            var events: [ExplorerEvent] = [.soups(store: storeName(stores[index]), names: v)]
            index += 1
            while index < stores.count && isCardSlot(index) {
                events.append(.soups(store: storeName(stores[index]), names: .array([], classSymbol: nil))); index += 1
            }
            if index < stores.count { return (selectStore(index), events) }
            phase = .done; events.append(.finished)
            return ([], events)
        case (.selectingSoup, .result):
            guard isOK(p) else { return fail(p) }
            phase = .entries
            return ([DockPacket(command: .sendSoup)], [])
        case (.entries, .result):
            return isOK(p) ? ([], []) : fail(p)
        case (.entries, .entry):
            do { return ([], [.entry(try NSOFDecoder.decode(p.payload), raw: p.payload)]) }
            catch { return ([], [.entryUndecodable(raw: p.payload, reason: "\(error)")]) }
        case (.entries, .backupSoupDone):
            if case .dumpSoups(_, let soups) = goal, soupIndex + 1 < soups.count {
                soupIndex += 1
                return (selectSoup(soups[soupIndex]), [.soupStarted(soups[soupIndex])])
            }
            phase = .done
            return ([], [.finished])
        default:
            return ([], [])
        }
    }

    private func selectSoup(_ soup: String) -> [DockPacket] {
        phase = .selectingSoup
        var name = Data()
        for u in soup.utf16 { name.append(UInt8(u >> 8)); name.append(UInt8(u & 0xff)) }
        name.append(contentsOf: [0, 0])
        return [DockPacket(command: .setCurrentSoup, payload: name)]
    }

    private func isOK(_ p: DockPacket) -> Bool { p.payload.count >= 4 && p.payload.prefix(4).allSatisfy { $0 == 0 } }
    private func fail(_ p: DockPacket) -> (send: [DockPacket], events: [ExplorerEvent]) {
        phase = .done
        let code = p.payload.count >= 4 ? Int32(bitPattern: p.payload.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) : 0
        return ([], [.failed("Newton returned error \(code)")])
    }
}
