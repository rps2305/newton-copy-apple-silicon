import Foundation

public enum DockEvent: Equatable {
    case linkEstablished
    case linkClosed(reason: UInt8?)
    case badFrame
    case received(DockPacket)
    case handshakeComplete(owner: String?)
}

/// Sans-IO dock session (desktop side): feed received bytes, get bytes to send and events.
/// Read-only by design: it never issues write/delete commands.
public final class DockSession {
    public struct Output {
        public var toSend: [Data] = []
        public var events: [DockEvent] = []
    }
    public enum SessionType: UInt8 { case settingUp = 1 }

    private var decoder = MNPFrameDecoder()
    private let link = MNPLink()
    private var assembler = DockPacketAssembler()
    private var newtonKey: Data?
    private var stimSent = false
    private var owner: String?
    public private(set) var isReady = false
    public var sessionType: SessionType = .settingUp
    /// New data bytes accepted from the Newton; shows progress inside a large packet.
    public private(set) var receivedDataBytes = 0

    public init() {}

    public func receive(_ data: Data) -> Output {
        var out = Output()
        for item in decoder.push(data) {
            switch item {
            case .badChecksum: out.events.append(.badFrame)
            case .frame(let body):
                guard let packet = MNPPacket(body: body) else { continue }
                let r = link.handle(packet)
                out.toSend += r.outgoing
                for e in r.events {
                    switch e {
                    case .established: out.events.append(.linkEstablished)
                    case .closed(let reason):
                        isReady = false; stimSent = false; newtonKey = nil
                        assembler = DockPacketAssembler()
                        out.events.append(.linkClosed(reason: reason))
                    }
                }
                if let payload = r.payload {
                    receivedDataBytes += payload.count
                    for dp in assembler.push(payload) { handle(dp, into: &out) }
                }
            }
        }
        return out
    }

    /// True while sent frames are still unacknowledged or queued behind the send window.
    public var hasPendingOutput: Bool { link.hasPendingOutput }
    public var acknowledgedFrames: Int { link.acknowledgedFrames }
    /// Unacknowledged frames to resend after a silence (call from the I/O loop on a timer).
    public func retransmitFrames() -> [Data] { link.retransmit() }

    /// Frames for an application-level dock command (use only after `isReady`).
    public func frames(for packet: DockPacket) -> [Data] { link.transfer(packet.encoded()) }

    private func reply(_ p: DockPacket, _ out: inout Output) { out.toSend += frames(for: p) }

    private func handle(_ p: DockPacket, into out: inout Output) {
        out.events.append(.received(p))
        switch p.command {
        case .requestToDock:
            reply(DockPacket(command: .initiateDocking, payload: Data([0, 0, 0, sessionType.rawValue])), &out)
        case .newtonName:
            owner = NewtonName(payload: p.payload)?.ownerName
            reply(DockPacket(command: .desktopInfo, payload: Data(DesktopInfo.payload)), &out)
        case .newtonInfo:
            if p.payload.count >= 12 { newtonKey = Data(p.payload[p.payload.startIndex + 4 ..< p.payload.startIndex + 12]) }
            stimSent = false
            reply(DockPacket(command: .whichIcons, payload: Data([0, 0, 0, 63])), &out)
        case .result:
            if !stimSent && !isReady {
                stimSent = true
                reply(DockPacket(command: .setTimeout, payload: Data([0, 0, 0, 5])), &out)
            }
        case .password:
            guard !isReady, let key = newtonKey, let enc = DockCrypto.encrypt(block: key) else { return }
            reply(DockPacket(command: .password, payload: enc), &out)
            isReady = true
            out.events.append(.handshakeComplete(owner: owner))
        default:
            break
        }
    }
}

enum DesktopInfo {
    /// Desktop info payload (protocol v10, Macintosh, session "setting up", apps list as NSOF).
    /// Same content as used by NewtonKit/zdcl (MIT).
    static let payload: [UInt8] = [
        0, 0, 0, 10,  0, 0, 0, 0,  0x64, 0x23, 0xef, 0x02, 0xfb, 0xcd, 0xc5, 0xa5,  0, 0, 0, 1,  0, 0, 0, 1,
        0x02, 0x05, 0x01, 0x06, 0x03, 0x07, 0x02, 0x69, 0x64, 0x07, 0x04, 0x6e, 0x61, 0x6d, 0x65, 0x07, 0x07,
        0x76, 0x65, 0x72, 0x73, 0x69, 0x6f, 0x6e, 0x00, 0x08, 0x08, 0x38, 0x00, 0x4e, 0x00, 0x65, 0x00, 0x77,
        0x00, 0x74, 0x00, 0x6f, 0x00, 0x6e, 0x00, 0x20, 0x00, 0x43, 0x00, 0x6f, 0x00, 0x6e, 0x00, 0x6e, 0x00,
        0x65, 0x00, 0x63, 0x00, 0x74, 0x00, 0x69, 0x00, 0x6f, 0x00, 0x6e, 0x00, 0x20, 0x00, 0x55, 0x00, 0x74,
        0x00, 0x69, 0x00, 0x6c, 0x00, 0x69, 0x00, 0x74, 0x00, 0x69, 0x00, 0x65, 0x00, 0x73, 0x00, 0x00, 0x00, 0x04,
    ]
}
