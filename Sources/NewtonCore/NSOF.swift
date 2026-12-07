import Foundation

/// Newton Streamed Object Format value.
public indirect enum NSOFValue: Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case character(UInt16)
    case string(String)
    case symbol(String)
    case array([NSOFValue], classSymbol: String?)
    case frame([(key: String, value: NSOFValue)])
    case binary(Data, classSymbol: String?)
    case immediate(UInt32)

    public static func == (a: NSOFValue, b: NSOFValue) -> Bool {
        switch (a, b) {
        case (.null, .null): return true
        case let (.bool(x), .bool(y)): return x == y
        case let (.int(x), .int(y)): return x == y
        case let (.character(x), .character(y)): return x == y
        case let (.string(x), .string(y)): return x == y
        case let (.symbol(x), .symbol(y)): return x == y
        case let (.array(x, cx), .array(y, cy)): return x == y && cx == cy
        case let (.frame(x), .frame(y)): return x.count == y.count && zip(x, y).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        case let (.binary(x, cx), .binary(y, cy)): return x == y && cx == cy
        case let (.immediate(x), .immediate(y)): return x == y
        default: return false
        }
    }

    /// Text of string-like values. Newton stores many text fields as binary objects whose class is the
    /// field type (e.g. "company", "workPhone"); these are UTF-16BE and NUL-terminated.
    public var textValue: String? {
        switch self {
        case .string(let s): return s
        case .symbol(let s): return s
        case .binary(let d, _):
            let b = [UInt8](d)
            guard b.count >= 2, b.count % 2 == 0, b[b.count - 1] == 0, b[b.count - 2] == 0 else { return nil }
            var i = 0
            while i + 3 < b.count {
                let u = UInt16(b[i]) << 8 | UInt16(b[i + 1])
                if u < 0x20 && u != 0x0A && u != 0x0D && u != 0x09 { return nil }
                i += 2
            }
            return NSOFDecoder.utf16String(d)
        default: return nil
        }
    }

    public subscript(key: String) -> NSOFValue? {
        if case .frame(let slots) = self { return slots.first { $0.key == key }?.value }
        return nil
    }
}

public enum NSOFError: Error, Equatable { case failedAt(offset: Int, reason: String), truncated, unsupportedVersion(UInt8), badType(UInt8), badPrecedent(Int) }

/// Decoder for NSOF version 2 data (as found in dock packet payloads).
public struct NSOFDecoder {
    private let bytes: [UInt8]
    private var pos = 0
    private var precedents: [NSOFValue] = []
    /// Set when something cannot be written back as it was read (large binaries, classes that are not symbols).
    private var lossy = false

    public static func canRewrite(_ data: Data) -> Bool {
        var d = NSOFDecoder(data)
        guard d.bytes.first == 2 else { return false }
        d.pos = 1
        return (try? d.object()) != nil && !d.lossy
    }

    public init(_ data: Data) { bytes = [UInt8](data) }

    public static func decode(_ data: Data) throws -> NSOFValue {
        var d = NSOFDecoder(data)
        guard let v = d.bytes.first else { throw NSOFError.truncated }
        guard v == 2 else { throw NSOFError.unsupportedVersion(v) }
        d.pos = 1
        do { return try d.object() } catch { throw NSOFError.failedAt(offset: d.pos, reason: "\(error)") }
    }

    private mutating func byte() throws -> UInt8 {
        guard pos < bytes.count else { throw NSOFError.truncated }
        defer { pos += 1 }
        return bytes[pos]
    }
    private mutating func xlong() throws -> Int {
        let b = try byte()
        if b < 255 { return Int(b) }
        var v = 0
        for _ in 0..<4 { v = v << 8 | Int(try byte()) }
        return v
    }
    private mutating func take(_ n: Int) throws -> [UInt8] {
        guard n >= 0, pos + n <= bytes.count else { throw NSOFError.truncated }
        defer { pos += n }
        return Array(bytes[pos..<pos + n])
    }
    private mutating func reserve() -> Int { precedents.append(.null); return precedents.count - 1 }

