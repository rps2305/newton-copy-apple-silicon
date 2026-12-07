/// CRC-16 used by MNP framing (polynomial x^16 + x^15 + x^2 + 1, reflected 0xA001, init 0).
public enum CRC16 {
    public static func update(_ crc: UInt16, _ byte: UInt8) -> UInt16 {
        var c = crc ^ UInt16(byte)
        for _ in 0..<8 { c = (c & 1) != 0 ? (c >> 1) ^ 0xA001 : c >> 1 }
        return c
    }
    public static func checksum<S: Sequence>(_ bytes: S) -> UInt16 where S.Element == UInt8 {
        bytes.reduce(UInt16(0)) { update($0, $1) }
    }
}
