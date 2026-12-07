import Foundation

/// Reads the Newton's clock. READ-ONLY: it asks the Newton to run the NewtonScript global function `Time()`
/// (`cgfn`, as the MIT-licensed NewtonKit does for `Gestalt`). `Time()` takes no arguments, changes nothing,
/// and the answer comes back as `cres`. Nothing here sets the clock.
public enum ClockQuery {
    public static func packet() -> DockPacket {
        var payload = NSOFEncoder.encode(.symbol("Time"))
        payload.append(NSOFEncoder.encode(.array([], classSymbol: nil)))
        return DockPacket(command: .callGlobalFunction, payload: payload)
    }

    /// Minutes since 1904-01-01 (NewtonScript date), if the reply holds an integer.
    public static func minutes(fromResultPayload d: Data) -> Int? {
        guard let v = try? NSOFDecoder.decode(d) else { return nil }
        if case .int(let m) = v { return m }
        return nil
    }
}

/// Indirect, read-only clock check: every soup entry carries `_modTime` (Newton minutes since 1904, set by the Newton's own clock
/// when the entry was created or changed). The newest one is a lower bound for "now" on the Newton; if the user has just created
/// an item on the Newton, it is almost exactly "now".
public struct ClockCheck: Equatable {
    public let newestMinutes: Int
    public let soup: String
    public let newest: Date
    public let ageSeconds: Int          // Mac "now" (as local wall clock) minus the newest change

    public let yearOffset: Int          // years the Newton clock is deliberately set behind the Mac (Newton OS cannot hold recent years)

    public init(newestMinutes: Int, soup: String, macNow: Date = Date(), macZone: TimeZone = .current, yearOffset: Int = 0) {
        self.newestMinutes = newestMinutes; self.soup = soup; self.yearOffset = yearOffset
        // Shift the Mac's wall clock back by the offset (same calendar day and time, earlier year) before comparing.
        var cal = Calendar(identifier: .gregorian); cal.timeZone = macZone
        let macNow = yearOffset == 0 ? macNow : (cal.date(byAdding: .year, value: -yearOffset, to: macNow) ?? macNow)
        newest = Exporters.date(fromNewtonMinutes: newestMinutes)
        // The Newton stores wall-clock minutes, so compare against the Mac's wall clock in the same terms.
        ageSeconds = Int(macNow.timeIntervalSince1970) + macZone.secondsFromGMT(for: macNow) - Int(newest.timeIntervalSince1970)
    }

    /// Human-readable verdict. Never claims more than the data supports.
    public var verdict: String {
        let a = abs(ageSeconds)
        func span(_ s: Int) -> String {
            if s < 3600 { return "\(s / 60) min" }
            if s < 172_800 { return "\(s / 3600) h \(s % 3600 / 60) min" }
            return "\(s / 86_400) days"
        }
        let off = yearOffset == 0 ? "" : " (comparing with the Mac's date minus \(yearOffset) years)"
        if yearOffset != 0 && ageSeconds < -120 {
            return "The newest entry is dated \(span(a)) after the Mac's date minus \(yearOffset) years. It was most likely created while the Newton clock was set differently, so it says nothing about the current setting. Use the ‘Latest created’ lines below with an item you just made."
        }
        if ageSeconds < -120 { return "The newest entry is \(span(a)) in the future compared with this Mac\(off): the Newton clock is ahead, or the Mac's time is wrong." }
        if ageSeconds <= 600 { return "The newest entry is only \(span(a)) old: the Newton clock agrees with this Mac\(off) to within about that." }
        return "The newest entry is \(span(a)) old. That is only a lower bound: if you did not create an item on the Newton just now, the Newton clock may still be right. Create a new item on the Newton and read again for a real comparison."
    }
}
