import XCTest
@testable import NewtonCore

final class BackupReportTests: XCTestCase {
    private func planned(cards: Bool = false) -> BackupReport {
        var r = BackupReport()
        r.plan(["20Mb Card": [], "Internal": ["System", "Names", "Packages"]], cardsIncluded: cards)
        return r
    }

    func testPlansEverySoupAndReportsTheSkippedCard() {
        let r = planned()
        XCTAssertEqual(r.pending(in: "Internal"), ["Names", "Packages", "System"])
        XCTAssertEqual(r.skippedStores["20Mb Card"], "card reading is off in Settings")
        XCTAssertFalse(r.isComplete)
    }

    func testCompleteAfterAllSoups() {
        var r = planned()
        for s in r.pending(in: "Internal") { r.start(store: "Internal", soup: s); r.received(decodable: s != "System") }
        r.finishCurrent(); r.close()
        XCTAssertTrue(r.isComplete)
        XCTAssertEqual(r.savedEntries, 3)
        XCTAssertEqual(r.soups.map(\.undecodable).reduce(0, +), 1)
    }

    func testInterruptionLeavesTheRestUnread() {
        var r = planned()
        r.start(store: "Internal", soup: "Names"); r.start(store: "Internal", soup: "Packages"); r.close()
        XCTAssertEqual(r.soups.map(\.status), [.saved, .failed, .notRead])
        XCTAssertFalse(r.isComplete)
    }

    func testOneFailedSoupDoesNotDropTheOthers() {
        var r = planned()
        r.start(store: "Internal", soup: "Names"); r.fail(store: "Internal", message: "error -1")
        XCTAssertEqual(r.pending(in: "Internal"), ["Packages", "System"])
    }

    func testContinuingReadsOnlyWhatIsMissingWithBackupCopiesLast() {
        let listed = ["Internal": ["Names"], "Card": ["BACKUP_Names", "Notes", "OutBox"]]
        var first = BackupReport(); first.plan(listed, cardsIncluded: true)
        XCTAssertEqual(first.pending(in: "Card"), ["Notes", "OutBox", "BACKUP_Names"])
        first.start(store: "Internal", soup: "Names"); first.received(decodable: true)
        first.start(store: "Card", soup: "Notes"); first.received(decodable: true); first.close()
        let next = BackupReport.continuing(first, with: listed, cardsIncluded: true)
        XCTAssertEqual(next.storesToRead, ["Card"])
        XCTAssertEqual(next.pending(in: "Card"), ["Notes", "OutBox", "BACKUP_Names"])
        XCTAssertEqual(next.savedEntries, 1)
    }

    func testContinuingWithoutTheCardStaysIncomplete() {
        var first = BackupReport(); first.plan(["Internal": ["Names"], "Card": ["Notes"]], cardsIncluded: true)
        let next = BackupReport.continuing(first, with: ["Internal": ["Names"], "Card": []], cardsIncluded: true)
        XCTAssertEqual(next.pending(in: "Card"), ["Notes"])
        XCTAssertFalse(next.isComplete)
    }

    func testStoreFailureBeforeAnySoupAndWriteFailure() {
        var r = planned()
        r.fail(store: "Internal", message: "store not found")
        XCTAssertTrue(r.storesToRead.isEmpty)
        var w = planned()
        for s in w.pending(in: "Internal") { w.start(store: "Internal", soup: s); w.received(decodable: true) }
        w.finishCurrent(); w.writeFailed(store: "Internal", soup: "Names")
        XCTAssertFalse(w.isComplete); XCTAssertEqual(w.savedEntries, 2)
    }
}
