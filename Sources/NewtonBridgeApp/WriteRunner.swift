import Foundation
import NewtonCore
import KeyspanTransport

/// One thing written to the Newton.
struct WriteTask {
    let start: () -> [DockPacket]
    /// `sending`: the data is on its way. `outcome`: the Newton's final answer.
    let handle: (DockPacket) -> (send: [DockPacket], sending: Bool, outcome: Result<Void, RunnerError>?)

    static func install(_ package: Data) -> WriteTask {
        let installer = PackageInstaller(package: package)
        return WriteTask(start: installer.start, handle: { p in
            let r = installer.handle(p)
            var sending = false, outcome: Result<Void, RunnerError>?
            for e in r.events {
                switch e {
                case .requested: break
                case .loading: sending = true
                case .installed: outcome = .success(())
                case .failed(let m): outcome = .failure(RunnerError(m))
                }
            }
            return (r.send, sending, outcome)
        })
    }

    static func change(_ changer: EntryChanger) -> WriteTask {
        WriteTask(start: changer.start, handle: { p in
            let r = changer.handle(p)
            var sending = false, outcome: Result<Void, RunnerError>?
            for e in r.events {
                switch e {
                case .sending: sending = true
                case .changed: outcome = .success(())
                case .failed(let m): outcome = .failure(RunnerError(m))
                }
            }
            return (r.send, sending, outcome)
        })
    }

    static func addEntry(_ writer: EntryWriter) -> WriteTask {
        WriteTask(start: writer.start, handle: { p in
            let r = writer.handle(p)
            var sending = false, outcome: Result<Void, RunnerError>?
            for e in r.events {
                switch e {
                case .sending: sending = true
                case .added: outcome = .success(())
                case .failed(let m): outcome = .failure(RunnerError(m))
                }
            }
            return (r.send, sending, outcome)
        })
    }
}

/// WRITES to the Newton: runs one `WriteTask`. Kept apart from the read-only `SessionRunner`.
final class WriteRunner {
    private let lock = NSLock()
    private var cancelled = false
    private func isCancelled() -> Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    /// Only has an effect while waiting: once the package is being sent it is not interrupted.
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }

    func start(_ task: WriteTask, allowedSerials: Set<String>, baud: UInt32, firmwarePath: String,
               status: @escaping (ConnectionState, String) -> Void, finished: @escaping (Error?) -> Void) {
        Thread.detachNewThread { [self] in
            do { try run(task, allowedSerials: allowedSerials, baud: baud, firmwarePath: firmwarePath, status: status); finished(nil) }
            catch { finished(error) }
        }
    }

    private func run(_ task: WriteTask, allowedSerials: Set<String>, baud: UInt32, firmwarePath: String,
                     status: (ConnectionState, String) -> Void) throws {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled], reason: "Writing to the Newton")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        status(.preparingAdapter, "Looking for the Keyspan adapter…")
        let devices = KeyspanTransport.listKeyspanDevices()
        guard !devices.isEmpty else { throw RunnerError("No Keyspan adapter found. Nothing was sent.") }
        if devices.contains(where: { $0.contains("needs firmware") }) {
            guard let fw = SessionRunner.firmwareData(configuredPath: firmwarePath) else {
                throw RunnerError("The adapter needs its firmware (usa28x.fw). Nothing was sent.")
            }
            try KeyspanTransport.loadFirmwareIfNeeded(fw)
        }
        let transport = try KeyspanTransport(baud: baud)
        defer { transport.close() }
        let session = DockSession()
        var hardware: DeviceHardware?
        var started = false, sending = false
        var allSent: Date?
        var result: Result<Void, RunnerError>?
        var lastAck = Date(), lastProgress = Date(), acked = 0
        let waitUntil = Date().addingTimeInterval(300)
        func send(_ frames: [Data]) throws { for f in frames { try transport.write(f) } }
        func sendPackets(_ ps: [DockPacket]) throws { for p in ps { try send(session.frames(for: p)) } }
        let unknown = "The result is unknown: check on the Newton before trying again."
        status(.waitingForNewton, "On the Newton: Extras › Dock › Serial › Connect")

        while result == nil {
            if !started {
                if isCancelled() { throw RunnerError("Cancelled. Nothing was sent.") }
                if Date() > waitUntil { throw RunnerError("No Newton connected. Nothing was sent.") }
            }
            let bytes = try transport.read(timeout: 0.1)
            if started, session.hasPendingOutput, Date().timeIntervalSince(lastAck) > 3 {
                try send(session.retransmitFrames()); lastAck = Date()
            }
            if started, Date().timeIntervalSince(lastProgress) > 90 { throw RunnerError("The Newton stopped responding. " + unknown) }
            // Keep-alives count as traffic, so also limit the wait for the answer once the whole package has arrived.
            if sending, !session.hasPendingOutput {
                if let t = allSent { if Date().timeIntervalSince(t) > 120 { throw RunnerError("No answer after sending. " + unknown) } }
                else { allSent = Date() }
            }
            if bytes.isEmpty { continue }
            lastProgress = Date()
            let out = session.receive(bytes)
            try send(out.toSend)
            if session.acknowledgedFrames != acked || !session.hasPendingOutput { acked = session.acknowledgedFrames; lastAck = Date() }
            for e in out.events {
                switch e {
                case .linkClosed:
                    if started, result == nil { throw RunnerError("The Newton closed the connection. " + unknown) }
                case .handshakeComplete:
                    guard !started else { continue }
                    guard let serial = hardware?.serialHex, allowedSerials.contains(serial) else {
                        try send(session.frames(for: DockPacket(command: .disconnect)))
                        throw RunnerError("There is no recent complete backup of this Newton. Nothing was sent.")
                    }
                    started = true; lastProgress = Date()
                    try send(session.frames(for: DockPacket(command: .desktopInControl)))
                    try sendPackets(task.start())
                case .received(let p):
                    if p.command == .newtonName, let hw = NewtonName(payload: p.payload)?.hardware { hardware = hw }
                    guard started, result == nil else { continue }
                    let r = task.handle(p)
                    if r.sending { sending = true; status(.installing, "Sending. Leave the Newton connected…") }
                    if let o = r.outcome { result = o }
                    if !r.send.isEmpty { allSent = nil }      // the answer timer starts again for each request
                    try sendPackets(r.send)
                default: break
                }
            }
        }
        // Give the Newton a moment (it may ask for a restart), then close the dock session.
        let end = Date().addingTimeInterval(4)
        while Date() < end { if let b = try? transport.read(timeout: 0.1), !b.isEmpty { try? send(session.receive(b).toSend) } }
        try? send(session.frames(for: DockPacket(command: .disconnect)))
        try result?.get()
    }
}
