import Foundation
import NewtonCore
import KeyspanTransport

/// WRITES to the Newton: installs one package. Kept apart from the read-only `SessionRunner`. Same sequence as the CLI `install`.
final class InstallRunner {
    private let lock = NSLock()
    private var cancelled = false
    private func isCancelled() -> Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    /// Only has an effect while waiting: once the package is being sent it is not interrupted.
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }

    func start(package: Data, allowedSerials: Set<String>, baud: UInt32, firmwarePath: String,
               status: @escaping (ConnectionState, String) -> Void, finished: @escaping (Error?) -> Void) {
        Thread.detachNewThread { [self] in
            do { try run(package: package, allowedSerials: allowedSerials, baud: baud, firmwarePath: firmwarePath, status: status); finished(nil) }
            catch { finished(error) }
        }
    }

    private func run(package: Data, allowedSerials: Set<String>, baud: UInt32, firmwarePath: String,
                     status: (ConnectionState, String) -> Void) throws {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled], reason: "Newton package install")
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
        let installer = PackageInstaller(package: package)
        var hardware: DeviceHardware?
        var started = false, sending = false
        var allSent: Date?
        var result: Result<Void, RunnerError>?
        var lastAck = Date(), lastProgress = Date(), acked = 0
        let waitUntil = Date().addingTimeInterval(300)
        func send(_ frames: [Data]) throws { for f in frames { try transport.write(f) } }
        func sendPackets(_ ps: [DockPacket]) throws { for p in ps { try send(session.frames(for: p)) } }
        let unknown = "The result is unknown: check Extras on the Newton before trying again."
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
                if let t = allSent { if Date().timeIntervalSince(t) > 120 { throw RunnerError("No answer after sending the package. " + unknown) } }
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
                    try sendPackets(installer.start())
                case .received(let p):
                    if p.command == .newtonName, let hw = NewtonName(payload: p.payload)?.hardware { hardware = hw }
                    guard started, result == nil else { continue }
                    let r = installer.handle(p)
                    for ev in r.events {
                        switch ev {
                        case .requested: break
                        case .loading: sending = true; status(.installing, "Sending the package. Leave the Newton connected…")
                        case .installed: result = .success(())
                        case .failed(let m): result = .failure(RunnerError(m))
                        }
                    }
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
