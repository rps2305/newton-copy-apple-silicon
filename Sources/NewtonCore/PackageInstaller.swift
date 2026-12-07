import Foundation

/// WRITES to the Newton: installs one Newton package through the Dock protocol.
/// Sequence as implemented in NewtonKit (MIT, `DockPackageLayer`): desktop in control (`dsnc`, already sent by the handshake), then
/// `rins` (request to install); the Newton answers `dres` 0; `lpkg` carries the package bytes; the Newton answers `dres` (0 = installed); `opdn`.
/// Nothing in the app's read path uses this. The CLI `install` command requires explicit flags.
public final class PackageInstaller {
    public enum Event: Equatable { case requested, loading(bytes: Int), installed, failed(String) }
    private enum Phase { case idle, requested, loading, done }

    public let package: Data
    private var phase: Phase = .idle
    public init(package: Data) { self.package = package }

    /// nil if the bytes look like a Newton package, otherwise the reason it is refused.
    public static func validate(_ d: Data) -> String? {
        guard d.count >= 16, d.count <= 2_000_000 else { return "size \(d.count) bytes is outside 16 B … 2 MB" }
        let magic = String(decoding: d.prefix(8), as: UTF8.self)
        guard magic == "package0" || magic == "package1" else { return "not a Newton package (header ‘\(magic)’)" }
        return nil
    }

    public func start() -> [DockPacket] { phase = .requested; return [DockPacket(command: .requestToInstall)] }

    private func ok(_ p: DockPacket) -> Bool { p.payload.count >= 4 && p.payload.prefix(4).allSatisfy { $0 == 0 } }
    private func code(_ p: DockPacket) -> Int32 {
        guard p.payload.count >= 4 else { return 0 }
        let b = [UInt8](p.payload.prefix(4))
        return Int32(bitPattern: UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
    }

    public func handle(_ p: DockPacket) -> (send: [DockPacket], events: [Event]) {
        switch (phase, p.command) {
        case (.requested, .result):
            guard ok(p) else { phase = .done; return ([], [.failed("Newton refused the install request (error \(code(p)))")]) }
            phase = .loading
            return ([DockPacket(command: .loadPackage, payload: package)], [.requested, .loading(bytes: package.count)])
        case (.loading, .result):
            phase = .done
            guard ok(p) else { return ([DockPacket(command: .operationDone)], [.failed("Newton reported error \(code(p)) while installing")]) }
            return ([DockPacket(command: .operationDone)], [.installed])
        default:
            return ([], [])
        }
    }
}
