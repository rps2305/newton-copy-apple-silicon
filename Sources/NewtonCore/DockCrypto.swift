import Foundation
import CommonCrypto

/// DES (ECB) used by the dock password exchange. The key is the fixed protocol key
/// used by NCU-compatible desktops (also used by NewtonKit/zdcl, MIT).
public enum DockCrypto {
    public static let key: [UInt8] = [0xe4, 0x0f, 0x7e, 0x9f, 0x0a, 0x36, 0x2c, 0xfa]

    public static func encrypt(block: Data) -> Data? {
        guard block.count == 8 else { return nil }
        var out = [UInt8](repeating: 0, count: 16)
        var moved = 0
        let status = block.withUnsafeBytes { src in
            CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmDES), CCOptions(kCCOptionECBMode),
                    key, 8, nil, src.baseAddress, 8, &out, 16, &moved)
        }
        return status == kCCSuccess ? Data(out.prefix(8)) : nil
    }
}
