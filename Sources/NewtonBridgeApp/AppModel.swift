import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import NewtonCore

@MainActor
final class AppModel: ObservableObject {
    @Published var state: ConnectionState = .idle
    @Published var statusDetail = "Ready. Press ‘Read from Newton’."
    @Published var owner: String?
    @Published var dockProtocolVersion: Int?
    @Published var stores: [StoreInfo] = []
    @Published var soups: [String: [String]] = [:]
    @Published var contacts: [Contact] = []
    @Published var appointments: [CalendarItem] = []
    @Published var todos: [TodoItem] = []
    @Published var notes: [NewtonNote] = []
    @Published var documents: [NewtWorksDocument] = []
    /// The raw To Do List day entries, needed to edit them.
    @Published var todoEntries: [NSOFValue] = []
    @Published var editing: Editing?
    @Published var eventCandidates: [ICSEvent] = []
    struct Editing: Identifiable { let id = UUID(); let soup: String; let original: NSOFValue }
    @Published var log: [LogEntry] = []
    @Published var undecodableEntries = 0
    @Published var lastReadDate: Date?
    @Published var lastBackupFolder: URL?
    @Published var errorMessage: String?

    @AppStorage("baud") var baud = 38400
    /// Years the Newton clock is set behind the Mac (Newton OS 2.x cannot be set to recent years). Only affects the comparison.
    @AppStorage("clockYearOffset") var clockYearOffset = 0
    @AppStorage("includeCard") var includeCard = false
    @AppStorage("readNames") var readNames = true
    @AppStorage("readCalendar") var readCalendar = true
    @AppStorage("readTodo") var readTodo = true
    @AppStorage("readNotes") var readNotes = true
    /// Also save every other soup (Calls, Cities, Prefs, …) as raw NSOF in the backup. Read-only; not decoded.
    @AppStorage("saveOtherSoups") var saveOtherSoups = false
    @Published var savedCounts: [String: Int] = [:]
    /// The data last read from the Newton, shown again at the next start. Separate from the backups, which are never rewritten.
    var currentFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NewtonBridge/Current")
    static let keptSoups = ["Names", "Calendar", "To Do List", "Notes", "NewtWorks"]
    var freshEntries: [String: [Data]] = [:]
    private var requestedSoups: [String] = []
    @Published var backupReport: BackupReport?
    private var fullBackup = false
    var resuming = false
    private var writeFailures: [(store: String, soup: String)] = []
    /// Packages (apps, extensions, patches) found in a loaded backup's Packages folder.
    @Published var installedPackages: [InstalledPackage] = []

    struct InstalledPackage: Identifiable, Equatable {
        let id: Int; let name: String; let size: Int
    }

