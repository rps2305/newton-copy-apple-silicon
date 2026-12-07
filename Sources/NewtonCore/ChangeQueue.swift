import Foundation

/// A change made in the app that has not been written to the Newton yet.
public struct PendingChange: Codable, Equatable, Identifiable {
    public var id = UUID()
    public let soup: String
    /// NSOF of the entry as it was on the Newton; nil for a new entry.
    public let original: Data?
    /// NSOF of the entry as it should become.
    public var new: Data
    /// Why it is still here after a send.
    public var problem: String?
    /// Sent, but the Newton's answer never came: not resent unless the user asks, to avoid duplicates.
    public var uncertain = false

    public init(soup: String, original: NSOFValue?, new: NSOFValue) {
        self.soup = soup
        self.original = original.map(NSOFEncoder.encode)
        self.new = NSOFEncoder.encode(new)
    }
    public var originalValue: NSOFValue? { original.flatMap { try? NSOFDecoder.decode($0) } }
    public var newValue: NSOFValue { (try? NSOFDecoder.decode(new)) ?? .null }
}

/// WRITES to the Newton: sends queued changes one after another in one connection, each with its own `EntryWriter` or `EntryChanger`.
public final class QueueSender {
    public enum Event: Equatable {
        case sending(UUID)
        /// `written` is the entry as it is now on the Newton (for changes), or as sent (for new entries).
        case done(UUID, written: NSOFValue)
        case failed(UUID, String)
        case finished
    }
    private var queue: [PendingChange]
    private var writer: EntryWriter?
    private var changer: EntryChanger?
    private var current: PendingChange?

    public init(_ changes: [PendingChange]) { queue = changes.filter { !$0.uncertain } }

    public func start() -> [DockPacket] { next().send }

    private func next() -> (send: [DockPacket], events: [Event]) {
        writer = nil; changer = nil; current = nil
        var events: [Event] = []
        while !queue.isEmpty {
            let c = queue.removeFirst()
            if let original = c.originalValue {
                guard let ch = EntryChanger(soup: c.soup, original: original, fields: EntryEdit.fields(of: c.newValue, soup: c.soup)) else {
                    events.append(.failed(c.id, "This change cannot be written.")); continue
                }
                changer = ch; current = c
                return (ch.start(), events)
            }
            let w = EntryWriter(newEntry: c.newValue, soup: c.soup)
            writer = w; current = c
            return (w.start(), events)
        }
        return ([], events + [.finished])
    }

    public func handle(_ p: DockPacket) -> (send: [DockPacket], events: [Event]) {
        guard let c = current else { return ([], []) }
        var send: [DockPacket] = [], events: [Event] = [], over = false
        if let w = writer {
            let r = w.handle(p); send = r.send
            for e in r.events {
                switch e {
                case .sending: events.append(.sending(c.id))
                case .added: events.append(.done(c.id, written: c.newValue)); over = true
                case .failed(let m): events.append(.failed(c.id, m)); over = true
                }
            }
        } else if let ch = changer {
            let r = ch.handle(p); send = r.send
            for e in r.events {
                switch e {
                case .sending: events.append(.sending(c.id))
                case .changed: events.append(.done(c.id, written: ch.written)); over = true
                case .failed(let m): events.append(.failed(c.id, m)); over = true
                }
            }
        }
        if over {
            // The finished item released desktop control (`opdn`); take it again for the next one.
            let n = next()
            if !n.send.isEmpty { send += [DockPacket(command: .desktopInControl)] + n.send }
            events += n.events
        }
        return (send, events)
    }
}
