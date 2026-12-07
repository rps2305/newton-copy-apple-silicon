import XCTest
@testable import NewtonCore

final class ClockTests: XCTestCase {
    func testCallGlobalFunctionPayloadIsSymbolPlusEmptyPlainArray() {
        let p = ClockQuery.packet()
        XCTAssertEqual(p.command, DockCommand.callGlobalFunction)
        // NSOF v2 root: 02, symbol (07, len 4, "Time"), then root 02, plain array (05) with 0 elements.
        XCTAssertEqual([UInt8](p.payload), [0x02, 0x07, 0x04, 0x54, 0x69, 0x6D, 0x65, 0x02, 0x05, 0x00])
    }

    func testClockResultParsing() throws {
        // NSOF int 53516221 encoded as an immediate; the value is minutes since 1904-01-01.
        let enc = NSOFEncoder.encode(.int(53516221))
        let minutes = try XCTUnwrap(ClockQuery.minutes(fromResultPayload: enc))
        XCTAssertEqual(minutes, 53516221)
        let d = Exporters.date(fromNewtonMinutes: minutes)
        XCTAssertEqual(ISO8601DateFormatter().string(from: d), "2005-10-01T01:01:00Z")
    }

    func testClockCheckVerdicts() {
        let utc = TimeZone(identifier: "UTC")!
        let base = Exporters.date(fromNewtonMinutes: 53516221)             // 2005-10-01 01:01
        let c1 = ClockCheck(newestMinutes: 53516221, soup: "To Do List", macNow: base.addingTimeInterval(120), macZone: utc)
        XCTAssertEqual(c1.ageSeconds, 120); XCTAssertTrue(c1.verdict.contains("agrees"))
        let c2 = ClockCheck(newestMinutes: 53516221, soup: "Notes", macNow: base.addingTimeInterval(86_400 * 3), macZone: utc)
        XCTAssertTrue(c2.verdict.contains("lower bound"))
        let c3 = ClockCheck(newestMinutes: 53516221, soup: "Notes", macNow: base.addingTimeInterval(-3600), macZone: utc)
        XCTAssertTrue(c3.verdict.contains("ahead"))
        // Mac in UTC+2: the wall clock is 2 h later than UTC, which must be accounted for.
        let c4 = ClockCheck(newestMinutes: 53516221, soup: "Notes", macNow: base, macZone: TimeZone(secondsFromGMT: 7200)!)
        XCTAssertEqual(c4.ageSeconds, 7200)
    }
}

final class NewtonClockSampleTests: XCTestCase {
    func testObservedEmateEntryIsJuly1996Evening() {
        // Entry created on a real eMate on 2026-12-06 ~21:05 carried _modTime 48661740: right hour, wrong date.
        let d = Exporters.date(fromNewtonMinutes: 48_661_740)
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let p = c.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        XCTAssertEqual([p.year!, p.month!, p.day!, p.hour!, p.minute!], [1996, 7, 8, 21, 0])
    }
}

final class YearOffsetTests: XCTestCase {
    func testOffsetComparesSameDayEarlierYear() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let mac = c.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 21, minute: 10))!
        let newton = c.date(from: DateComponents(year: 2009, month: 12, day: 6, hour: 21, minute: 8))!
        let minutes = Int(newton.timeIntervalSince(c.date(from: DateComponents(year: 1904, month: 1, day: 1))!) / 60)
        let ok = ClockCheck(newestMinutes: minutes, soup: "Names", macNow: mac, macZone: c.timeZone, yearOffset: 17)
        XCTAssertEqual(ok.ageSeconds, 120)
        XCTAssertTrue(ok.verdict.contains("agrees"))
        let none = ClockCheck(newestMinutes: minutes, soup: "Names", macNow: mac, macZone: c.timeZone)
        XCTAssertGreaterThan(none.ageSeconds, 86_400 * 365)
    }
}

