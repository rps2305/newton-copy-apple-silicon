// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NewtonBridge",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "NewtonCore", targets: ["NewtonCore"]),
        .library(name: "KeyspanTransport", targets: ["KeyspanTransport"]),
        .executable(name: "newtonbridge", targets: ["newtonbridge"]),
        .executable(name: "NewtonBridgeApp", targets: ["NewtonBridgeApp"]),
    ],
    targets: [
        // Pure Swift, no hardware access: CRC, MNP, dock protocol, NSOF, mock transport.
        .target(name: "NewtonCore"),
        // libusb system library (Homebrew: brew install libusb).
        .systemLibrary(name: "CLibUSB", pkgConfig: "libusb-1.0", providers: [.brew(["libusb"])]),
        // User-space driver for the Keyspan USA-28X (no macOS driver exists).
        .target(name: "KeyspanTransport", dependencies: ["NewtonCore", "CLibUSB"]),
        .executableTarget(name: "newtonbridge", dependencies: ["NewtonCore", "KeyspanTransport"]),
        .executableTarget(name: "NewtonBridgeApp", dependencies: ["NewtonCore", "KeyspanTransport"]),
        .testTarget(name: "NewtonCoreTests", dependencies: ["NewtonCore"]),
        // Model/state layer of the SwiftUI app (AppModel); views themselves are checked by screenshots.
        .testTarget(name: "NewtonBridgeAppTests", dependencies: ["NewtonBridgeApp", "NewtonCore"]),
    ]
)
