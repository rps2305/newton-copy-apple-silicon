import XCTest
import NewtonCore
@testable import NewtonBridgeApp

/// Tests of the app's model layer (what the SwiftUI views show). Fixtures are built here with the NSOF encoder (not captured from a Newton);
/// time stamps are Newton minutes since 1904.
@MainActor
final class AppModelTests: XCTestCase {
    private var tmp: URL!

    override func setUp() {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("nb-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        UserDefaults.standard.removeObject(forKey: "clockYearOffset")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: tmp); UserDefaults.standard.removeObject(forKey: "clockYearOffset") }

    private func minutes(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0) -> Int {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let date = c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
        let epoch = c.date(from: DateComponents(year: 1904, month: 1, day: 1))!
        return Int(date.timeIntervalSince(epoch) / 60)
    }
    private func write(_ v: NSOFValue, soup: String, n: Int) {
        let dir = tmp.appendingPathComponent(soup); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try! NSOFEncoder.encode(v).write(to: dir.appendingPathComponent(String(format: "entry-%04d.nsof", n)))
    }
    private func person(_ first: String, uid: Int, mod: Int) -> NSOFValue {
        .frame([("class", .symbol("person")), ("name", .frame([("first", .string(first)), ("last", .string("X"))])),
                ("_uniqueID", .int(uid)), ("_modTime", .int(mod))])
    }

    func testLoadBackupFillsListsAndMarksNotFromNewton() {
        write(person("Ann", uid: 1, mod: minutes(2009, 12, 6)), soup: "Names", n: 1)
        write(.frame([("mtgStartDate", .int(minutes(2009, 12, 7))), ("mtgText", .string("Lunch")), ("_uniqueID", .int(5)), ("_modTime", .int(minutes(2009, 12, 1)))]), soup: "Calendar", n: 1)
        let m = AppModel(); m.loadBackup(tmp)
        XCTAssertEqual(m.contacts.count, 1); XCTAssertEqual(m.contacts.first?.displayName, "Ann X")
        XCTAssertEqual(m.appointments.first?.title, "Lunch")
        XCTAssertTrue(m.statusDetail.contains("not from a Newton"))
        XCTAssertNil(m.lastReadSeconds)
    }

    func testCardAndItsBackupCopiesAreShownSeparately() {
        write(person("Inside", uid: 1, mod: 1), soup: "Names", n: 1)
        write(person("Card", uid: 1, mod: 1), soup: "store-20Mb Card/Names", n: 1)
        write(person("Copy", uid: 1, mod: 1), soup: "store-20Mb Card/BACKUP_Names", n: 1)
        let m = AppModel(); m.loadBackup(tmp)
        XCTAssertEqual(m.backupSources.map(\.title), ["Internal", "20Mb Card", "20Mb Card (BACKUP_ copies)"])
        XCTAssertEqual(m.contacts.map(\.displayName), ["Inside X"])
        m.loadBackup(tmp, source: m.backupSources[1])
        XCTAssertEqual(m.contacts.map(\.displayName), ["Card X"])
        m.loadBackup(tmp, source: m.backupSources[2])
        XCTAssertEqual(m.contacts.map(\.displayName), ["Copy X"])
    }

    func testInstallNeedsARecentCompleteBackupWithKnownSerial() throws {
        let dir = tmp.appendingPathComponent("2026-12-07_10-00-00");
        let start = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10)))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let hex = "164e402d010000001000300000020002000080000" + "00e4000000001e000000140000000010000000101a6ab8d000000640000006400000004000000030000000001a6ab8d0000000b"
        try JSONSerialization.data(withJSONObject: ["infoHex": hex]).write(to: dir.appendingPathComponent("device-info.json"))
        var r = BackupReport(); r.plan(["Internal": ["Names"]], cardsIncluded: false)
        func save() throws { try JSONEncoder().encode(r).write(to: dir.appendingPathComponent("backup-report.json")) }
        try save()
        XCTAssertTrue(AppModel.backedUpSerials(in: tmp, now: start).isEmpty, "incomplete")
        r.start(store: "Internal", soup: "Names"); r.finishCurrent(); try save()
        XCTAssertEqual(AppModel.backedUpSerials(in: tmp, now: start).count, 1)
        XCTAssertTrue(AppModel.backedUpSerials(in: tmp, now: start.addingTimeInterval(8 * 86_400)).isEmpty, "too old, although the report was just written")
        r = BackupReport(); r.plan(["Internal": ["Names"], "Card": []], cardsIncluded: false)
        r.start(store: "Internal", soup: "Names"); r.finishCurrent(); try save()
        XCTAssertTrue(AppModel.backedUpSerials(in: tmp, now: start).isEmpty, "card skipped")
    }

    func testExportAllWritesOneFolderPerStore() throws {
        write(person("Inside", uid: 1, mod: 1), soup: "Names", n: 1)
        write(person("Card", uid: 1, mod: 1), soup: "store-20Mb Card/Names", n: 1)
        let m = AppModel(); m.loadBackup(tmp)
        let out = tmp.appendingPathComponent("out")
        try m.exportEverything(to: out)
        for (folder, name) in [("Internal", "Inside"), ("20Mb Card", "Card")] {
            XCTAssertTrue(try String(contentsOf: out.appendingPathComponent("\(folder)/contacts.vcf"), encoding: .utf8).contains(name))
        }
        XCTAssertEqual(m.contacts.map(\.displayName), ["Inside X"], "the screen is unchanged")
    }

    func testContinuedSoupThatIsNowEmptyKeepsNoOldFiles() {
        write(person("Partial", uid: 1, mod: 1), soup: "OutBox", n: 1)
        var r = BackupReport(); r.plan(["Internal": ["OutBox"]], cardsIncluded: false)
        r.start(store: "Internal", soup: "OutBox"); r.finishCurrent()
        let m = AppModel(); m.runFolder = tmp; m.resuming = true
        m.setReport(r)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("OutBox").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("interrupted").path))
    }

    func testEachTodoPointsAtItsOwnDayEntry() {
        func day(_ id: Int, _ texts: [String]) -> NSOFValue {
            .frame([("class", .symbol("todo")), ("Date", .int(id * 1440)), ("_uniqueID", .int(id)),
                    ("topics", .array(texts.map { EntryEdit.todoTopic($0) }, classSymbol: nil))])
        }
        let m = AppModel()
        for (i, d) in [day(1, ["a", "b"]), day(2, ["c"])].enumerated() { m.addEntry(soup: "To Do List", value: d, raw: Data([UInt8(i)])) }
        for t in m.todos {
            let entry = m.todoEntries[Int(t.id.prefix { $0 != "-" })!]
            XCTAssertTrue(TodoItem.items(from: entry).contains { $0.text == t.text })
        }
    }

    func testKeptDataReturnsAtTheNextStartAndPartialReadsKeepTheRest() {
        let current = tmp.appendingPathComponent("Current")
        let first = AppModel(); first.currentFolder = current
        first.freshEntries = ["Names": [NSOFEncoder.encode(person("Ann", uid: 1, mod: 1))], "Notes": [Data([2, 10])]]
        first.keep(soups: ["Names", "Notes"])
        first.freshEntries = ["Names": [NSOFEncoder.encode(person("Bea", uid: 2, mod: 2))]]
        first.keep(soups: ["Names"])
        let next = AppModel(); next.currentFolder = current; next.loadSaved()
        XCTAssertEqual(next.contacts.map(\.displayName), ["Bea X"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.appendingPathComponent("Notes/entry-0001.nsof").path))
        XCTAssertFalse(next.loadedFromBackup)
    }

    func testWipeStaysEmptyAndLeavesBackups() {
        let current = tmp.appendingPathComponent("Current")
        write(person("Backup", uid: 1, mod: 1), soup: "Backups/2026-12-07_10-00-00/Names", n: 1)
        let m = AppModel(); m.currentFolder = current
        m.loadSaved(); XCTAssertEqual(m.contacts.count, 1)
        m.wipeKept(); XCTAssertTrue(m.contacts.isEmpty)
        let next = AppModel(); next.currentFolder = current; next.loadSaved()
        XCTAssertTrue(next.contacts.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("Backups/2026-12-07_10-00-00/Names/entry-0001.nsof").path))
    }

    func testChangesAreShownAtOnceMergedAndKeptAcrossStarts() throws {
        let current = tmp.appendingPathComponent("Current")
        write(person("Ann", uid: 1, mod: 1), soup: "Current/Names", n: 1)
        let m = AppModel(); m.currentFolder = current; m.loadSaved()
        func rename(_ name: String) {
            var f = EntryEdit.fields(of: m.contacts[0].raw, soup: "Names")
            f[0].value = name
            m.saveEdit(.init(soup: "Names", original: m.contacts[0].raw), fields: f)
        }
        rename("Bea"); rename("Cas")
        XCTAssertEqual(m.pending.count, 1); XCTAssertEqual(m.contacts.map(\.displayName), ["Cas X"])
        m.addNote("hello")
        let next = AppModel(); next.currentFolder = current; next.loadSaved()
        XCTAssertEqual(next.contacts.map(\.displayName), ["Cas X"]); XCTAssertEqual(next.notes.count, 1)
        next.discard(next.pending[0])
        XCTAssertEqual(next.contacts.map(\.displayName), ["Ann X"])
    }

    func testListIdsStayUniqueWhenUniqueIDRepeatsAcrossEntries() {
        write(person("A", uid: 7, mod: 1), soup: "Names", n: 1)
        write(person("B", uid: 7, mod: 2), soup: "Names", n: 2)   // same _uniqueID as in another store
        let m = AppModel(); m.loadBackup(tmp)
        XCTAssertEqual(m.contacts.count, 2)
        XCTAssertEqual(Set(m.contacts.map { $0.id }).count, 2)
    }

    func testLatestCreatedIsHighestUniqueIDNotNewestTimeStamp() {
        write(person("Old", uid: 3, mod: minutes(2008, 1, 1)), soup: "Names", n: 1)
        write(person("New", uid: 11, mod: minutes(1993, 12, 6, 21, 29)), soup: "Names", n: 2)   // created last, clock was behind
        let m = AppModel(); m.loadBackup(tmp)
        XCTAssertEqual(m.latestCreated["Names"]?.newestMinutes, minutes(1993, 12, 6, 21, 29))
        XCTAssertEqual(m.clockCheck?.newestMinutes, minutes(2008, 1, 1), "newest overall is the 2008 stamp")
    }

    func testYearOffsetIsUsedForTheComparison() {
        UserDefaults.standard.set(33, forKey: "clockYearOffset")
        let now = Date()
        var c = Calendar(identifier: .gregorian); c.timeZone = .current
        let comps = c.dateComponents([.month, .day, .hour, .minute], from: now)
        write(person("Fresh", uid: 1, mod: minutes(Calendar.current.component(.year, from: now) - 33, comps.month!, comps.day!, comps.hour!, comps.minute!)), soup: "Names", n: 1)
        let m = AppModel(); XCTAssertEqual(m.clockYearOffset, 33)
        m.loadBackup(tmp)
        let age = m.latestCreated["Names"]?.ageSeconds ?? .max
        XCTAssertLessThan(abs(age), 3600 * 2, "a stamp of 'now minus 33 years' agrees with offset 33 (allowing for DST/zone)")
    }

    func testUndecodableEntryIsCountedOnce() {
        let dir = tmp.appendingPathComponent("Calls"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try! Data([0xff, 0xff, 0xff]).write(to: dir.appendingPathComponent("entry-0001.nsof"))
        let names = tmp.appendingPathComponent("Names"); try? FileManager.default.createDirectory(at: names, withIntermediateDirectories: true)
        try! Data([0xff, 0xff, 0xff]).write(to: names.appendingPathComponent("entry-0001.nsof"))
        let m = AppModel(); m.loadBackup(tmp)
        XCTAssertEqual(m.undecodableEntries, 1, "only the Names entry is loaded by loadBackup; it must count once")
        XCTAssertTrue(m.contacts.isEmpty)
    }

    func testConnectionStateBusyAndLabels() {
        XCTAssertTrue(ConnectionState.waitingForNewton.isBusy); XCTAssertTrue(ConnectionState.reading.isBusy)
        XCTAssertFalse(ConnectionState.done.isBusy); XCTAssertFalse(ConnectionState.failed.isBusy)
        XCTAssertEqual(ConnectionState.reading.label, "Reading (read-only)…")
    }

    func testSelectedSoupsFollowsSettings() {
        let m = AppModel()
        let saved = (m.readNames, m.readCalendar, m.readTodo, m.readNotes)
        defer { (m.readNames, m.readCalendar, m.readTodo, m.readNotes) = saved }
        m.readNames = true; m.readCalendar = false; m.readTodo = true; m.readNotes = false
        XCTAssertEqual(m.selectedSoups, ["Names", "To Do List"])
    }
}