    /// Reads the package names from saved `Packages` soup entries. Reads only; nothing is decompressed.
    static func readPackages(in dir: URL) -> [InstalledPackage] {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".nsof") }.sorted()
        var out: [InstalledPackage] = []
        for f in files {
            guard let raw = fm.contents(atPath: dir.appendingPathComponent(f).path),
                  let v = try? NSOFDecoder.decode(raw), let name = v["packageName"]?.textValue else { continue }
            // Only real package entries; AutoEntry/FormEntry frames share the name but carry no package data.
            guard case .binary(let d, _)? = v["pkgRef"] else { continue }
            let size = d.count
            out.append(InstalledPackage(id: out.count, name: name, size: size))
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    @Published var lastReadSeconds: Double?
    @Published var clockCheck: ClockCheck?
    /// Per soup: the most recently created entry (highest _uniqueID) and its time stamp. A new item's _modTime is the Newton's clock at creation.
    @Published var hardware: DeviceHardware?
    /// True while the lists come from a backup folder on disk instead of a live read.
    @Published var loadedFromBackup = false
    /// The stores found in a loaded full backup; the lists show one of them at a time.
    @Published var backupSources: [BackupSource] = []
    @Published var backupSource = BackupSource.internalStore

    struct BackupSource: Hashable, Identifiable {
        /// Folder inside the backup ("" is the top, holding the internal store).
        let folder: String
        /// `BACKUP_…` soups: copies found on a card, kept apart from its current data.
        let copies: Bool
        var id: String { folder + (copies ? "|copies" : "") }
        var title: String { (folder.isEmpty ? "Internal" : String(folder.dropFirst("store-".count))) + (copies ? " (BACKUP_ copies)" : "") }
        static let internalStore = BackupSource(folder: "", copies: false)
    }

    static func sources(in backup: URL) -> [BackupSource] {
        let fm = FileManager.default
        var out = [BackupSource.internalStore]
        for f in ((try? fm.contentsOfDirectory(atPath: backup.path)) ?? []).filter({ $0.hasPrefix("store-") }).sorted() {
            let soups = (try? fm.contentsOfDirectory(atPath: backup.appendingPathComponent(f).path)) ?? []
            if soups.contains(where: { !$0.hasPrefix("BACKUP_") && !$0.hasPrefix(".") }) { out.append(BackupSource(folder: f, copies: false)) }
            if soups.contains(where: { $0.hasPrefix("BACKUP_") }) { out.append(BackupSource(folder: f, copies: true)) }
        }
        return out
    }
    @Published var latestCreated: [String: ClockCheck] = [:]
    var latestCreatedID: [String: Int] = [:]
    private var readStart: Date?
    var selectedSoups: [String] {
        [(readNames, "Names"), (readCalendar, "Calendar"), (readTodo, "To Do List"), (readNotes, "Notes")].filter { $0.0 }.map { $0.1 }
    }
    @AppStorage("firmwarePath") var firmwarePath = ""

    private var runner: SessionRunner?
    var runFolder: URL?
    private var entryCounters: [String: Int] = [:]

    /// `quick` reads only Names, Calendar and To Do List (notes are the slowest part); otherwise the Settings selection is used.
    func connectAndRead(quick: Bool = false, fullBackup: Bool = false) {
        guard !state.isBusy else { return }
        let soupsToRead = quick ? ["Names", "Calendar", "To Do List"] : selectedSoups
        readStart = nil; lastReadSeconds = nil; loadedFromBackup = false
        resetResults()
        self.fullBackup = fullBackup
        errorMessage = nil
        start(folder: makeRunFolder(), soups: soupsToRead, quick: quick, includeCard: includeCard)
    }

    /// Reads only what an unfinished full backup is missing, into the same folder.
    func continueBackup() {
        guard !state.isBusy, let report = backupReport, !report.isComplete, let folder = lastBackupFolder else { return }
        // Without the serial number there is no way to tell that this is the same Newton.
        guard let serial = hardware?.serialHex else { errorMessage = "This backup does not say which Newton it came from. Make a new full backup."; return }
        readStart = nil; lastReadSeconds = nil; loadedFromBackup = false; errorMessage = nil
        log = []; entryCounters = [:]; writeFailures = []; fullBackup = true; resuming = true
        // Soups of a card can only be read with the card slot on.
        start(folder: folder, soups: [], quick: false, includeCard: includeCard || report.soups.contains { $0.store != "Internal" },
              resume: report, expectedSerial: serial)
    }

    private func start(folder: URL, soups soupsToRead: [String], quick: Bool, includeCard: Bool, resume: BackupReport? = nil, expectedSerial: String? = nil) {
        runFolder = folder; lastBackupFolder = folder
        let runner = SessionRunner()
        freshEntries = [:]
        requestedSoups = fullBackup ? Self.keptSoups : soupsToRead
        self.runner = runner
        let cb = SessionRunner.Callbacks(
            status: { [weak self] s, d in DispatchQueue.main.async { self?.state = s; self?.statusDetail = d; if s == .reading, self?.readStart == nil { self?.readStart = Date() } } },
            log: { [weak self] e in DispatchQueue.main.async { self?.appendLog(e) } },
            owner: { [weak self] o, v in DispatchQueue.main.async { if let o { self?.owner = o }; if let v { self?.dockProtocolVersion = v } } },
            hardware: { [weak self] h in DispatchQueue.main.async { self?.setHardware(h) } },
            stores: { [weak self] s in DispatchQueue.main.async { self?.stores = s } },
            soups: { [weak self] store, names in DispatchQueue.main.async { self?.soups[store] = names } },
            entry: { [weak self] store, soup, v, raw in DispatchQueue.main.async { self?.addEntry(store: store, soup: soup, value: v, raw: raw) } },
            report: { [weak self] r in DispatchQueue.main.async { self?.setReport(r) } },
            finished: { [weak self] err in DispatchQueue.main.async { self?.finish(error: err) } })
        runner.start(baud: UInt32(baud), firmwarePath: firmwarePath, readSoups: soupsToRead, includeCard: includeCard, saveOtherSoups: saveOtherSoups && !quick, fullBackup: fullBackup, resume: resume, expectedSerial: expectedSerial, callbacks: cb)
    }

    func cancel() { runner?.cancel(); installRunner?.cancel() }
    private var installRunner: WriteRunner?

    /// Serial numbers of the Newtons that have a full backup of every store, started no more than `days` ago.
    /// The age comes from the folder name (the start time), so continuing an old backup does not make it recent.
    static func backedUpSerials(in backups: URL, now: Date = Date(), days: Int = 7) -> Set<String> {
        let fm = FileManager.default
        var out = Set<String>()
        let stamp = DateFormatter(); stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        for name in (try? fm.contentsOfDirectory(atPath: backups.path)) ?? [] {
            let dir = backups.appendingPathComponent(name)
            let report = dir.appendingPathComponent("backup-report.json")
            guard let data = fm.contents(atPath: report.path),
                  let r = try? JSONDecoder().decode(BackupReport.self, from: data), r.isComplete, r.skippedStores.isEmpty,
                  let date = stamp.date(from: name),
                  now.timeIntervalSince(date) < Double(days) * 86_400,
                  let hw = hardware(inBackup: dir) else { continue }
            out.insert(hw.serialHex)
        }
        return out
    }

    private static func hardware(inBackup folder: URL) -> DeviceHardware? {
        guard let d = FileManager.default.contents(atPath: folder.appendingPathComponent("device-info.json").path),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let hex = j["infoHex"] as? String else { return nil }
        let bytes = stride(from: 0, to: hex.count - 1, by: 2).compactMap { i -> UInt8? in
            let s = hex.index(hex.startIndex, offsetBy: i); return UInt8(hex[s..<hex.index(s, offsetBy: 2)], radix: 16) }
        return DeviceHardware(info: Data(bytes))
    }

    private func serialsAllowedToWrite() -> Set<String>? {
        let backups = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NewtonBridge/Backups")
        let serials = Self.backedUpSerials(in: backups)
        if serials.isEmpty { errorMessage = "Make a full backup first: writing needs one from the last 7 days with nothing skipped (turn on the card slot in Settings if a card is inserted)."; return nil }
        return serials
    }

    private func write(_ task: WriteTask, allowed: Set<String>, success: String, then: @escaping () -> Void = {}) {
        errorMessage = nil
        let writer = WriteRunner()
        installRunner = writer
        state = .preparingAdapter
        writer.start(task, allowedSerials: allowed, baud: UInt32(baud), firmwarePath: firmwarePath,
            status: { [weak self] s, d in DispatchQueue.main.async { self?.state = s; self?.statusDetail = d } },
            finished: { [weak self] err in DispatchQueue.main.async {
                self?.installRunner = nil
                if let err { self?.state = .failed; self?.statusDetail = err.localizedDescription; self?.errorMessage = err.localizedDescription }
                else { self?.state = .done; self?.statusDetail = success; then() }
            } })
    }

    /// Adds one new note on the Newton. The sheet that calls this is the confirmation.
    func addNote(_ text: String) {
        guard !state.isBusy else { return }
        guard let writer = EntryWriter(text: text) else { errorMessage = "The note is empty or longer than \(EntryWriter.maxCharacters) characters."; return }
        guard let serials = serialsAllowedToWrite() else { return }
        write(.addEntry(writer), allowed: serials, success: "The note was added. Look in Notes on the Newton.")
    }

    /// Writes the edited fields of one entry back. The sheet that calls this is the confirmation.
    func saveEdit(_ e: Editing, fields: [EditField]) {
        guard !state.isBusy else { return }
        guard let changer = EntryChanger(soup: e.soup, original: e.original, fields: fields) else { errorMessage = "Nothing changed, or a date or number is not readable."; return }
        guard let serials = serialsAllowedToWrite() else { return }
        write(.change(changer), allowed: serials, success: "The change was written and read back from the Newton.") { [weak self] in
            self?.replace(e.original, with: changer.written, soup: e.soup)
            self?.updateKept(e.original, with: changer.written, soup: e.soup)
        }
    }

    /// Shows what was just written without needing a new read.
    func replace(_ old: NSOFValue, with new: NSOFValue, soup: String) {
        switch soup {
        case "Names": if let i = contacts.firstIndex(where: { $0.raw == old }), var c = Contact(new) { c.id = contacts[i].id; contacts[i] = c }
        case "Calendar": if let i = appointments.firstIndex(where: { $0.raw == old }), var c = CalendarItem(new) { c.id = appointments[i].id; appointments[i] = c }
        case "Notes": if let i = notes.firstIndex(where: { $0.raw == old }), var n = NewtonNote(new) { n.id = notes[i].id; notes[i] = n }
        case "To Do List":
            guard let i = todoEntries.firstIndex(of: old) else { return }
            todoEntries[i] = new
            todos = todoEntries.enumerated().flatMap { n, e in TodoItem.items(from: e).map { var t = $0; t.id = "\(n)-\(t.id)"; return t } }
        default: break
        }
    }

    func addEvent(title: String, startMinutes: Int, duration: Int) {
        guard !state.isBusy, let serials = serialsAllowedToWrite() else { return }
        let writer = EntryWriter(newEntry: EntryEdit.newEvent(title: title, startMinutes: startMinutes, duration: duration), soup: "Calendar")
        write(.addEntry(writer), allowed: serials, success: "The event was added. Read again to see it here.")
    }

    /// Adds to the day's existing entry if the last read showed one, otherwise makes a new day.
    func addTodo(_ text: String, day: Date) {
        guard !state.isBusy else { return }
        let c = Calendar.current.dateComponents([.year, .month, .day], from: day)
        guard let dayMinutes = EntryEdit.minutes(fromDateText: String(format: "%04d-%02d-%02d 00:00", c.year!, c.month!, c.day!)),
              let serials = serialsAllowedToWrite() else { return }
        if todoEntries.contains(where: { Exporters.int($0["Date"]) == dayMinutes }) {
            errorMessage = "That day already has to-dos. Adding to an existing day is not supported yet: pick another day, or add it on the Newton."
            return
        }
        let writer = EntryWriter(newEntry: EntryEdit.newTodoDay(text, dayMinutes: dayMinutes), soup: "To Do List")
        write(.addEntry(writer), allowed: serials, success: "The to-do was added. Read again to see it here.")
    }

    func chooseICS() {
        let panel = NSOpenPanel(); panel.prompt = "Choose calendar file"; panel.allowedContentTypes = [.calendarEvent]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), data.count < 5_000_000, let text = String(data: data, encoding: .utf8) else { errorMessage = "Cannot read \(url.lastPathComponent)."; return }
        let found = ICSEvent.parse(text)
        if found.isEmpty { errorMessage = "No single, timed events in \(url.lastPathComponent) (repeating and all-day events are not supported)." }
        eventCandidates = found
    }

    /// Contacts read from a chosen vCard file, waiting for the user to pick one.
    @Published var importCandidates: [VCardContact] = []

    func chooseVCard() {
        let panel = NSOpenPanel(); panel.prompt = "Choose vCard"; panel.allowedContentTypes = [.vCard]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), data.count < 5_000_000,
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { errorMessage = "Cannot read \(url.lastPathComponent)."; return }
        let found = VCardContact.parse(text)
        if found.isEmpty { errorMessage = "No contacts with a person's name in \(url.lastPathComponent)." }
        importCandidates = found
    }

    /// Adds one contact. The sheet that calls this is the confirmation.
    func addContact(_ c: VCardContact) {
        guard !state.isBusy, let serials = serialsAllowedToWrite() else { return }
        write(.addEntry(EntryWriter(contact: c)), allowed: serials, success: "\(c.displayName) was added. Look in Names on the Newton.")
    }

    /// Asks for a package, checks it, asks to confirm, then writes it to the Newton.
    func chooseAndInstallPackage() {
        guard !state.isBusy else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.prompt = "Choose package"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url) else { errorMessage = "Cannot read \(url.lastPathComponent)."; return }
        if let why = PackageInstaller.validate(data) { errorMessage = "Not installed: \(why)."; return }
        guard let serials = serialsAllowedToWrite() else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Install \(url.lastPathComponent) on the Newton?"
        alert.informativeText = "\(data.count) bytes. This writes to the Newton. NewtonBridge cannot check that the package is safe or made for your model, cannot remove it, and cannot restore a backup. Do not use this for system patches unless their author confirms your model."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Install")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        write(.install(data), allowed: serials, success: "The Newton reports the package as installed. Follow any prompts on it.")
    }

    private func setHardware(_ h: DeviceHardware) {
        hardware = h
        // Keep the raw info block next to the entries so a loaded backup can show the device again.
        if let folder = runFolder, !(resuming && FileManager.default.fileExists(atPath: folder.appendingPathComponent("device-info.json").path)) {
            let json: [String: Any] = ["infoHex": h.rawInfo.map { String(format: "%02x", $0) }.joined(), "model": h.modelName ?? "unknown"]
            if let d = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: folder.appendingPathComponent("device-info.json")) }
        }
    }

    /// Replaces the kept copy of the soups that were just read; soups that were not read stay as they were.
    func keep(soups: Set<String>) {
        let fm = FileManager.default
        do {
            for soup in soups where Self.keptSoups.contains(soup) {
                let dir = currentFolder.appendingPathComponent(soup)
                if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                for (i, raw) in (freshEntries[soup] ?? []).enumerated() { try raw.write(to: dir.appendingPathComponent(String(format: "entry-%04d.nsof", i + 1))) }
            }
        } catch { errorMessage = "The data could not be kept for next time: \(error.localizedDescription)" }
        freshEntries = [:]
    }

    /// After an edit was written to the Newton, the kept copy follows.
    func updateKept(_ old: NSOFValue, with new: NSOFValue, soup: String) {
        let dir = currentFolder.appendingPathComponent(soup)
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
            let url = dir.appendingPathComponent(f)
            guard let raw = FileManager.default.contents(atPath: url.path), (try? NSOFDecoder.decode(raw)) == old else { continue }
            do { try NSOFEncoder.encode(new).write(to: url) } catch { errorMessage = error.localizedDescription }
            return
        }
    }

    /// At start: the kept data, or, the first time, the newest backup on disk.
    func loadSaved() {
        let fm = FileManager.default
        if fm.fileExists(atPath: currentFolder.path) {
            loadBackup(currentFolder)
            loadedFromBackup = false; lastBackupFolder = nil; owner = nil
            let empty = ((try? fm.contentsOfDirectory(atPath: currentFolder.path)) ?? []).isEmpty
            if empty { lastReadDate = nil }
            statusDetail = empty ? "Ready. Press ‘Read from Newton’." : "Showing the data of the last read" + (lastReadDate.map { " (\($0.formatted(date: .abbreviated, time: .shortened)))" } ?? "") + "."
            return
        }
        let backups = currentFolder.deletingLastPathComponent().appendingPathComponent("Backups")
        let newest = ((try? fm.contentsOfDirectory(atPath: backups.path)) ?? []).sorted(by: >)
            .first { fm.fileExists(atPath: backups.appendingPathComponent($0 + "/Names").path) }
        if let newest { loadBackup(backups.appendingPathComponent(newest)) }
    }

    /// Fresh start: forgets the data shown in the app. Backups and the Newton are not touched.
    func wipeKept() {
        guard !state.isBusy else { return }
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: currentFolder.path) { try fm.removeItem(at: currentFolder) }
            // An empty folder, so the next start stays empty instead of picking up a backup.
            try fm.createDirectory(at: currentFolder, withIntermediateDirectories: true)
        } catch { errorMessage = "The data could not be wiped: \(error.localizedDescription)"; return }
        resetResults()
        freshEntries = [:]; owner = nil; dockProtocolVersion = nil; lastReadDate = nil; lastReadSeconds = nil; lastBackupFolder = nil; loadedFromBackup = false
        state = .idle; statusDetail = "Wiped. Press ‘Read from Newton’."
    }

    /// Loads a previous read (folder of <soup>/entry-NNNN.nsof) from disk; no Newton needed, nothing is written.
    func loadBackup(_ folder: URL, source: BackupSource = .internalStore) {
        resetResults(); runFolder = nil; loadedFromBackup = true
        backupSources = Self.sources(in: folder); backupSource = source
        let base = source.folder.isEmpty ? folder : folder.appendingPathComponent(source.folder)
        let prefix = source.copies ? "BACKUP_" : ""
        let fm = FileManager.default
        for soup in ["Names", "Calendar", "To Do List", "Notes", "NewtWorks"] {
            let dir = base.appendingPathComponent(prefix + soup)
            let files = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".nsof") }.sorted()
            for f in files {
                guard let raw = fm.contents(atPath: dir.appendingPathComponent(f).path) else { continue }
                addEntry(soup: soup, value: (try? NSOFDecoder.decode(raw)) ?? .null, raw: raw)
            }
        }
        backupReport = fm.contents(atPath: folder.appendingPathComponent("backup-report.json").path)
            .flatMap { try? JSONDecoder().decode(BackupReport.self, from: $0) }
        installedPackages = Self.readPackages(in: base.appendingPathComponent(prefix + "Packages"))
        if let d = fm.contents(atPath: folder.appendingPathComponent("device-info.json").path),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let hex = j["infoHex"] as? String {
            let bytes = stride(from: 0, to: hex.count - 1, by: 2).compactMap { i -> UInt8? in
                let s = hex.index(hex.startIndex, offsetBy: i); return UInt8(hex[s..<hex.index(s, offsetBy: 2)], radix: 16) }
            hardware = DeviceHardware(info: Data(bytes))
        }
        lastBackupFolder = folder; lastReadDate = (try? fm.attributesOfItem(atPath: folder.path)[.modificationDate]) as? Date
        owner = owner ?? "backup"; statusDetail = "Loaded \(source.title) from a backup on disk (not from a Newton)."
    }

    func chooseBackup() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
        p.directoryURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NewtonBridge/Backups")
        if p.runModal() == .OK, let u = p.url { loadBackup(u) }
    }

    private func resetResults() {
        stores = []; soups = [:]; contacts = []; appointments = []; todos = []; notes = []; documents = []; todoEntries = []; editing = nil; log = []; undecodableEntries = 0
        entryCounters = [:]; savedCounts = [:]; installedPackages = []; hardware = nil; clockCheck = nil; latestCreated = [:]; latestCreatedID = [:]
        backupSources = []; backupSource = .internalStore
        backupReport = nil; fullBackup = false; resuming = false; writeFailures = []
    }

    func setReport(_ report: BackupReport) {
        var r = report
        for f in writeFailures { r.writeFailed(store: f.store, soup: f.soup) }
        backupReport = r
        guard let folder = runFolder else { return }
        if resuming { setAsideStaleFiles(of: r, in: folder) }
        do {
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            try e.encode(r).write(to: folder.appendingPathComponent("backup-report.json"))
        } catch { errorMessage = "The backup report could not be saved: \(error.localizedDescription)" }
    }

    private func appendLog(_ e: LogEntry) {
        log.append(e)
        if log.count > 6000 { log.removeFirst(1000) }
    }

    /// A soup that turned out empty when read again must not keep the files of the interrupted attempt.
    private func setAsideStaleFiles(of report: BackupReport, in folder: URL) {
        let fm = FileManager.default
        func safe(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "_") }
        for s in report.soups where s.status == .saved && s.entries == 0 {
            let dir = folder.appendingPathComponent(s.store == "Internal" ? safe(s.soup) : "store-\(safe(s.store))/\(safe(s.soup))")
            guard fm.fileExists(atPath: dir.path) else { continue }
            let aside = folder.appendingPathComponent("interrupted/\(UUID().uuidString.prefix(8))-\(safe(s.soup))")
            do {
                try fm.createDirectory(at: aside.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: dir, to: aside)
            } catch { errorMessage = "Old files of \(s.soup) could not be set aside: \(error.localizedDescription)" }
        }
    }

    func addEntry(store: String = "Internal", soup: String, value: NSOFValue, raw: Data) {
        // Preserve the original bytes first.
        if runFolder != nil, Self.keptSoups.contains(soup) { freshEntries[soup, default: []].append(raw) }
        if let folder = runFolder {
            // Each store is kept apart: Internal at the top (where "Load backup…" looks), others in their own folder.
            func safe(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "_") }
            let other = store != "Internal"
            let dir = folder.appendingPathComponent(other ? "store-\(safe(store))/\(safe(soup))" : safe(soup))
            let key = other ? "\(store)/\(soup)" : soup
            let n = (entryCounters[key] ?? 0) + 1
            entryCounters[key] = n; savedCounts[key] = n
            do {
                // Continuing: set the interrupted attempt aside, so old and new entries are never mixed.
                if resuming, n == 1, FileManager.default.fileExists(atPath: dir.path) {
                    let aside = folder.appendingPathComponent("interrupted/\(UUID().uuidString.prefix(8))-\(safe(key))")
                    try FileManager.default.createDirectory(at: aside.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: dir, to: aside)
                }
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try raw.write(to: dir.appendingPathComponent(String(format: "entry-%04d.nsof", n)))
            } catch {
                writeFailures.append((store, soup))
                appendLog(LogEntry(time: log.last?.time ?? 0, kind: .error, bytes: Data(), note: "Could not save an entry of \(soup): \(error.localizedDescription)"))
            }
        }
        if let id = Exporters.int(value["_uniqueID"]), let m = Exporters.int(value["_modTime"]), id > (latestCreatedID[soup] ?? -1) {
            latestCreatedID[soup] = id; latestCreated[soup] = ClockCheck(newestMinutes: m, soup: soup, yearOffset: clockYearOffset)
        }
        if let m = Exporters.int(value["_modTime"]), m > (clockCheck?.newestMinutes ?? 0) { clockCheck = ClockCheck(newestMinutes: m, soup: soup, yearOffset: clockYearOffset) }
        switch soup {
        // _uniqueID is only unique per store/soup (internal and card can repeat it), so list ids are made unique here.
        case "Names": if var c = Contact(value) { c.id = contacts.count; contacts.append(c) }
        case "Calendar": if var c = CalendarItem(value) { c.id = appointments.count; appointments.append(c) }
        case "To Do List":
            guard case .frame = value else { break }
            let position = todoEntries.count
            todoEntries.append(value)
            todos.append(contentsOf: TodoItem.items(from: value).map { var t = $0; t.id = "\(position)-\(t.id)"; return t })
        case "Notes": if var n = NewtonNote(value) { n.id = notes.count; notes.append(n) }
        case "NewtWorks": if var d = NewtWorksDocument(value) { d.id = documents.count; documents.append(d) }
        default: break   // soups the app does not decode are only kept as raw bytes
        }
        if case .null = value, soup != "Notes" { undecodableEntries += 1 }
    }

    private func finish(error: Error?) {
        runner = nil
        if let error {
            state = .failed; statusDetail = error.localizedDescription; errorMessage = error.localizedDescription
        } else {
            state = .done; lastReadDate = Date()
            statusDetail = fullBackup && backupReport?.isComplete != true ? "Backup finished but is incomplete: see the list below." : "Read complete"
            lastReadSeconds = readStart.map { Date().timeIntervalSince($0) }
            if resuming { freshEntries = [:] } else { keep(soups: Set(requestedSoups).union(freshEntries.keys)) }
            // Automatic clock check on every read: re-evaluate against the Mac clock at the end of the sync.
            for (soup, c) in latestCreated.sorted(by: { $0.key < $1.key }) {
                let days = c.ageSeconds / 86_400
                appendLog(LogEntry(time: log.last?.time ?? 0, kind: .info, bytes: Data(), note: "Clock check: latest created in \(soup): \(c.newest.formatted(newtonStyle(.abbreviated, .shortened))), \(days) days before this Mac's date"))
            }
            if let c = clockCheck {
                clockCheck = ClockCheck(newestMinutes: c.newestMinutes, soup: c.soup, yearOffset: clockYearOffset)
                appendLog(LogEntry(time: log.last?.time ?? 0, kind: .info, bytes: Data(), note: "Clock check: " + clockCheck!.verdict))
            }
        }
    }

    private func makeRunFolder() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NewtonBridge/Backups", isDirectory: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let dir = base.appendingPathComponent(f.string(from: Date()))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: Export

    func exportContacts(vcard: Bool) {
        let entries = contacts.map { $0.raw }
        save(data: Data((vcard ? Exporters.vCards(entries) : Exporters.contactsCSV(entries)).utf8), name: vcard ? "contacts.vcf" : "contacts.csv")
    }
    func exportCalendar() { save(data: Data(Exporters.iCalendar(appointments.map { $0.raw }).utf8), name: "calendar.ics") }
    func exportTodos() {
        var md = "# To Do List\n\n"
        for t in todos.sorted(by: { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }) {
            md += "- [\(t.done ? "x" : " ")] \(t.text)\(t.priority > 0 ? " (priority \(t.priority))" : "")\n"
        }
        save(data: Data(md.utf8), name: "todo.md")
    }
    func exportChecklists() {
        var md = "# Checklists\n\n"
        for n in notes where n.hasChecklist {
            md += "## \(n.displayTitle)\n\n"
            for l in n.lines { md += String(repeating: "  ", count: l.level) + "- " + (l.done.map { $0 ? "[x] " : "[ ] " } ?? "") + l.text + "\n" }
            md += "\n"
        }
        save(data: Data(md.utf8), name: "checklists.md")
    }
    /// Writes every export format into a folder the user chooses (contacts, calendar, to-dos, notes, checklists).
    func exportAll() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Export here"
        guard p.runModal() == .OK, let dir = p.url else { return }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let out = dir.appendingPathComponent("NewtonBridge-export-\(stamp)")
        do {
            try exportEverything(to: out)
            NSWorkspace.shared.activateFileViewerSelecting([out])
        } catch { errorMessage = error.localizedDescription }
    }

    /// A loaded full backup with several stores gets one folder per store; otherwise the lists on screen are written.
    func exportEverything(to out: URL) throws {
        guard loadedFromBackup, backupSources.count > 1, let backup = lastBackupFolder else { try writeExports(to: out); return }
        for source in backupSources {
            let other = AppModel()          // leaves what is on screen as it is
            other.loadBackup(backup, source: source)
            try other.writeExports(to: out.appendingPathComponent(source.title.replacingOccurrences(of: "/", with: "_")))
        }
    }

    private func writeExports(to out: URL) throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let contactsRaw = contacts.map { $0.raw }
        try Data(Exporters.vCards(contactsRaw).utf8).write(to: out.appendingPathComponent("contacts.vcf"))
        try Data(Exporters.contactsCSV(contactsRaw).utf8).write(to: out.appendingPathComponent("contacts.csv"))
        try Data(Exporters.iCalendar(appointments.map { $0.raw }).utf8).write(to: out.appendingPathComponent("calendar.ics"))
        var md = "# To Do List\n\n"
        for t in todos.sorted(by: { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }) {
            md += "- [\(t.done ? "x" : " ")] \(t.text)\(t.priority > 0 ? " (priority \(t.priority))" : "")\n"
        }
        try Data(md.utf8).write(to: out.appendingPathComponent("todo.md"))
        try Data(Exporters.notesMarkdown(notes.map { $0.raw }).utf8).write(to: out.appendingPathComponent("notes.md"))
        var cl = "# Checklists\n\n"
        for n in notes where n.hasChecklist {
            cl += "## \(n.displayTitle)\n\n"
            for l in n.lines { cl += String(repeating: "  ", count: l.level) + "- " + (l.done.map { $0 ? "[x] " : "[ ] " } ?? "") + l.text + "\n" }
            cl += "\n"
        }
        try Data(cl.utf8).write(to: out.appendingPathComponent("checklists.md"))
        // Numbered, because database titles repeat ("Untitled Database").
        for (i, d) in documents.filter({ $0.kind == .database }).enumerated() {
            let name = "database-\(i + 1)-\(d.title.replacingOccurrences(of: "/", with: "_")).csv"
            try Data(d.csv.utf8).write(to: out.appendingPathComponent(name))
        }
    }

    func exportDatabase(_ d: NewtWorksDocument) {
        save(data: Data(d.csv.utf8), name: d.title.replacingOccurrences(of: "/", with: "_") + ".csv")
    }
    func exportNotes() { save(data: Data(Exporters.notesMarkdown(notes.map { $0.raw }).utf8), name: "notes.md") }
    func exportLog() {
        let text = log.map { String(format: "%8.3f %-4@ %@ %@", $0.time, $0.kind.rawValue, $0.hex, $0.note) }.joined(separator: "\n")
        save(data: Data(text.utf8), name: "newton-session.log")
    }

    private func save(data: Data, name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        if panel.runModal() == .OK, let url = panel.url {
            do { try data.write(to: url) } catch { errorMessage = error.localizedDescription }
        }
    }
}