    private mutating func symbolName() throws -> String {
        let t = try byte()
        if t == 7 {
            let idx = reserve()
            let n = try xlong()
            let s = String(decoding: try take(n), as: UTF8.self)
            precedents[idx] = .symbol(s)
            return s
        }
        if t == 9 {
            let i = try xlong()
            guard i < precedents.count, case .symbol(let s) = precedents[i] else { throw NSOFError.badPrecedent(i) }
            return s
        }
        throw NSOFError.badType(t)
    }

    private mutating func object() throws -> NSOFValue {
        let t = try byte()
        switch t {
        case 0:
            let ref = try xlong()
            if ref == 0x1A { return .null }
            if ref == 0x12 { return .bool(true) }
            if ref & 3 == 0 { return .int(Int(Int32(truncatingIfNeeded: ref)) >> 2) }
            return .immediate(UInt32(truncatingIfNeeded: ref))
        case 1: return .character(UInt16(try byte()))
        case 2: let h = UInt16(try byte()), l = UInt16(try byte()); return .character(h << 8 | l)
        case 12:
            lossy = true
            // Large binary (compressed store object). Layout measured on 21 real package entries:
            // class, compressed byte, length L (4 BE), K (4 BE, compressor-name length), then L+K+8 more bytes.
            // Kept as raw bytes (not decompressed).
            let idx = reserve()
            let cls = try classSymbol()
            let flag = try byte()
            let lenBytes = try take(8)
            let l = lenBytes[0..<4].reduce(0) { $0 << 8 | Int($1) }
            let k = lenBytes[4..<8].reduce(0) { $0 << 8 | Int($1) }
            let rest = try take(l + k + 8)
            let v = NSOFValue.binary(Data([flag] + lenBytes + rest), classSymbol: cls)
            precedents[idx] = v; return v
        case 3:
            let idx = reserve()
            let n = try xlong()
            let cls = try classSymbol()
            let raw = Data(try take(n))
            // Strings stored as binary objects of class "string" are UTF-16BE, NUL-terminated.
            let v: NSOFValue = cls == "string" ? .string(Self.utf16String(raw)) : .binary(raw, classSymbol: cls)
            precedents[idx] = v; return v
        case 4, 5:
            let idx = reserve()
            let n = try xlong()
            let cls = t == 4 ? try classSymbol() : nil
            var items: [NSOFValue] = []
            for _ in 0..<n { items.append(try object()) }
            let v = NSOFValue.array(items, classSymbol: cls)
            precedents[idx] = v; return v
        case 6:
            let idx = reserve()
            let n = try xlong()
            var keys: [String] = []
            for _ in 0..<n { keys.append(try symbolName()) }
            var slots: [(key: String, value: NSOFValue)] = []
            for k in keys { slots.append((k, try object())) }
            let v = NSOFValue.frame(slots)
            precedents[idx] = v; return v
        case 7:
            let idx = reserve()
            let n = try xlong()
            let v = NSOFValue.symbol(String(decoding: try take(n), as: UTF8.self))
            precedents[idx] = v; return v
        case 8:
            let idx = reserve()
            let n = try xlong()
            let raw = try take(n)
            let v = NSOFValue.string(Self.utf16String(Data(raw)))
            precedents[idx] = v; return v
        case 9:
            let i = try xlong()
            guard i < precedents.count else { throw NSOFError.badPrecedent(i) }
            return precedents[i]
        case 10: return .null
        case 11:
            // Small rect: 4 raw bytes (kept raw; byte-to-edge order not verified).
            let idx = reserve()
            let v = NSOFValue.binary(Data(try take(4)), classSymbol: "smallRect")
            precedents[idx] = v; return v
        default: throw NSOFError.badType(t)
        }
    }

    public static func utf16String(_ raw: Data) -> String {
        let b = [UInt8](raw)
        var units: [UInt16] = []
        var i = 0
        while i + 1 < b.count { units.append(UInt16(b[i]) << 8 | UInt16(b[i + 1])); i += 2 }
        if units.last == 0 { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }

    private mutating func classSymbol() throws -> String? {
        let t = try byte()
        pos -= 1
        if t == 7 || t == 9 { return try symbolName() }
        if try object() != .null { lossy = true }   // class given as another object; not represented
        return nil
    }
}
