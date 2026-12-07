import XCTest
@testable import NewtonCore

/// Made-up cards; the frame shape follows person entries read from a real Newton.
final class VCardTests: XCTestCase {
    let card = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Doe;Jane;;;\r\nFN:Jane Doe\r\nORG:Acme\\, Inc;Sales\r\nTEL;TYPE=CELL:06 1234\r\nTEL;TYPE=WORK:074 555\r\nitem1.EMAIL:jane@exam\r\n ple.org\r\nADR;TYPE=HOME:;;Main St 1;Town;;1234 AB;NL\r\nEND:VCARD\r\nBEGIN:VCARD\r\nORG:Only Company\r\nFN:Only Company\r\nEND:VCARD\r\n"

    func testParses() {
        let all = VCardContact.parse(card)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all[0].displayName, "Jane Doe"); XCTAssertEqual(all[0].company, "Acme, Inc")
        XCTAssertEqual(all[0].phones.map(\.kind), ["mobilePhone", "workPhone"])
        XCTAssertEqual(all[0].email, "jane@example.org"); XCTAssertEqual(all[0].postalCode, "1234 AB")
    }

    func testEntryReadsBackLikeANewtonContact() throws {
        let entry = EntryWriter.contactEntry(VCardContact.parse(card)[0])
        let data = NSOFEncoder.encode(entry)
        let back = try NSOFDecoder.decode(data)
        let c = try XCTUnwrap(Contact(back))
        XCTAssertEqual(c.displayName, "Jane Doe"); XCTAssertEqual(c.phones, ["06 1234", "074 555"])
        guard case .binary(_, let cls)? = Exporters.items(try XCTUnwrap(back["phones"])).first else { return XCTFail() }
        XCTAssertEqual(cls, "mobilePhone", "the phone's class must survive encoding")
        XCTAssertNil(back["_uniqueID"])
    }
}
