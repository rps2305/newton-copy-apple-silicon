import Foundation

/// Byte transport to a Newton (real serial hardware or a mock).
public protocol SerialTransport: AnyObject {
    func write(_ data: Data) throws
    /// Returns available bytes, or empty Data on timeout.
    func read(timeout: TimeInterval) throws -> Data
    func close()
}

/// Mock transport for development and tests. NEVER represents real hardware.
public final class MockTransport: SerialTransport {
    public private(set) var written: [Data] = []
    private var incoming: [Data]
    public init(incoming: [Data] = []) { self.incoming = incoming }
    public func enqueue(_ d: Data) { incoming.append(d) }
    public func write(_ data: Data) throws { written.append(data) }
    public func read(timeout: TimeInterval) throws -> Data { incoming.isEmpty ? Data() : incoming.removeFirst() }
    public func close() {}
}
