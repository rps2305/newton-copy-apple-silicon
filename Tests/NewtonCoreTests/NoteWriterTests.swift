import XCTest
@testable import NewtonCore

/// A scripted Newton, not hardware.
final class NoteWriterTests: XCTestCase {
    private func reply(_ c: DockCommand, _ code: Int32 = 0) -> DockPacket {
        let u = UInt32(bitPattern: code)
        return DockPacket(command: c, payload: Data([UInt8(u >> 24), UInt8(u >> 16 & 0xff), UInt8(u >> 8 & 0xff), UInt8(u & 0xff)]))
    }
    private var stores: DockPacket {
        DockPacket(command: .storeNames, payload: NSOFEncoder.encode(.array([.frame([("name", .string("Internal")), ("kind", .string("Internal")), ("signature", .int(5))])], classSymbol: nil)))
    }

    func testAddsOneNoteAndSendsNoOtherWrite() throws {
        let w = try XCTUnwrap(EntryWriter(text: "Hello\nNewton"))
        var sent = w.start() + w.handle(stores).send + w.handle(reply(.result)).send
        let add = w.handle(reply(.result)); sent += add.send
        let done = w.handle(reply(.addedID, 77)); sent += done.send
        XCTAssertEqual(sent.map(\.command.code), ["gsto", "ssto", "ssou", "adde", "opdn"])
        XCTAssertEqual(done.events, [.added(id: 77)])
        let entry = try NSOFDecoder.decode(add.send[0].payload)
        XCTAssertEqual(entry["class"]?.textValue, "paperroll")
        XCTAssertEqual(Exporters.items(try XCTUnwrap(entry["data"])).first?["text"]?.textValue, "Hello\rNewton")
        XCTAssertNil(entry["_uniqueID"], "the Newton assigns the id, so no existing entry can be addressed")
    }

    func testStopsBeforeAddingWhenNotesCannotBeOpened() throws {
        let w = try XCTUnwrap(EntryWriter(text: "x"))
        _ = w.start(); _ = w.handle(stores); _ = w.handle(reply(.result))
        XCTAssertEqual(w.handle(reply(.result, -48003)).send.map(\.command.code), ["opdn"])
        XCTAssertTrue(w.handle(reply(.result)).send.isEmpty)
    }

    func testTextLimitsAndTime() {
        XCTAssertNil(EntryWriter.clean("  \n "))
        XCTAssertNil(EntryWriter.clean(String(repeating: "a", count: 4001)))
        XCTAssertEqual(EntryWriter.clean("a\u{0}\r\nb"), "a\rb")
        let n = EntryWriter.entry(text: "a", minutes: 123)
        XCTAssertEqual(Exporters.int(n["timestamp"]), 123)
    }
}
