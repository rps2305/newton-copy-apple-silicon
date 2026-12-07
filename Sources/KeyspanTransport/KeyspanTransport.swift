import Foundation
import CLibUSB
import NewtonCore

public enum KeyspanError: Error, CustomStringConvertible {
    case usb(String, Int32)
    case deviceNotFound(String)
    case invalidFirmware(String)
    public var description: String {
        switch self {
        case .usb(let what, let code): return "\(what): \(String(cString: libusb_error_name(code)))"
        case .deviceNotFound(let s): return s
        case .invalidFirmware(let s): return "Invalid firmware: \(s)"
        }
    }
}

/// Parses firmware in Linux `ihex_binrec` layout: records of addr(4,BE) len(2,BE) data, 4-byte aligned, len 0 ends.
public enum KeyspanFirmware {
    public static func parse(_ data: Data) throws -> [(address: UInt16, bytes: [UInt8])] {
        let b = [UInt8](data)
        var off = 0
        var records: [(UInt16, [UInt8])] = []
        while off + 6 <= b.count {
            let addr = Int(b[off]) << 24 | Int(b[off + 1]) << 16 | Int(b[off + 2]) << 8 | Int(b[off + 3])
            let len = Int(b[off + 4]) << 8 | Int(b[off + 5])
            if len == 0 { break }
            guard off + 6 + len <= b.count, addr + len <= 0x4000 else { throw KeyspanError.invalidFirmware("bad record at \(off)") }
            records.append((UInt16(addr), Array(b[off + 6 ..< off + 6 + len])))
            off += (6 + len + 3) & ~3
        }
        guard !records.isEmpty else { throw KeyspanError.invalidFirmware("no records") }
        return records
    }
}

/// User-space driver for port 1 of a Keyspan USA-28X (message format: InnoSys usa26msg.h, BSD-style).
/// macOS has no driver for this adapter, so this talks to it directly through libusb.
public final class KeyspanTransport: SerialTransport {
    public static let vendorID: UInt16 = 0x06cd
    public static let coldProductID: UInt16 = 0x0102   // no firmware
    public static let warmProductID: UInt16 = 0x0110   // firmware running

    private static let epDataIn: UInt8 = 0x81, epStatusIn: UInt8 = 0x87, epControlOut: UInt8 = 0x05
    private static let baudClock: UInt32 = 12_000_000

    private var ctx: OpaquePointer?
    private var handle: OpaquePointer?
    private var transfers: [UnsafeMutablePointer<libusb_transfer>] = []
    private let lock = NSCondition()
    private var rx = Data()
    private var running = true
    private var outFlip = false
    public private(set) var lastStatus: [UInt8] = []

    // MARK: Discovery & firmware

    public static func listKeyspanDevices() -> [String] {
        var c: OpaquePointer?
        guard libusb_init(&c) == 0 else { return [] }
        defer { libusb_exit(c) }
        var list: UnsafeMutablePointer<OpaquePointer?>?
        let n = libusb_get_device_list(c, &list)
        defer { libusb_free_device_list(list, 1) }
        var out: [String] = []
        for i in 0..<max(0, n) {
            var d = libusb_device_descriptor()
            guard let dev = list?[i], libusb_get_device_descriptor(dev, &d) == 0, d.idVendor == vendorID else { continue }
            let state = d.idProduct == coldProductID ? "needs firmware" : (d.idProduct == warmProductID ? "ready" : "unknown model")
            out.append(String(format: "Keyspan %04x:%04x (%@)", d.idVendor, d.idProduct, state))
        }
        return out
    }