@MainActor
final class AppModelLiveEntryPathTests: XCTestCase {
    /// The path used while reading from a Newton (SessionRunner -> addEntry), including soups that the app does not decode.
    func testUndecodableEntryInAnUndecodedSoupCountsOnce() {
        let m = AppModel()
        m.addEntry(soup: "Calls", value: .null, raw: Data([1, 2, 3]))
        XCTAssertEqual(m.undecodableEntries, 1)
        m.addEntry(soup: "Names", value: .null, raw: Data([1, 2, 3]))
        XCTAssertEqual(m.undecodableEntries, 2)
    }
    func testStoresAreSavedApartInANormalRead() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nb-stores-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = AppModel(); m.runFolder = dir
        m.addEntry(store: "Internal", soup: "Names", value: .null, raw: Data([1]))
        m.addEntry(store: "20Mb Card", soup: "Names", value: .null, raw: Data([2]))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("Names/entry-0001.nsof")), Data([1]))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("store-20Mb Card/Names/entry-0001.nsof")), Data([2]))
    }
    func testDecodedEntryDoesNotCount() {
        let m = AppModel()
        m.addEntry(soup: "Calls", value: .frame([("x", .int(1))]), raw: Data())
        XCTAssertEqual(m.undecodableEntries, 0)
    }
}

