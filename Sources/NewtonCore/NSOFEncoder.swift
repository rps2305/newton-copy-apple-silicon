import Foundation

/// Minimal NSOF v2 encoder (no precedents) for requests the desktop sends, e.g. `ssto`.
public enum NSOFEncoder {
    public static func encode(_ value: NSOFValue) -> Data {
        var out: [UInt8] = [2]
        write(value, &out)
        return Data(out)
    }

    private static func xlong(_ n: Int, _ out: inout [UInt8]) {
        if n < 255 { out.append(UInt8(n)) }
        else { out.append(255); out += [UInt8(n >> 24 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)] }
    }

    private static func write(_ v: NSOFValue, _ out: inout [UInt8]) {
        switch v {
        case .null: out.append(10)
        case .bool(let b): out.append(0); xlong(b ? 0x12 : 0x1A, &out)
        case .int(let i):
            out.append(0)
            xlong(Int(UInt32(bitPattern: Int32(truncatingIfNeeded: i << 2))), &out)
        case .immediate(let r): out.append(0); xlong(Int(r), &out)
        case .character(let c): out.append(2); out += [UInt8(c >> 8), UInt8(c & 0xff)]
        case .symbol(let s): out.append(7); xlong(s.utf8.count, &out); out += Array(s.utf8)
        case .string(let s):
            let units = Array(s.utf16) + [0]
            out.append(8); xlong(units.count * 2, &out)
            for u in units { out += [UInt8(u >> 8), UInt8(u & 0xff)] }
        case .array(let items, let cls):
            out.append(cls == nil ? 5 : 4); xlong(items.count, &out)
            if let cls { write(.symbol(cls), &out) }
            for i in items { write(i, &out) }
        case .frame(let slots):
            out.append(6); xlong(slots.count, &out)
            for s in slots { write(.symbol(s.key), &out) }
            for s in slots { write(s.value, &out) }
        case .binary(let d, let cls) where cls == "smallRect" && d.count == 4:
            out.append(11); out += [UInt8](d)
        case .binary(let d, let cls):
            out.append(3); xlong(d.count, &out)
            if let cls { write(.symbol(cls), &out) } else { out.append(10) }
            out += [UInt8](d)
        }
    }
}

public extension NSOFValue {
    /// JSON-compatible representation (symbols as strings, binary as base64).
    var jsonObject: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .int(let i): return i
        case .character(let c): return String(utf16CodeUnits: [c], count: 1)
        case .string(let s): return s.trimmingCharacters(in: .whitespaces)
        case .symbol(let s): return s
        case .array(let a, _): return a.map { $0.jsonObject }
        case .frame(let slots):
            var d: [String: Any] = [:]
            for s in slots { d[s.key] = s.value.jsonObject }
            return d
        case .binary(let data, _): return self.textValue.map { $0.trimmingCharacters(in: .whitespaces) } ?? data.base64EncodedString()
        case .immediate(let r): return Int(r)
        }
    }
}
