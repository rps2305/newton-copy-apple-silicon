import Foundation
import NewtonCore
import KeyspanTransport

struct RunnerError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// Runs one READ-ONLY dock session on a background thread against real hardware.
final class SessionRunner {
    struct Callbacks {
        var status: (ConnectionState, String) -> Void
        var log: (LogEntry) -> Void
        var owner: (String?, Int?) -> Void
        var hardware: (DeviceHardware) -> Void
        var stores: ([StoreInfo]) -> Void
        var soups: (String, [String]) -> Void
        var entry: (_ store: String, _ soup: String, NSOFValue, Data) -> Void
        /// Full backup only; sent once, however the session ends.
        var report: (BackupReport) -> Void
        var finished: (Error?) -> Void
    }

    private let lock = NSLock()
    private var cancelled = false
    private func isCancelled() -> Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }

    /// Soups never saved by the optional raw save: installed packages (apps, extensions) and system data.
    static let skippedRawSoups: Set<String> = ["Packages", "System"]

    func start(baud: UInt32, firmwarePath: String, readSoups: [String], includeCard: Bool = false, saveOtherSoups: Bool = false, fullBackup: Bool = false, resume: BackupReport? = nil, expectedSerial: String? = nil, callbacks cb: Callbacks) {
        Thread.detachNewThread { [self] in
            do { try run(baud: baud, firmwarePath: firmwarePath, readSoups: readSoups, includeCard: includeCard, saveOtherSoups: saveOtherSoups, fullBackup: fullBackup, resume: resume, expectedSerial: expectedSerial, cb: cb); cb.finished(nil) }
            catch { cb.finished(error) }
        }
    }

    static func firmwareData(configuredPath: String) -> Data? {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("NewtonBridge/usa28x.fw").path
        let candidates = [configuredPath, "firmware/usa28x.fw", support ?? ""].filter { !$0.isEmpty }
        for c in candidates { if let d = FileManager.default.contents(atPath: (c as NSString).expandingTildeInPath) { return d } }
        return nil
    }

    private func run(baud: UInt32, firmwarePath: String, readSoups: [String], includeCard: Bool, saveOtherSoups: Bool, fullBackup: Bool, resume: BackupReport?, expectedSerial: String?, cb: Callbacks) throws {
        // Serial timing matters: keep macOS from throttling this session (App Nap / timer coalescing).
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled], reason: "Newton serial session")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let t0 = Date()
        let logURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NewtonBridge/last-session.log")
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let logFile = FileHandle(forWritingAtPath: logURL.path)
        func log(_ kind: LogEntry.Kind, _ bytes: Data = Data(), _ note: String = "") {
            let e = LogEntry(time: Date().timeIntervalSince(t0), kind: kind, bytes: bytes, note: note)
            cb.log(e)
            logFile?.write(Data(String(format: "%8.3f %@ %@ %@\n", e.time, e.kind.rawValue, e.hex, note).utf8))
        }
        cb.status(.preparingAdapter, "Looking for the Keyspan adapter…")
        let devices = KeyspanTransport.listKeyspanDevices()
        log(.info, Data(), "USB: " + (devices.isEmpty ? "no Keyspan adapter" : devices.joined(separator: ", ")))
        guard !devices.isEmpty else { throw RunnerError("No Keyspan adapter found. Check the USB connection.") }
        if devices.contains(where: { $0.contains("needs firmware") }) {
            guard let fw = Self.firmwareData(configuredPath: firmwarePath) else {
                throw RunnerError("The adapter needs its firmware (usa28x.fw). Set the file in Settings.")
            }
            cb.status(.preparingAdapter, "Loading adapter firmware…")
            try KeyspanTransport.loadFirmwareIfNeeded(fw)
            log(.info, Data(), "Firmware loaded into adapter RAM")
        }
        let transport = try KeyspanTransport(baud: baud)
        defer { transport.close() }
        log(.info, Data(), "Port 1 open at \(baud) 8N1")

        let session = DockSession()
        var explorer: DockExplorer?
        var stage = 0                      // 0 = waiting, 1 = listing, 2 = reading soups, 3 = done
        var soupsByStore: [String: [String]] = [:]
        var dumpQueue: [(store: String, soups: [String])] = []
        var currentSoup = "", currentStore = ""
        var report = resume ?? BackupReport()      // a failed attempt to continue keeps the earlier result
        defer { if fullBackup { report.close(); cb.report(report) } }
        var finished = false
        var ready = false
        var deadline = Date().addingTimeInterval(300)
        var pendingStart: Date?
        var retryAt: Date?
        var retried = false

        func send(_ frames: [Data]) throws { for f in frames { log(.tx, f); try transport.write(f) } }
        func sendPackets(_ ps: [DockPacket]) throws {
            for p in ps { log(.info, Data(), ">> dock \(p.command)"); try send(session.frames(for: p)) }
        }
        func finish() throws {
            try sendPackets([DockPacket(command: .operationDone), DockPacket(command: .disconnect)])
            finished = true
        }
        cb.status(.waitingForNewton, "On the Newton: Extras › Dock › Serial › Connect")

        while !finished && !isCancelled() && Date() < deadline {
            if let t = pendingStart, Date() >= t {
                pendingStart = nil
                log(.info, Data(), ">> dock dsnc")
                try send(session.frames(for: DockPacket(command: .desktopInControl)))
                explorer = DockExplorer(goal: .listSoups, includeCards: includeCard); stage = 1
                cb.status(.reading, "Reading stores and soups (read-only)…")
                try sendPackets(explorer!.start())
            }
            let bytes = try transport.read(timeout: 0.1)
            if bytes.isEmpty { continue }
            log(.rx, bytes)
            let before = session.receivedDataBytes
            let out = session.receive(bytes)
            // A large entry (e.g. a package) can take longer than the stall limit before its packet is complete.
            if ready, session.receivedDataBytes > before { deadline = max(deadline, Date().addingTimeInterval(90)) }
            try send(out.toSend)
            for e in out.events {
                switch e {
                case .linkEstablished: log(.info, Data(), "MNP link established")
                case .linkClosed(let r):
                    log(.info, Data(), "MNP link closed by Newton (reason \(r.map(String.init) ?? "n/a"))")
                    if ready { throw RunnerError("The Newton closed the connection.") }
                case .badFrame: log(.error, Data(), "Frame with bad checksum dropped")
                case .handshakeComplete(let owner):
                    ready = true; deadline = Date().addingTimeInterval(240)
                    cb.status(.connected, "Connected to \(owner ?? "Newton")")
                    cb.owner(owner, nil)
                    pendingStart = Date().addingTimeInterval(0.6)   // let the Newton settle after the password step
                case .received(let p):
                    log(.info, Data(), "<< dock \(p.command) (\(p.payload.count) bytes)")
                    if p.command == .newtonName, let hw = NewtonName(payload: p.payload)?.hardware { 
                        if let expectedSerial, hw.serialHex != expectedSerial {
                            throw RunnerError("This is a different Newton than the one in this backup. Nothing was added.")
                        }
                        cb.hardware(hw)
                    }
                    if p.command == .requestToDock, p.payload.count == 4 {
                        cb.owner(nil, Int(p.payload.last ?? 0))
                    }
                    retryAt = nil
                    if ready { deadline = Date().addingTimeInterval(90) }   // stall limit: reset on every packet, so long reads can finish
                    guard ready, let ex = explorer else { continue }
                    let r = ex.handle(p)
                    for ev in r.events {
                        switch ev {
                        case .stores(let list): cb.stores(list.compactMap { StoreInfo($0) })
                        case .soups(let store, let names):
                            let list = Exporters.items(names).compactMap { $0.textValue }
                            cb.soups(store.trimmingCharacters(in: .whitespaces), list)
                            soupsByStore[store.trimmingCharacters(in: .whitespaces)] = list
                        case .soupStarted(let n): currentSoup = n; report.start(store: currentStore, soup: n); cb.status(.reading, "Reading soup ‘\(n)’…")
                        case .entry(let v, let raw): report.received(decodable: true); cb.entry(currentStore, currentSoup, v, raw)
                        case .entryUndecodable(let raw, let why):
                            log(.error, Data(), "Entry in ‘\(currentSoup)’ not decodable (\(why)); original kept")
                            report.received(decodable: false)
                            cb.entry(currentStore, currentSoup, .null, raw)
                        case .failed(let m):
                            log(.error, Data(), m)
                            guard fullBackup, stage == 2 else { try finish(); break }
                            // One bad soup must not cost the rest: record it and carry on with what is left.
                            report.fail(store: currentStore, message: m)
                            dumpQueue = report.storesToRead.map { (store: $0, soups: report.pending(in: $0)) }
                            if dumpQueue.isEmpty { stage = 3; try finish(); break }
                            let next = dumpQueue.removeFirst()
                            currentStore = next.store
                            explorer = DockExplorer(goal: .dumpSoups(store: next.store, soups: next.soups), includeCards: includeCard)
                            try sendPackets(explorer!.start())
                            continue
                        case .finished:
                            if stage == 1 {
                                // Internal first, then any other store (e.g. a card) that holds a wanted soup.
                                let order = soupsByStore.keys.sorted { a, b in a == "Internal" ? true : (b == "Internal" ? false : a < b) }
                                dumpQueue = order.compactMap { s in
                                    let have = soupsByStore[s] ?? []
                                    var wanted = readSoups.filter { have.contains($0) }
                                    // Optional: also keep every other soup as raw NSOF (read-only; nothing is decoded or shown).
                                    // Internal store only, and never the large app/extension soups or caches (slow, and not user data).
                                    if saveOtherSoups, s == "Internal" {
                                        wanted += have.filter { !readSoups.contains($0) && !Self.skippedRawSoups.contains($0) && !$0.hasPrefix("HTMLCache") }.sorted()
                                    }
                                    return wanted.isEmpty ? nil : (store: s, soups: wanted)
                                }
                                if fullBackup {
                                    if let resume { report = .continuing(resume, with: soupsByStore, cardsIncluded: includeCard) }
                                    else { report.plan(soupsByStore, cardsIncluded: includeCard) }
                                    dumpQueue = report.storesToRead.map { (store: $0, soups: report.pending(in: $0)) }
                                }
                                stage = 2
                            } else { report.finishCurrent() }
                            if stage == 2, !dumpQueue.isEmpty {
                                let next = dumpQueue.removeFirst()
                                log(.info, Data(), "Reading from store ‘\(next.store)’")
                                currentStore = next.store
                                explorer = DockExplorer(goal: .dumpSoups(store: next.store, soups: next.soups), includeCards: includeCard)
                                try sendPackets(explorer!.start())
                            } else { stage = 3; try finish() }
                        }
                    }
                    if !finished { try sendPackets(r.send) }
                }
            }
        }
        if isCancelled() {
            if ready { try? sendPackets([DockPacket(command: .disconnect)]) }
            throw RunnerError("Cancelled.")
        }
        if !finished { throw RunnerError(ready ? "The Newton stopped responding." : "No Newton connected: start Dock › Serial on the Newton and try again.") }
    }
}