final class OffsetVerdictTests: XCTestCase {
    func testFutureEntryWithOffsetIsNotCalledAhead() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let mac = c.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 21))!
        let newer = c.date(from: DateComponents(year: 2009, month: 10, day: 27, hour: 22))!
        let m = Int(newer.timeIntervalSince(c.date(from: DateComponents(year: 1904, month: 1, day: 1))!) / 60)
        let v = ClockCheck(newestMinutes: m, soup: "To Do List", macNow: mac, macZone: c.timeZone, yearOffset: 33).verdict
        XCTAssertFalse(v.contains("clock is ahead"))
        XCTAssertTrue(v.contains("Latest created"))
    }
}

/// Scripted Newton (not hardware): replays the failure seen on a real eMate at 445.760 s of a long read, where a frame with a bad checksum was
/// dropped and the next frame was acknowledged anyway, so the Newton never resent the missing one.
final class MNPLossRecoveryTests: XCTestCase {
    private func established() -> MNPLink {
        var dec = MNPFrameDecoder()
        guard case .frame(let body)? = dec.push(Capture.linkRequestFrame).first, case .linkRequest(let req)? = MNPPacket(body: body) else { fatalError() }
        let l = MNPLink(); _ = l.handle(.linkRequest(req)); return l
    }
    func testOutOfSequenceFrameIsNotAcknowledgedAndResendIsAccepted() {
        let l = established()
        let r1 = l.handle(.linkTransfer(sequence: 1, data: Data([1])))
        XCTAssertEqual(r1.payload, Data([1])); XCTAssertEqual(r1.outgoing.count, 1)
        // frame 2 lost (bad checksum, dropped by the framer); frame 3 arrives
        let r3 = l.handle(.linkTransfer(sequence: 3, data: Data([3])))
        XCTAssertNil(r3.payload); XCTAssertTrue(r3.outgoing.isEmpty, "must not acknowledge a frame ahead of the gap")
        // Newton goes back and resends 2, then 3
        XCTAssertEqual(l.handle(.linkTransfer(sequence: 2, data: Data([2]))).payload, Data([2]))
        XCTAssertEqual(l.handle(.linkTransfer(sequence: 3, data: Data([3]))).payload, Data([3]))
        // duplicate of 2 (our ack was lost): acknowledged again, delivered once only
        let dup = l.handle(.linkTransfer(sequence: 2, data: Data([2])))
        XCTAssertNil(dup.payload); XCTAssertEqual(dup.outgoing.count, 1)
    }
}

/// Bytes captured from two real Newtons (the `name` packet info block, 72 bytes each); see docs/HARDWARE-REPORT.md.
final class DeviceHardwareTests: XCTestCase {
    private func data(_ hex: String) -> Data { Data(hex.split(separator: " ").compactMap { UInt8($0, radix: 16) }) }
    func testMessagePad2000TypeCapture() {
        let info = data("16 4e 40 2d 01 00 00 00 10 00 30 00 00 02 00 02 00 00 80 00 00 0e 40 00 00 00 01 e0 00 00 01 40 00 00 00 01 00 00 00 01 01 a6 ab 8d 00 00 00 64 00 00 00 64 00 00 00 04 00 00 00 03 00 00 00 00 01 a6 ab 8d 00 00 00 0b")
        let h = DeviceHardware(info: info)
        XCTAssertTrue(h?.modelName?.hasPrefix("MessagePad 2000") ?? false); XCTAssertEqual(h?.manufacturerName, "Apple")
        XCTAssertEqual(h?.screenHeight, 480); XCTAssertEqual(h?.screenWidth, 320)
    }
    func testEmateTypeCapture() {
        let info = data("ef a3 9f e8 01 00 00 00 10 00 40 00 00 02 00 02 00 00 80 00 00 0e a0 00 00 00 01 40 00 00 01 e0 00 00 00 00 00 00 00 01 01 a5 20 b0 00 00 00 55 00 00 00 55 00 00 00 04 00 00 00 03 00 00 00 00 01 a5 20 b0 00 00 00 0b")
        XCTAssertEqual(DeviceHardware(info: info)?.modelName, "eMate 300")
        XCTAssertNil(DeviceHardware(info: Data(count: 10)))
    }
}

