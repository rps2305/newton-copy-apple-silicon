import Foundation

/// Data of the `name` dock packet. Only the parts verified on real hardware are decoded:
/// a 32-bit length, `length` bytes of info struct (kept raw), then the owner name as UTF-16BE.
public struct NewtonName: Equatable {
    public var hardware: DeviceHardware? { DeviceHardware(info: rawInfo) }
    public var rawInfo: Data
    public var ownerName: String

    public init?(payload: Data) {
        let b = [UInt8](payload)
        guard b.count >= 4 else { return nil }
        let infoLen = Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
        let nameStart = 4 + infoLen
        guard nameStart <= b.count else { return nil }
        var units: [UInt16] = []
        var i = nameStart
        while i + 1 < b.count {
            let u = UInt16(b[i]) << 8 | UInt16(b[i + 1])
            if u == 0 { break }
            units.append(u); i += 2
        }
        rawInfo = Data(b[4..<nameStart])
        ownerName = String(decoding: units, as: UTF16.self)
    }
}

/// Hardware description from the 72-byte info structure of the `name` packet: eighteen big-endian 32-bit words
/// (the serial number takes two). Layout as in Apple's Dock documentation and NewtonKit (MIT); the byte count (0x48) and the values
/// were checked against the captured `name` packets of two real Newtons (a MessagePad 2000 type and an eMate type).
public struct DeviceHardware: Equatable {
    public let newtonID, manufacturer, machineType, romVersion, romStage, ramSize: UInt32
    public let screenHeight, screenWidth, patchVersion, osVersion, storeSignature: UInt32
    public let resolutionV, resolutionH, screenDepth, systemFlags: UInt32
    public let serialNumber: UInt64
    /// The 72 raw bytes this was decoded from (kept so a backup can store and re-read them).
    public let rawInfo: Data

    public init?(info: Data) {
        let b = [UInt8](info)
        guard b.count >= 72 else { return nil }
        rawInfo = Data(b[0..<72])
        func w(_ i: Int) -> UInt32 { UInt32(b[i * 4]) << 24 | UInt32(b[i * 4 + 1]) << 16 | UInt32(b[i * 4 + 2]) << 8 | UInt32(b[i * 4 + 3]) }
        newtonID = w(0); manufacturer = w(1); machineType = w(2); romVersion = w(3); romStage = w(4); ramSize = w(5)
        screenHeight = w(6); screenWidth = w(7); patchVersion = w(8); osVersion = w(9); storeSignature = w(10)
        resolutionV = w(11); resolutionH = w(12); screenDepth = w(13); systemFlags = w(14)
        serialNumber = UInt64(w(15)) << 32 | UInt64(w(16))
    }

    /// Machine type names from NewtonKit's GestaltMachineType. nil = code not in that list (never guessed).
    public var modelName: String? {
        switch machineType {
        case 0x10001000: return "MessagePad (original family)"
        case 0x00726377: return "MessagePad 130"
        case 0x10002000: return "Bic prototype"
        case 0x10003000: return "MessagePad 2000 / 2100"
        case 0x10004000: return "eMate 300"
        default: return nil
        }
    }
    public var manufacturerName: String? { manufacturer == 0x01000000 ? "Apple" : (manufacturer == 0x10000100 ? "Sharp" : nil) }
    public var serialHex: String { String(format: "%08X%08X", UInt32(serialNumber >> 32), UInt32(serialNumber & 0xffff_ffff)) }
}
