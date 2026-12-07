import XCTest
@testable import NewtonCore

/// Frame shape as seen in real `NewtWorks` entries; the values are made up.
final class NewtWorksTests: XCTestCase {
    func testDatabaseBecomesATable() throws {
        let real = Data([0x3F, 0xF8, 0, 0, 0, 0, 0, 0])   // 1.5
        func field(_ n: String, _ t: String) -> NSOFValue { .frame([("name", .string(n)), ("type", .symbol(t))]) }
        let v = NSOFValue.frame([("class", .symbol("DB:SCET")), ("title", .string("Shop")),
            ("fields", .array([field("Item", "text"), field("Price", "number"), field("Date", "date")], classSymbol: nil)),
            ("records", .array([.frame([("fields", .array([.string("Pen \"x\""), .binary(real, classSymbol: "real"), .int(1440)], classSymbol: nil))])], classSymbol: nil))])
        let d = try XCTUnwrap(NewtWorksDocument(v))
        XCTAssertEqual(d.kind, .database)
        XCTAssertEqual(d.rows, [["Pen \"x\"", "1.5", "1904-01-02"]])
        XCTAssertEqual(d.csv, "\"Item\",\"Price\",\"Date\"\r\n\"Pen \"\"x\"\"\",\"1.5\",\"1904-01-02\"\r\n")
    }
    func testUnknownClassIsListedWithoutContent() throws {
        let d = try XCTUnwrap(NewtWorksDocument(.frame([("class", .symbol("QFNewt:donv")), ("title", .string("Quiz"))])))
        XCTAssertEqual(d.kind, .other); XCTAssertTrue(d.rows.isEmpty)
    }
}