    /// Loads firmware into adapter RAM if it is in the cold state. Returns true if a load happened.
    @discardableResult
    public static func loadFirmwareIfNeeded(_ firmware: Data) throws -> Bool {
        let records = try KeyspanFirmware.parse(firmware)
        var c: OpaquePointer?
        guard libusb_init(&c) == 0 else { throw KeyspanError.deviceNotFound("libusb init failed") }
        defer { libusb_exit(c) }
        if let w = libusb_open_device_with_vid_pid(c, vendorID, warmProductID) { libusb_close(w); return false }
        guard let h = libusb_open_device_with_vid_pid(c, vendorID, coldProductID) else {
            throw KeyspanError.deviceNotFound("No Keyspan USA-28X found (06cd:0102 / 06cd:0110)")
        }
        _ = libusb_claim_interface(h, 0)
        func write(_ addr: UInt16, _ bytes: [UInt8]) throws {
            var buf = bytes
            let r = libusb_control_transfer(h, 0x40, 0xA0, addr, 0, &buf, UInt16(buf.count), 1000)
            guard r == bytes.count else { throw KeyspanError.usb("firmware write @\(addr)", r < 0 ? r : -1) }
        }
        try write(0x7F92, [1])                                  // hold 8051 in reset
        for r in records { try write(r.address, r.bytes) }
        try write(0x7F92, [0])                                  // release
        libusb_close(h)
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.5)
            if let w = libusb_open_device_with_vid_pid(c, vendorID, warmProductID) { libusb_close(w); return true }
        }
        throw KeyspanError.deviceNotFound("Adapter did not re-enumerate as 06cd:0110 after firmware load")
    }

    // MARK: Open

    public init(baud: UInt32 = 38400) throws {
        guard libusb_init(&ctx) == 0 else { throw KeyspanError.deviceNotFound("libusb init failed") }
        guard let h = libusb_open_device_with_vid_pid(ctx, Self.vendorID, Self.warmProductID) else {
            libusb_exit(ctx)
            throw KeyspanError.deviceNotFound("Keyspan with running firmware (06cd:0110) not found; load firmware first")
        }
        handle = h
        var r = libusb_claim_interface(h, 0)
        guard r == 0 else { throw KeyspanError.usb("claim interface", r) }
        try configurePort1(baud: baud)

        let me = Unmanaged.passUnretained(self).toOpaque()
        for (ep, count) in [(Self.epDataIn, 4), (Self.epStatusIn, 1)] {
            for _ in 0..<count {
                let t = libusb_alloc_transfer(0)!
                let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
                libusb_fill_bulk_transfer(t, h, ep, buf, 64, keyspanRxCallback, me, 0)
                r = libusb_submit_transfer(t)
                guard r == 0 else { throw KeyspanError.usb("submit transfer", r) }
                transfers.append(t)
            }
        }
        let context = ctx
        Thread.detachNewThread { [weak self] in
            while self?.running ?? false {
                var tv = timeval(tv_sec: 0, tv_usec: 50_000)
                libusb_handle_events_timeout(context, &tv)
            }
        }
    }

    private func configurePort1(baud: UInt32) throws {
        guard let (hi, lo, pre) = Self.divisor(for: baud) else { throw KeyspanError.deviceNotFound("Unsupported baud rate \(baud)") }
        var m = [UInt8](repeating: 0, count: 32)
        m[0] = 0xff; m[1] = lo; m[2] = hi            // setClocking, baudLo, baudHi
        m[5] = 0xff; m[6] = 0x03                     // setLcr, 8 data bits / no parity / 1 stop
        m[7] = 0xff                                  // setFlowControl (CTS/XON off)
        m[10] = 17; m[11] = 19                       // xon/xoff chars (unused)
        m[12] = 0xff; m[13] = 1                      // RTS on
        m[14] = 0xff; m[15] = 1                      // DTR on
        m[16] = 0xff; m[17] = pre                    // setPrescaler
        m[18] = 16                                   // forwardingLength
        m[22] = 1; m[26] = 1; m[28] = 1; m[31] = 0xff // txOn, rxOn, rxFlush, resetDataToggle
        var x: Int32 = 0
        let r = libusb_bulk_transfer(handle, Self.epControlOut, &m, 32, &x, 2000)
        guard r == 0 else { throw KeyspanError.usb("port configuration", r) }
    }

    /// Baud divisor search as in the public Keyspan driver (12 MHz clock, prescaler 8...255).
    static func divisor(for baud: UInt32) -> (hi: UInt8, lo: UInt8, prescaler: UInt8)? {
        let b16 = baud &* 16
        guard b16 > 0 else { return nil }
        var best: UInt32 = 0, bestDiff = UInt32.max
        for i in UInt32(8)...255 {
            let clk = Self.baudClock * 8 / i
            let div = clk / b16
            if div == 0 { continue }
            let res = clk / div
            let diff = res > b16 ? res - b16 : b16 - res
            if diff < bestDiff { best = i; bestDiff = diff }
        }
        guard best != 0 else { return nil }
        let div = Self.baudClock * 8 / best / b16
        return (UInt8(div >> 8 & 0xff), UInt8(div & 0xff), UInt8(best))
    }

    // MARK: SerialTransport

    fileprivate func received(endpoint: UInt8, bytes: UnsafeBufferPointer<UInt8>) {
        lock.lock()
        if endpoint == Self.epDataIn, bytes.count > 1 { rx.append(contentsOf: bytes.dropFirst()) }   // first byte = port status
        else if endpoint == Self.epStatusIn { lastStatus = Array(bytes) }
        lock.signal()
        lock.unlock()
    }

    public func write(_ data: Data) throws {
        var offset = 0
        while offset < data.count {
            let n = min(63, data.count - offset)
            var buf = [UInt8(0)] + [UInt8](data[data.startIndex + offset ..< data.startIndex + offset + n])
            var x: Int32 = 0
            let ep: UInt8 = outFlip ? 0x02 : 0x01
            outFlip.toggle()
            let r = libusb_bulk_transfer(handle, ep, &buf, Int32(buf.count), &x, 2000)
            guard r == 0 else { throw KeyspanError.usb("write", r) }
            offset += n
        }
    }

    public func read(timeout: TimeInterval) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        if rx.isEmpty { _ = lock.wait(until: Date(timeIntervalSinceNow: timeout)) }
        defer { rx.removeAll() }
        return rx
    }

    public func close() {
        guard handle != nil else { return }
        running = false
        for t in transfers { libusb_cancel_transfer(t) }
        Thread.sleep(forTimeInterval: 0.15)
        libusb_release_interface(handle, 0)
        libusb_close(handle)
        handle = nil
        libusb_exit(ctx)
    }

    deinit { close() }
}

private func keyspanRxCallback(_ t: UnsafeMutablePointer<libusb_transfer>?) {
    guard let t = t else { return }
    let me = Unmanaged<KeyspanTransport>.fromOpaque(t.pointee.user_data).takeUnretainedValue()
    if t.pointee.status == LIBUSB_TRANSFER_COMPLETED {
        me.received(endpoint: t.pointee.endpoint,
                    bytes: UnsafeBufferPointer(start: t.pointee.buffer, count: Int(t.pointee.actual_length)))
    }
    if t.pointee.status != LIBUSB_TRANSFER_CANCELLED && t.pointee.status != LIBUSB_TRANSFER_NO_DEVICE {
        libusb_submit_transfer(t)
    }
}
