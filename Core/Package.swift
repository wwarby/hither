// swift-tools-version: 6.0
import PackageDescription

// HitherCore: pure, unit-tested logic. The switch coordinator (who pulls,
// who lets go, when to retry), the peer protocol (signed messages, pairing
// codes, replay protection), settings, device classification and the
// helper's JSON contract. No IOBluetooth, no AppKit, no network.
// HitherSystem: the macOS implementations of HitherCore's protocols (the
// Bluetooth helper runner, LAN and Bluetooth LE peer transports, sleep and
// wake, self-install).
let package = Package(
    name: "HitherCore",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HitherCore", targets: ["HitherCore"]),
        .library(name: "HitherSystem", targets: ["HitherSystem"]),
    ],
    targets: [
        // Localizable.xcstrings: every piece of wording HitherCore produces
        // (menu status, troubleshooting steps), English text as the key.
        .target(name: "HitherCore", resources: [.process("Resources")]),
        .target(name: "HitherSystem", dependencies: ["HitherCore"]),
        .testTarget(name: "HitherCoreTests", dependencies: ["HitherCore"]),
        // Runs against the real system without touching Bluetooth pairings:
        // two LAN transports talking over loopback, the helper contract,
        // self-install into a temporary folder.
        .testTarget(name: "HitherSystemTests", dependencies: ["HitherSystem", "HitherCore"]),
    ]
)
