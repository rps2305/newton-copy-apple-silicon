import Foundation

/// A four-character Newton dock command ("rtdk", "name", ...).
public struct DockCommand: Hashable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let code: String
    public init(stringLiteral value: String) { precondition(value.utf8.count == 4); code = value }
    public init?(code: String) { guard code.utf8.count == 4 else { return nil }; self.code = code }
    public var description: String { code }

    public static let requestToDock: DockCommand = "rtdk"
    public static let initiateDocking: DockCommand = "dock"
    public static let newtonName: DockCommand = "name"
    public static let desktopInfo: DockCommand = "dinf"
    public static let newtonInfo: DockCommand = "ninf"
    public static let whichIcons: DockCommand = "wicn"
    public static let result: DockCommand = "dres"
    public static let setTimeout: DockCommand = "stim"
    public static let password: DockCommand = "pass"
    public static let desktopInControl: DockCommand = "dsnc"
    public static let getStoreNames: DockCommand = "gsto"
    public static let storeNames: DockCommand = "stor"
    public static let operationDone: DockCommand = "opdn"
    public static let disconnect: DockCommand = "disc"
    public static let setCurrentStore: DockCommand = "ssto"
    public static let getSoupNames: DockCommand = "gets"
    public static let soupNames: DockCommand = "soup"
    public static let setCurrentSoup: DockCommand = "ssou"
    public static let sendSoup: DockCommand = "snds"
    public static let entry: DockCommand = "entr"
    public static let backupSoupDone: DockCommand = "bsdn"
    public static let callGlobalFunction: DockCommand = "cgfn"
    public static let callResult: DockCommand = "cres"
    /// WRITE commands, used only by `PackageInstaller` (documented in NewtonKit): request to install, load package.
    public static let requestToInstall: DockCommand = "rins"
    public static let loadPackage: DockCommand = "lpkg"
    /// WRITE command, used only by `NoteWriter`: add one entry; the Newton answers `adid` with the new id.
    public static let addEntry: DockCommand = "adde"
    public static let addedID: DockCommand = "adid"
    /// `rete` asks for one entry by id (a query). `cent` WRITES a changed entry and is used only by `EntryChanger`.
    public static let returnEntry: DockCommand = "rete"
    public static let changedEntry: DockCommand = "cent"
}

/// `newtdock` + command (4) + length (4, BE) + payload padded to a multiple of 4.
public struct DockPacket: Equatable {
    public var command: DockCommand
    public var payload: Data
    public init(command: DockCommand, payload: Data = Data()) { self.command = command; self.payload = payload }

    static let magic = Array("newtdock".utf8)

    public func encoded() -> Data {
        var d = Data(Self.magic)
        d.append(contentsOf: Array(command.code.utf8))
        let n = UInt32(payload.count)
        d.append(contentsOf: [UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)])
        d.append(payload)
        d.append(Data(count: (4 - payload.count % 4) % 4))
        return d
    }
}

/// Reassembles dock packets from the MNP payload byte stream.
public struct DockPacketAssembler {
    private var buffer = Data()
    public init() {}
    public mutating func push(_ data: Data) -> [DockPacket] {
        buffer.append(data)
        var out: [DockPacket] = []
        while buffer.count >= 16 {
            let b = [UInt8](buffer.prefix(16))
            guard Array(b[0..<8]) == DockPacket.magic else { buffer.removeAll(); break }
            let len = Int(b[12]) << 24 | Int(b[13]) << 16 | Int(b[14]) << 8 | Int(b[15])
            let total = 16 + ((len + 3) & ~3)
            guard len < 16_000_000 else { buffer.removeAll(); break }
            if buffer.count < total { break }
            let code = String(decoding: b[8..<12], as: UTF8.self)
            out.append(DockPacket(command: DockCommand(code: code)!, payload: Data(buffer[buffer.startIndex + 16 ..< buffer.startIndex + 16 + len])))
            buffer = Data(buffer.dropFirst(total))
        }
        return out
    }
}
