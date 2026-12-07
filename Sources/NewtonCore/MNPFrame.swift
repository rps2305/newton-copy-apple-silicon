import Foundation

/// Start-stop, octet-oriented MNP framing (V.42 Annex A.3):
/// `SYN DLE STX | body (DLE doubled) | DLE ETX | CRC16 (LE) over body + ETX`.
public enum MNPFrame {
    static let syn: UInt8 = 0x16, dle: UInt8 = 0x10, stx: UInt8 = 0x02, etx: UInt8 = 0x03

    public static func encode(body: [UInt8]) -> Data {
        var out: [UInt8] = [syn, dle, stx]
        var crc: UInt16 = 0
        for b in body {
            out.append(b)
            if b == dle { out.append(dle) }
            crc = CRC16.update(crc, b)
        }
        crc = CRC16.update(crc, etx)
        out += [dle, etx, UInt8(crc & 0xff), UInt8(crc >> 8)]
        return Data(out)
    }
}

/// Incremental frame decoder; tolerates arbitrary chunking and garbage between frames.
public struct MNPFrameDecoder {
    public enum Output: Equatable {
        case frame([UInt8])
        case badChecksum([UInt8])
    }
    private enum State { case sync(Int), body, afterDLE, crc1, crc2 }
    private var state: State = .sync(0)
    private var body: [UInt8] = []
    private var rxCRC: UInt16 = 0
    private static let start: [UInt8] = [MNPFrame.syn, MNPFrame.dle, MNPFrame.stx]

    public init() {}

    public mutating func push(_ data: Data) -> [Output] {
        var out: [Output] = []
        for b in data {
            switch state {
            case .sync(let n):
                if b == Self.start[n] { state = n == 2 ? .body : .sync(n + 1); if n == 2 { body = [] } }
                else { state = .sync(b == Self.start[0] ? 1 : 0) }
            case .body:
                if b == MNPFrame.dle { state = .afterDLE } else { body.append(b) }
            case .afterDLE:
                if b == MNPFrame.dle { body.append(b); state = .body }
                else if b == MNPFrame.etx { state = .crc1 }
                else { state = .sync(0) }
            case .crc1:
                rxCRC = UInt16(b); state = .crc2
            case .crc2:
                rxCRC |= UInt16(b) << 8
                let calc = CRC16.update(CRC16.checksum(body), MNPFrame.etx)
                out.append(calc == rxCRC ? .frame(body) : .badChecksum(body))
                state = .sync(0)
            }
        }
        return out
    }
}
