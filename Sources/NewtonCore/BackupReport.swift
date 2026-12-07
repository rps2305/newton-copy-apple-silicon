import Foundation

/// Bookkeeping of a full backup: which soups were planned, and what happened to each. Pure data; no hardware access.
public struct BackupReport: Codable, Equatable {
    public enum Status: String, Codable { case notRead, reading, saved, failed }
    public struct Soup: Codable, Equatable {
        public let store, soup: String
        public var status: Status = .notRead
        public var entries = 0
        /// Saved byte-for-byte, but the app cannot decode them. Not a backup failure.
        public var undecodable = 0
        /// Entries received but not written to disk.
        public var writeFailures = 0
        public var message: String?
    }

    public private(set) var soups: [Soup] = []
    /// Stores that were not backed up, with the reason.
    public private(set) var skippedStores: [String: String] = [:]
    /// False until the store and soup list has been read from the Newton.
    public private(set) var planned = false

    public init() {}

    /// Every soup of every store, Internal first.
    public mutating func plan(_ soupsByStore: [String: [String]], cardsIncluded: Bool) {
        planned = true
        for store in soupsByStore.keys.sorted(by: { ($0 != "Internal" ? 1 : 0, $0) < ($1 != "Internal" ? 1 : 0, $1) }) {
            let names = soupsByStore[store] ?? []
            if names.isEmpty {
                skippedStores[store] = !cardsIncluded && store.lowercased().contains("card")
                    ? "card reading is off in Settings" : "no soups listed (empty or unreadable)"
            }
            soups += names.sorted(by: Self.readsBefore).map { Soup(store: store, soup: $0) }
        }
    }

    /// `BACKUP_…` soups look like copies left by another backup tool, so current data is read first.
    private static func readsBefore(_ a: String, _ b: String) -> Bool { (a.hasPrefix("BACKUP_") ? 1 : 0, a) < (b.hasPrefix("BACKUP_") ? 1 : 0, b) }

    /// A new plan that continues `previous`: soups already saved stay saved, everything else is read again.
    /// Soups of the earlier plan that are no longer listed (e.g. card removed) stay in the report as not read.
    public static func continuing(_ previous: BackupReport, with soupsByStore: [String: [String]], cardsIncluded: Bool) -> BackupReport {
        var r = BackupReport()
        r.plan(soupsByStore, cardsIncluded: cardsIncluded)
        for old in previous.soups {
            let done = old.status == .saved && old.writeFailures == 0
            if let i = r.index(old.store, old.soup) {
                if done { r.soups[i] = old }
            } else {
                var kept = old
                if !done { kept = Soup(store: old.store, soup: old.soup) }
                r.soups.append(kept)
                r.skippedStores[old.store] = nil
            }
        }
        return r
    }

    public func pending(in store: String) -> [String] {
        soups.filter { $0.store == store && $0.status == .notRead }.map(\.soup).sorted(by: Self.readsBefore)
    }
    public var storesToRead: [String] {
        soups.filter { $0.status == .notRead }.reduce(into: []) { if !$0.contains($1.store) { $0.append($1.store) } }
    }

    /// The Newton moves on to the next soup only after the previous one is done.
    public mutating func start(store: String, soup: String) {
        finishCurrent()
        if let i = index(store, soup) { soups[i].status = .reading }
    }
    public mutating func finishCurrent() {
        for i in soups.indices where soups[i].status == .reading { soups[i].status = .saved }
    }
    public mutating func received(decodable: Bool) {
        guard let i = soups.firstIndex(where: { $0.status == .reading }) else { return }
        soups[i].entries += 1
        if !decodable { soups[i].undecodable += 1 }
    }
    /// Marks the soup being read as failed; if the store failed before any soup started, all its pending soups.
    public mutating func fail(store: String, message: String) {
        let current = soups.indices.filter { soups[$0].status == .reading }
        for i in current.isEmpty ? soups.indices.filter({ soups[$0].store == store && soups[$0].status == .notRead }) : current {
            soups[i].status = .failed; soups[i].message = message
        }
    }
    /// The session ended: a soup still being read is incomplete.
    public mutating func close() {
        for i in soups.indices where soups[i].status == .reading { soups[i].status = .failed; soups[i].message = "interrupted" }
    }
    public mutating func writeFailed(store: String, soup: String) {
        if let i = index(store, soup) { soups[i].writeFailures += 1 }
    }

    private func index(_ store: String, _ soup: String) -> Int? { soups.firstIndex { $0.store == store && $0.soup == soup } }

    public var savedSoups: Int { soups.filter { $0.status == .saved && $0.writeFailures == 0 }.count }
    public var savedEntries: Int { soups.reduce(0) { $0 + $1.entries - $1.writeFailures } }
    public var problems: [Soup] { soups.filter { $0.status != .saved || $0.writeFailures > 0 } }
    /// Every listed soup was read to the end and written. Skipped stores are reported separately.
    public var isComplete: Bool { planned && !soups.isEmpty && problems.isEmpty }
}
