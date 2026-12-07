import XCTest
@testable import NewtonCore

/// A scripted Newton with made-up entries, not hardware.
final class EditTests: XCTestCase {
    private let contact = NSOFValue.frame([("class", .symbol("person")), ("name", .frame([("first", .string("Ann")), ("last", .string("Old"))])),
        ("sorton", EntryEdit.string("Old", like: .binary(Data(), classSymbol: "name"))),
        ("phones", .array([EntryEdit.string("1", like: .binary(Data(), classSymbol: "homePhone"))], classSymbol: nil)),
        ("extra", .array([.int(5), .binary(Data([1, 2, 3, 4]), classSymbol: "smallRect")], classSymbol: "alias")),
        ("_uniqueID", .int(7)), ("_modTime", .int(100))])
    private var stores: DockPacket {
        DockPacket(command: .storeNames, payload: NSOFEncoder.encode(.array([.frame([("name", .string("Internal"))])], classSymbol: nil)))
    }
    private let ok = DockPacket(command: .result, payload: Data([0, 0, 0, 0]))
    private func entry(_ v: NSOFValue) -> DockPacket { DockPacket(command: .entry, payload: NSOFEncoder.encode(v)) }
    private func edited() -> [EditField] {
        var f = EntryEdit.fields(of: contact, soup: "Names")
        f[f.firstIndex { $0.label == "Last name" }!].value = "New"
        f[f.firstIndex { $0.label == "Phone 1" }!].value = "2"
        return f
    }

    func testOnlyEditedPartsChange() throws {
        let new = try XCTUnwrap(EntryEdit.apply(edited(), to: contact, soup: "Names"))
        let back = try NSOFDecoder.decode(NSOFEncoder.encode(new))
        XCTAssertEqual(back["extra"], contact["extra"], "classed arrays and rects survive")
        XCTAssertEqual(back["sorton"]?.textValue, "New")
        XCTAssertEqual(Exporters.items(back["phones"]!).first, EntryEdit.string("2", like: .binary(Data(), classSymbol: "homePhone")))
        XCTAssertNil(EntryEdit.apply(EntryEdit.fields(of: contact, soup: "Names"), to: contact, soup: "Names"))
    }

    func testChangeFetchesComparesWritesAndChecks() throws {
        let c = try XCTUnwrap(EntryChanger(soup: "Names", original: contact, fields: edited()))
        _ = c.start(); _ = c.handle(stores); _ = c.handle(ok)
        XCTAssertEqual(c.handle(ok).send.map(\.command.code), ["rete"])
        let change = c.handle(entry(contact))
        XCTAssertEqual(change.send.map(\.command.code), ["cent"])
        XCTAssertEqual(c.handle(ok).send.map(\.command.code), ["rete"])
        XCTAssertEqual(c.handle(DockPacket(command: .entry, payload: change.send[0].payload)).events, [.changed])
    }

    func testNothingIsWrittenWhenTheNewtonCopyDiffers() throws {
        let c = try XCTUnwrap(EntryChanger(soup: "Names", original: contact, fields: edited()))
        _ = c.start(); _ = c.handle(stores); _ = c.handle(ok); _ = c.handle(ok)
        let newer = EntryEdit.set(contact, [.slot("_modTime")][...], .int(200))
        XCTAssertEqual(c.handle(entry(newer)).send.map(\.command.code), ["opdn"])
    }

    func testICSLeavesOutRepeatingAndAllDay() {
        let ics = "BEGIN:VEVENT\nSUMMARY:A\\, b\nDTSTART:19040102T010000\nDTEND:19040102T013000\nBEGIN:VALARM\nDESCRIPTION:x\nEND:VALARM\nEND:VEVENT\nBEGIN:VEVENT\nDTSTART:20260101T100000\nRRULE:FREQ=DAILY\nEND:VEVENT\nBEGIN:VEVENT\nDTSTART;VALUE=DATE:20260101\nEND:VEVENT\n"
        XCTAssertEqual(ICSEvent.parse(ics), [ICSEvent(title: "A, b", startMinutes: 1500, duration: 30)])
    }
}
