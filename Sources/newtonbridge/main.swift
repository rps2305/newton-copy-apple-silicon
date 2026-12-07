import Foundation
import NewtonCore
import KeyspanTransport

func usage() -> Never {
    print("""
    newtonbridge – Newton serial link utility (READ-ONLY)
      newtonbridge devices
      newtonbridge load-firmware <usa28x.fw>
      newtonbridge clock    (read-only: shows the Newton clock next to the Mac clock)
      newtonbridge install <file.pkg> --yes-install --backup-done [--require-machine-type 0x10003000]   (WRITES to the Newton)
      newtonbridge dock | soups | dump <store> <soup> [--out dir]   [--baud 38400] [--seconds 120] [--log file]
    """)
    exit(2)
}

func opt(_ name: String, _ args: [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { usage() }

func hexString(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined(separator: " ") }

switch command {
case "devices":
    let devices = KeyspanTransport.listKeyspanDevices()
    print(devices.isEmpty ? "No Keyspan adapter found" : devices.joined(separator: "\n"))

case "load-firmware":
    guard args.count > 1, let fw = FileManager.default.contents(atPath: args[1]) else { usage() }
    do { print(try KeyspanTransport.loadFirmwareIfNeeded(fw) ? "Firmware loaded; adapter ready" : "Adapter already running firmware") }
    catch { print("Error: \(error)"); exit(1) }

case "scan-baud":
    // newtonbridge scan-baud [--seconds 8] [--rates 9600,19200,38400,57600,115200]
    // Passive: sends nothing. The Newton re-sends its link request every few seconds while waiting at
    // Dock > Connect; only the rate it really uses yields frames with a valid CRC.
    let secs = Double(opt("--seconds", args) ?? "8") ?? 8
    let rates = (opt("--rates", args) ?? "9600,19200,38400,57600,115200").split(separator: ",").compactMap { UInt32($0) }
    print("Listening only (real hardware). Keep the Newton waiting at Dock > Connect.")
    for r in rates {
        let transport: KeyspanTransport
        do { transport = try KeyspanTransport(baud: r) } catch { print("\(r): cannot open (\(error))"); continue }
        var dec = MNPFrameDecoder(); var good = 0, bad = 0, bytes = 0
        let end = Date().addingTimeInterval(secs)
        while Date() < end {
            guard let d = try? transport.read(timeout: 0.2), !d.isEmpty else { continue }
            bytes += d.count
            for o in dec.push(d) { if case .frame = o { good += 1 } else { bad += 1 } }
        }
        transport.close()
        print(String(format: "%7d baud: %4d bytes, %d valid frames, %d bad checksum", r, bytes, good, bad))
    }

case "nsof":
    guard args.count > 1, let d = FileManager.default.contents(atPath: args[1]) else { usage() }
    do { let v = try NSOFDecoder.decode(d); print(v) }
    catch { print("decode error: \(error)"); if case NSOFError.failedAt(let o, _) = error { print(hexString(d[max(0, o - 24) ..< min(d.count, o + 24)])) } }

case "convert":
    // newtonbridge convert <dir with .nsof files> <vcard|ics|md|csv|json> [--out file]
    guard args.count >= 3 else { usage() }
    let dir = URL(fileURLWithPath: args[1])
    let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".nsof") }.sorted()
    var entries: [NSOFValue] = []
    for f in files {
        if let d = FileManager.default.contents(atPath: dir.appendingPathComponent(f).path), let v = try? NSOFDecoder.decode(d) { entries.append(v) }
        else { FileHandle.standardError.write(Data("skipped undecodable \(f)\n".utf8)) }
    }
    let data: Data
    switch args[2] {
    case "vcard": data = Data(Exporters.vCards(entries).utf8)
    case "ics": data = Data(Exporters.iCalendar(entries).utf8)
    case "md": data = Data(Exporters.todoMarkdown(entries).utf8)
    case "notes": data = Data(Exporters.notesMarkdown(entries).utf8)
    case "csv": data = Data(Exporters.contactsCSV(entries).utf8)
    case "json": data = (try? Exporters.json(entries)) ?? Data()
    default: usage()
    }
    if let out = opt("--out", args) { try data.write(to: URL(fileURLWithPath: out)); print("Wrote \(entries.count) entries -> \(out)") }
    else { FileHandle.standardOutput.write(data) }

case "install":
    // WRITES a package to the Newton. Refuses to run without explicit flags; verifies the machine type before sending anything.
    guard args.count >= 2 else { usage() }
    let path = args[1]
    guard let pkgData = FileManager.default.contents(atPath: path) else { print("Cannot read \(path)"); exit(1) }
    if let why = PackageInstaller.validate(pkgData) { print("Refused: \(why)"); exit(1) }
    print("Package: \(path)  (\(pkgData.count) bytes)")
    guard args.contains("--yes-install"), args.contains("--backup-done") else {
        print("Not installing: this WRITES to the Newton. Re-run with --yes-install and --backup-done (a backup exists) to proceed."); exit(1)
    }
    let requireType = opt("--require-machine-type", args).flatMap { UInt32($0.replacingOccurrences(of: "0x", with: ""), radix: 16) }
    let baud = UInt32(opt("--baud", args) ?? "38400") ?? 38400
    var logHandle: FileHandle?
    if let p = opt("--log", args) { FileManager.default.createFile(atPath: p, contents: nil); logHandle = FileHandle(forWritingAtPath: p) }
    let t0 = Date()
    func ilog(_ dir: String, _ d: Data) { logHandle?.write(Data(String(format: "%.3f %@ %@\n", Date().timeIntervalSince(t0), dir, hexString(d)).utf8)) }
    do {
        let transport = try KeyspanTransport(baud: baud)
        defer { transport.close() }
        let session = DockSession()
        let installer = PackageInstaller(package: pkgData)
        var hardware: DeviceHardware?
        var started = false, finished = false, installed = false
        var lastAck = Date(), lastProgress = Date(), ackedSoFar = 0
        let deadline = Date().addingTimeInterval(Double(opt("--seconds", args) ?? "600") ?? 600)
        func send(_ frames: [Data]) throws { for f in frames { ilog("TX", f); try transport.write(f) } }
        func sendPackets(_ ps: [DockPacket]) throws { for p in ps { print(">> \(p.command) (\(p.payload.count) bytes)"); try send(session.frames(for: p)) } }
        print("Port 1 open at \(baud) 8N1. Start Dock > Serial > Connect on the Newton.")
        while Date() < deadline && !finished {
            let bytes = try transport.read(timeout: 0.1)
            // No frame newly acknowledged for 3 s: resend (go-back-N). The Newton repeats its last acknowledgement while it waits,
            // so this must not depend on the line being silent.
            if started, session.hasPendingOutput, Date().timeIntervalSince(lastAck) > 3 {
                let again = session.retransmitFrames()
                if !again.isEmpty { print("no acknowledgement for 3 s: resending \(again.count) frame(s)"); try send(again) }
                lastAck = Date()
            }
            if bytes.isEmpty {
                if started, Date().timeIntervalSince(lastProgress) > 90 { print("No progress for 90 s: stopping."); break }
                continue
            }
            lastProgress = Date()
            ilog("RX", bytes)
            let out = session.receive(bytes)
            try send(out.toSend)
            if session.acknowledgedFrames != ackedSoFar || !session.hasPendingOutput { ackedSoFar = session.acknowledgedFrames; lastAck = Date() }
            for e in out.events {
                switch e {
                case .linkEstablished: print("MNP link established")
                case .linkClosed(let r): print("MNP link closed by Newton (reason: \(r.map(String.init) ?? "n/a"))"); finished = true
                case .badFrame: print("warning: frame with bad checksum dropped")
                case .handshakeComplete(let owner):
                    print("Dock handshake complete. Owner: \(owner ?? "unknown")")
                    guard !started else { continue }
                    if let h = hardware { print("Newton: \(h.modelName ?? "unknown model") (machine type 0x\(String(h.machineType, radix: 16)))") }
                    if let want = requireType, hardware?.machineType != want {
                        print("ABORT: machine type does not match --require-machine-type 0x\(String(want, radix: 16)). Nothing was sent.")
                        try send(session.frames(for: DockPacket(command: .disconnect))); finished = true; continue
                    }
                    started = true
                    try send(session.frames(for: DockPacket(command: .desktopInControl)))
                    try sendPackets(installer.start())
                case .received(let p):
                    if p.command == .newtonName, let hw = NewtonName(payload: p.payload)?.hardware { hardware = hw }
                    guard started else { continue }
                    print("<< \(p.command) (\(p.payload.count) bytes)")
                    let r = installer.handle(p)
                    for ev in r.events {
                        switch ev {
                        case .requested: print("Newton accepted the install request.")
                        case .loading(let n): print("Sending package (\(n) bytes)…")
                        case .installed: print("Newton reports: package installed (result 0)."); installed = true
                        case .failed(let m): print("FAILED: \(m)")
                        }
                    }
                    try sendPackets(r.send)
                    if r.events.contains(where: { if case .installed = $0 { return true }; if case .failed = $0 { return true }; return false }) {
                        // Give the Newton a moment (it may ask for a restart), then close the dock session.
                        let end = Date().addingTimeInterval(4)
                        while Date() < end { let b = try transport.read(timeout: 0.1); if !b.isEmpty { ilog("RX", b); try send(session.receive(b).toSend) } }
                        try send(session.frames(for: DockPacket(command: .disconnect))); finished = true
                    }
                }
            }
        }
        print(installed ? "Done. Follow the prompts on the Newton (a restart may be requested)." : "Finished without a confirmed install.")
        exit(installed ? 0 : 1)
    } catch { print("Error: \(error)"); exit(1) }

case "replay":
    // Offline analysis of a session log: feeds the recorded RX bytes through the protocol stack.
    guard args.count > 1, let text = try? String(contentsOfFile: args[1], encoding: .utf8) else { usage() }
    let session = DockSession()
    var n = 0
    for line in text.split(separator: "\n") {
        let parts = line.split(separator: " ", maxSplits: 2)
        guard parts.count == 3, parts[1] == "RX" else { continue }
        let bytes = Data(parts[2].split(separator: " ").compactMap { UInt8($0, radix: 16) })
        for e in session.receive(bytes).events {
            if case .received(let p) = e {
                n += 1
                var note = ""
                if [.entry, .storeNames, .soupNames].contains(p.command) {
                    do { _ = try NSOFDecoder.decode(p.payload) } catch { note = " NSOF ERROR: \(error)" }
                }
                print("#\(n) \(p.command) \(p.payload.count) bytes\(note)")
                if p.command == .newtonName, let nm = NewtonName(payload: p.payload) {
                    if let h = nm.hardware { print("   owner: \(nm.ownerName) | model: \(h.modelName ?? "unknown") | type 0x\(String(h.machineType, radix: 16)) | ROM 0x\(String(h.romVersion, radix: 16)) | patch \(h.patchVersion) | RAM \(h.ramSize) | screen \(h.screenWidth)x\(h.screenHeight)") }
                }
                if !note.isEmpty { print("   head: \(hexString(p.payload.prefix(64)))") }
            } else if case .badFrame = e { print("bad frame") }
        }
    }

case "dock", "soups", "dump", "clock":
    let baud = UInt32(opt("--baud", args) ?? "38400") ?? 38400
    let seconds = Double(opt("--seconds", args) ?? "120") ?? 120
    var logHandle: FileHandle?
    if let p = opt("--log", args) { FileManager.default.createFile(atPath: p, contents: nil); logHandle = FileHandle(forWritingAtPath: p) }
    let t0 = Date()
    func log(_ dir: String, _ d: Data) {
        logHandle?.write(Data(String(format: "%.3f %@ %@\n", Date().timeIntervalSince(t0), dir, hexString(d)).utf8))
    }
    var explorer: DockExplorer?
    var outDir: URL?
    if command == "soups" { explorer = DockExplorer(goal: .listSoups) }
    if command == "dump" {
        guard args.count >= 3 else { usage() }
        explorer = DockExplorer(goal: .dumpSoups(store: args[1], soups: args[2].components(separatedBy: ",")))
        outDir = URL(fileURLWithPath: opt("--out", args) ?? "export")
    }
    do {
        let transport = try KeyspanTransport(baud: baud)
        defer { transport.close() }
        let session = DockSession()
        print("Port 1 open at \(baud) 8N1. Start Dock > Serial on the Newton. (real hardware, read-only)")
        var started = false, finished = false, entryCount = 0, currentSoup = "", totals: [(String, Int)] = []
        let deadline = Date().addingTimeInterval(seconds)
        func send(_ frames: [Data]) throws { for f in frames { log("TX", f); try transport.write(f) } }
        func sendPackets(_ ps: [DockPacket]) throws { for p in ps { print(">> \(p.command)"); try send(session.frames(for: p)) } }
        func finish() throws {
            try send(session.frames(for: DockPacket(command: .operationDone)))
            try send(session.frames(for: DockPacket(command: .disconnect)))
            finished = true
        }
        while Date() < deadline && !finished {
            let bytes = try transport.read(timeout: 0.1)
            if bytes.isEmpty { continue }
            log("RX", bytes)
            let out = session.receive(bytes)
            try send(out.toSend)
            for e in out.events {
                switch e {
                case .linkEstablished: print("MNP link established")
                case .linkClosed(let r): print("MNP link closed by Newton (reason: \(r.map(String.init) ?? "n/a"))")
                case .badFrame: print("warning: frame with bad checksum dropped")
                case .handshakeComplete(let owner):
                    print("Dock handshake complete. Owner: \(owner ?? "unknown")")
                    if !started {
                        started = true
                        try send(session.frames(for: DockPacket(command: .desktopInControl)))
                        if command == "clock" { print("Asking the Newton for Time() (read-only; nothing is set)."); try sendPackets([ClockQuery.packet()]) }
                        else if let ex = explorer { try sendPackets(ex.start()) }
                        else { try sendPackets([DockPacket(command: .getStoreNames)]) }
                    }
                case .received(let p):
                    guard started else { continue }
                    if command == "clock" {
                        print("<< \(p.command) (\(p.payload.count) bytes) \(hexString(p.payload.prefix(32)))")
                        if p.command == .callResult {
                            if let m = ClockQuery.minutes(fromResultPayload: p.payload) {
                                let nd = Exporters.date(fromNewtonMinutes: m)
                                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; f.timeZone = TimeZone(identifier: "UTC")
                                let mac = DateFormatter(); mac.dateFormat = "yyyy-MM-dd HH:mm"
                                print("Newton clock : \(f.string(from: nd))  (minutes since 1904: \(m))")
                                print("Mac clock    : \(mac.string(from: Date()))  (local)")
                                let diff = Int(Date().timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT()) - nd.timeIntervalSince1970)
                                print("Newton is \(abs(diff) / 86400) days \(abs(diff) % 86400 / 3600) h \(abs(diff) % 3600 / 60) min \(diff >= 0 ? "behind" : "ahead of") the Mac.")
                            } else { print("Could not read an integer time from the reply.") }
                            try finish()
                        } else if p.command == .result { print("The Newton answered with a result code instead (function not available?)."); try finish() }
                        continue
                    }
                    guard let ex = explorer else {
                        print("<< \(p.command) (\(p.payload.count) bytes)")
                        if p.command == .storeNames { try finish() }
                        continue
                    }
                    let r = ex.handle(p)
                    for ev in r.events {
                        switch ev {
                        case .stores(let list):
                            for s in list {
                                if case .string(let n)? = s["name"], case .string(let k)? = s["kind"] {
                                    print("Store: \(n.trimmingCharacters(in: .whitespaces)) [\(k.trimmingCharacters(in: .whitespaces))]")
                                }
                            }
                        case .soups(let store, let names):
                            print("Soups in '\(store.trimmingCharacters(in: .whitespaces))':")
                            if let data = try? JSONSerialization.data(withJSONObject: names.jsonObject, options: [.prettyPrinted, .sortedKeys]),
                               let text = String(data: data, encoding: .utf8) { print(text) }
                        case .soupStarted(let name):
                            if !currentSoup.isEmpty { totals.append((currentSoup, entryCount)) }
                            currentSoup = name; entryCount = 0
                            print("Reading soup '\(name)'...")
                        case .entry(let v, let raw):
                            entryCount += 1
                            if var dir = outDir {
                                dir.appendPathComponent(currentSoup.replacingOccurrences(of: "/", with: "_"))
                                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                                try raw.write(to: dir.appendingPathComponent(String(format: "entry-%04d.nsof", entryCount)))
                                if let j = try? JSONSerialization.data(withJSONObject: v.jsonObject, options: [.prettyPrinted, .sortedKeys]) {
                                    try j.write(to: dir.appendingPathComponent(String(format: "entry-%04d.json", entryCount)))
                                }
                            }
                        case .entryUndecodable(let raw, let reason):
                            entryCount += 1
                            print("warning: entry \(entryCount) of '\(currentSoup)' not decodable (\(reason)); raw saved")
                            if var dir = outDir {
                                dir.appendPathComponent(currentSoup.replacingOccurrences(of: "/", with: "_"))
                                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                                try raw.write(to: dir.appendingPathComponent(String(format: "entry-%04d.nsof", entryCount)))
                            }
                        case .finished:
                            if !currentSoup.isEmpty { totals.append((currentSoup, entryCount)) }
                            for (n, c) in totals { print("  \(n): \(c) entries") }
                            try finish()
                        case .failed(let msg):
                            print("Failed: \(msg)"); try finish()
                        }
                    }
                    try sendPackets(r.send)
                }
            }
        }
        print(finished ? "Session finished." : "Session ended (timeout).")
    } catch { print("Error: \(error)"); exit(1) }

default: usage()
}
