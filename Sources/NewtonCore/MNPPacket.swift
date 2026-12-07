import Foundation

/// MNP link-level packets (V.42 Annex A) as used by the Newton serial link.
/// Layout follows the optimized (fixed-field) data phase; verified against captures
/// from an eMate 300 and cross-checked with the MIT-licensed NewtonKit/zdcl sources.
public enum MNPPacket: Equatable {
    case linkRequest(LinkRequest)
    case linkDisconnect(reason: UInt8?)
    case linkTransfer(sequence: UInt8, data: Data)
    case linkAcknowledgement(sequence: UInt8, credit: UInt8)

    public struct LinkRequest: Equatable {
        public var framingMode: UInt8
        public var maxOutstanding: UInt8
        public var maxInfoLength: UInt16
        public var optimization: UInt8
        public init(framingMode: UInt8, maxOutstanding: UInt8, maxInfoLength: UInt16, optimization: UInt8) {
            self.framingMode = framingMode; self.maxOutstanding = maxOutstanding
            self.maxInfoLength = maxInfoLength; self.optimization = optimization
        }
        /// bit 0: 256-byte info field, bit 1: fixed-field LT/LA frames.
        public var fixedFieldFrames: Bool { optimization & 0b10 != 0 }
        public var effectiveMaxInfoLength: Int { optimization & 0b01 != 0 ? 256 : Int(maxInfoLength) }
    }

    public static let linkRequestConstant1: [UInt8] = [0x02]
    public static let linkRequestConstant2: [UInt8] = [1, 6, 1, 0, 0, 0, 0, 0xff]

    public init?(body: [UInt8]) {
        guard body.count >= 2 else { return nil }
        let type = body[1]
        switch type {
        case 1:
            guard body.count >= 24, body[2] == 0x02, Array(body[3...10]) == Self.linkRequestConstant2 else { return nil }
            self = .linkRequest(LinkRequest(framingMode: body[13], maxOutstanding: body[16],
                                            maxInfoLength: UInt16(body[19]) | UInt16(body[20]) << 8,
                                            optimization: body[23]))
        case 2:
            self = .linkDisconnect(reason: body.count > 4 ? body[body.count - 1] : nil)
        case 4:
            guard body.count >= 3 else { return nil }
            self = .linkTransfer(sequence: body[2], data: Data(body[3...]))
        case 5:
            guard body.count >= 4 else { return nil }
            self = .linkAcknowledgement(sequence: body[2], credit: body[3])
        default:
            return nil
        }
    }

    /// Body bytes (without framing). Link Disconnect is not encoded: its layout has not been verified.
    public func encodedBody() -> [UInt8]? {
        switch self {
        case .linkRequest(let r):
            var b: [UInt8] = [1] + Self.linkRequestConstant1 + Self.linkRequestConstant2
            b += [2, 1, r.framingMode, 3, 1, r.maxOutstanding, 4, 2, UInt8(r.maxInfoLength & 0xff), UInt8(r.maxInfoLength >> 8), 8, 1, r.optimization]
            return [UInt8(b.count)] + b
        case .linkTransfer(let seq, let data):
            return [2, 4, seq] + [UInt8](data)
        case .linkAcknowledgement(let seq, let credit):
            return [3, 5, seq, credit]
        case .linkDisconnect:
            return nil
        }
    }
}
