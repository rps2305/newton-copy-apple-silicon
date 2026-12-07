import XCTest
@testable import NewtonCore

/// A scripted Newton, not hardware.
final class QueueTests: XCTestCase {
    func testSendsItemsInOneSessionAndSkipsUncertainOnes() {
        let a = PendingChange(soup: "Notes", original: nil, new: .frame([("class", .symbol("paperroll"))]))
        let b = PendingChange(soup: "Calendar", original: nil, new: EntryEdit.newEvent(title: "x", startMinutes: 1, duration: 1))
        var skipped = a; skipped.id = UUID(); skipped.uncertain = true
        let q = QueueSender([a, skipped, b])
        let stores = DockPacket(command: .storeNames, payload: NSOFEncoder.encode(.array([.frame([("name", .string("Internal"))])], classSymbol: nil)))
        let ok = DockPacket(command: .result, payload: Data([0, 0, 0, 0]))
        let added = DockPacket(command: .addedID, payload: Data([0, 0, 0, 9]))
        XCTAssertEqual(q.start().map(\.command.code), ["gsto"])
        _ = q.handle(stores); _ = q.handle(ok); _ = q.handle(ok)
        let first = q.handle(added)
        XCTAssertEqual(first.send.map(\.command.code), ["opdn", "dsnc", "gsto"])
        _ = q.handle(stores); _ = q.handle(ok); _ = q.handle(ok)
        let last = q.handle(added)
        XCTAssertEqual(last.send.map(\.command.code), ["opdn"])
        XCTAssertEqual(last.events, [.done(b.id, written: b.newValue), .finished])
    }
}
