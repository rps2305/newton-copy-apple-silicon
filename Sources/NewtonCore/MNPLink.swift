import Foundation

/// Sans-IO MNP link state machine for the *responder* role (the desktop answering a Newton).
public final class MNPLink {
    public enum State: Equatable { case idle, awaitingAck, connected }
    public enum Event: Equatable { case established, closed(reason: UInt8?) }
    public struct Result {
        public var outgoing: [Data] = []
        public var payload: Data?
        public var events: [Event] = []
    }

    public private(set) var state: State = .idle
    public private(set) var negotiated: MNPPacket.LinkRequest?
    private var rxSequence: UInt8 = 1
    private var txSequence: UInt8 = 1
    private var credit: UInt8 = 8
    /// Receive credit from the Newton's last acknowledgement: how many frames it can take beyond the acknowledged one (0 = stop).
    private var peerCredit = 8
    /// Counts frames newly acknowledged; a sender that sees no change for a while must resend.
    public private(set) var acknowledgedFrames = 0
    // Sender side (go-back-N): frames wait in `pendingFrames` until the window has room; `unackedFrames` are kept until acknowledged so they can be resent.
    private var pendingFrames: [(seq: UInt8, frame: Data)] = []
    private var unackedFrames: [(seq: UInt8, frame: Data)] = []
    private var windowSize: Int { Int(max(1, min(negotiated?.maxOutstanding ?? 8, 8))) }
    /// True while frames are waiting to be sent or to be acknowledged.
    public var hasPendingOutput: Bool { !pendingFrames.isEmpty || !unackedFrames.isEmpty }

    public init() {}

    public func handle(_ packet: MNPPacket) -> Result {
        var r = Result()
        switch packet {
        case .linkRequest(let req):
            guard req.fixedFieldFrames else { return r }   // only the optimized data phase is implemented
            rxSequence = 1; txSequence = 1; credit = req.maxOutstanding; pendingFrames = []; unackedFrames = []; peerCredit = Int(req.maxOutstanding)
            negotiated = req
            state = .awaitingAck
            // Responding LR echoes the negotiated parameters.
            if let body = MNPPacket.linkRequest(req).encodedBody() { r.outgoing.append(MNPFrame.encode(body: body)) }
        case .linkAcknowledgement(let ackSeq, let newCredit):
            if state == .awaitingAck { state = .connected; r.events.append(.established) }
            // Cumulative acknowledgement: everything up to and including ackSeq (sequence arithmetic modulo 256).
            let before = unackedFrames.count
            unackedFrames.removeAll { ackSeq &- $0.seq < 128 }
            acknowledgedFrames += before - unackedFrames.count
            peerCredit = Int(newCredit)
            r.outgoing += releasePending()
        case .linkTransfer(let seq, let data):
            guard state != .idle else { return r }
            if state == .awaitingAck { state = .connected; r.events.append(.established) }
            // Go-back-N receiver: only a frame in sequence is accepted and acknowledged. A frame *ahead* of the expected number means an
            // earlier one was lost (bad checksum): it is neither delivered nor acknowledged, so the Newton's retransmission timer resends from the
            // missing number. A frame *behind* is a duplicate (our ack was lost): re-acknowledge it, deliver nothing.
            let ahead = seq &- rxSequence
            if ahead == 0 { rxSequence &+= 1; r.payload = data }
            if ahead == 0 || ahead >= 128 {
                if let b = MNPPacket.linkAcknowledgement(sequence: seq, credit: credit).encodedBody() {
                    r.outgoing.append(MNPFrame.encode(body: b))
                }
            }
        case .linkDisconnect(let reason):
            state = .idle
            r.events.append(.closed(reason: reason))
        }
        return r
    }

    /// Wrap application data into LT frames (max info length respected). Returns the frames the window allows now; the rest follow as
    /// acknowledgements arrive (they are returned by `handle`). Small packets, as in all reads, fit in the window and behave as before.
    public func transfer(_ data: Data) -> [Data] {
        let chunk = max(1, negotiated?.effectiveMaxInfoLength ?? 256)
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunk, data.count)
            let body = MNPPacket.linkTransfer(sequence: txSequence, data: data[offset..<end]).encodedBody()!
            pendingFrames.append((txSequence, MNPFrame.encode(body: body)))
            txSequence &+= 1
            offset = end
        }
        return releasePending()
    }

    private func releasePending() -> [Data] {
        var out: [Data] = []
        while !pendingFrames.isEmpty && unackedFrames.count < min(windowSize, peerCredit) {
            let f = pendingFrames.removeFirst()
            unackedFrames.append(f); out.append(f.frame)
        }
        return out
    }

    /// Frames sent but not yet acknowledged, to be resent after a timeout (go-back-N).
    /// With zero credit only the oldest frame is resent, as a probe in case the acknowledgement that reopens the window was lost.
    public func retransmit() -> [Data] { unackedFrames.prefix(max(1, peerCredit)).map { $0.frame } }
}