/// Scripted Newton (not hardware): send window, resend and the package-install sequence.
final class SendWindowAndInstallerTests: XCTestCase {
    private func established() -> MNPLink {
        var dec = MNPFrameDecoder()
        guard case .frame(let body)? = dec.push(Capture.linkRequestFrame).first, case .linkRequest(let req)? = MNPPacket(body: body) else { fatalError() }
        let l = MNPLink(); _ = l.handle(.linkRequest(req)); _ = l.handle(.linkAcknowledgement(sequence: 0, credit: 8)); return l
    }
    func testLargeTransferIsWindowedAndResendable() {
        let l = established()
        let first = l.transfer(Data(repeating: 7, count: 256 * 20))   // 20 frames
        XCTAssertEqual(first.count, 8, "window of 8")
        XCTAssertEqual(l.retransmit().count, 8)
        var sent = 8
        var seq: UInt8 = 4
        let r = l.handle(.linkAcknowledgement(sequence: seq, credit: 8))   // frames 1…4 acknowledged
        sent += r.outgoing.count
        XCTAssertEqual(r.outgoing.count, 4)
        XCTAssertEqual(l.retransmit().count, 8)
        // acknowledge everything in steps until done
        while l.hasPendingOutput { seq &+= 4; sent += l.handle(.linkAcknowledgement(sequence: min(seq, 20), credit: 8)).outgoing.count; if seq > 40 { break } }
        XCTAssertEqual(sent, 20)
        XCTAssertFalse(l.hasPendingOutput)
    }
    /// As in the failed 712000 install: the Newton's credit drops to 0, it repeats that acknowledgement, then reopens.
    func testSenderHonoursNewtonCredit() {
        let l = established()
        XCTAssertEqual(l.transfer(Data(repeating: 7, count: 256 * 20)).count, 8)
        XCTAssertTrue(l.handle(.linkAcknowledgement(sequence: 8, credit: 0)).outgoing.isEmpty, "no credit, nothing new")
        XCTAssertEqual(l.acknowledgedFrames, 8)
        XCTAssertTrue(l.handle(.linkAcknowledgement(sequence: 8, credit: 0)).outgoing.isEmpty)
        XCTAssertEqual(l.handle(.linkAcknowledgement(sequence: 8, credit: 3)).outgoing.count, 3)
        _ = l.handle(.linkAcknowledgement(sequence: 8, credit: 0))
        XCTAssertEqual(l.retransmit().count, 1, "single probe while credit is 0")
        XCTAssertEqual(l.acknowledgedFrames, 8, "repeated acknowledgements are not progress")
    }
    func testInstallerSequence() {
        let pkg = Data("package1".utf8) + Data(repeating: 0, count: 100)
        let inst = PackageInstaller(package: pkg)
        XCTAssertEqual(inst.start().map { $0.command.code }, ["rins"])
        let a = inst.handle(DockPacket(command: .result, payload: Data(count: 4)))
        XCTAssertEqual(a.send.first?.command.code, "lpkg"); XCTAssertEqual(a.send.first?.payload, pkg)
        let b = inst.handle(DockPacket(command: .result, payload: Data(count: 4)))
        XCTAssertEqual(b.events, [.installed]); XCTAssertEqual(b.send.first?.command.code, "opdn")
    }
    func testInstallerRefusalAndValidation() {
        let inst = PackageInstaller(package: Data("package1".utf8) + Data(count: 20))
        _ = inst.start()
        let r = inst.handle(DockPacket(command: .result, payload: Data([0xff, 0xff, 0xff, 0xff])))
        XCTAssertTrue(r.send.isEmpty)
        if case .failed? = r.events.first {} else { XCTFail() }
        XCTAssertNil(PackageInstaller.validate(Data("package0".utf8) + Data(count: 20)))
        XCTAssertNotNil(PackageInstaller.validate(Data(count: 100)))
    }
}