@MainActor
final class DeviceInfoBackupTests: XCTestCase {
    func testHardwareIsRestoredFromBackupFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nb-dev-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Info block captured from a real Newton (MessagePad 2000/2100 type), see DeviceHardwareTests in the core tests.
        let hex = "164e402d010000001000300000020002000080000 00e4000000001e00000014000000001000000010 1a6ab8d00000064000000640000000400000003000000000 1a6ab8d0000000b".replacingOccurrences(of: " ", with: "")
        try JSONSerialization.data(withJSONObject: ["infoHex": hex]).write(to: dir.appendingPathComponent("device-info.json"))
        let m = AppModel(); m.loadBackup(dir)
        XCTAssertEqual(m.hardware?.machineType, 0x10003000)
        XCTAssertEqual(m.hardware?.screenHeight, 480)
        XCTAssertEqual(m.hardware?.rawInfo.count, 72)
    }
}

@MainActor
final class PackageListTests: XCTestCase {
    /// Frame shape taken from a real "Packages" entry: pkgRef (type 12) + packageName + _tagList + _uniqueID + _modTime.
    func testReadPackagesFromRealShape() throws {
        func sym(_ s: String) -> [UInt8] { [7, UInt8(s.count)] + Array(s.utf8) }
        var b: [UInt8] = [2, 6, 5]
        for k in ["pkgRef", "packageName", "_tagList", "_uniqueID", "_modTime"] { b += sym(k) }
        let l = 10, k = 20
        b += [12]; b += sym("package"); b += [1, 0, 0, 0, UInt8(l), 0, 0, 0, UInt8(k)]
        b += [UInt8](repeating: 0xAB, count: l + k + 8)
        var name: [UInt8] = []
        for u in "Test Pkg".utf16 { name += [UInt8(u >> 8), UInt8(u & 0xFF)] }
        name += [0, 0]
        b += [8, UInt8(name.count)]; b += name
        b += [5, 0, 10, 0, 0x40, 0, 0x40]
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(b).write(to: dir.appendingPathComponent("entry-0001.nsof"))
        XCTAssertEqual(AppModel.readPackages(in: dir).map(\.name), ["Test Pkg"])
    }
}
