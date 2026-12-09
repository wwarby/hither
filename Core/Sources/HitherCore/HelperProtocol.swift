import Foundation

/// The contract between the app and `hither-bt`, the command-line helper
/// embedded in Contents/MacOS that does every Bluetooth change.
///
/// Why a separate process: IOBluetooth inside a long-running process goes
/// stale. When bluetoothd restarts (it does, now and then, on wake), or
/// after a day or two of a device staying unpaired, the old process's
/// device objects point at nothing and pairing one silently pairs the empty
/// address. A process started for each operation always sees the daemon as
/// it is now. Each run does one thing, prints one JSON line and exits.
public enum HelperCommand: Equatable, Sendable {
    /// Every paired device, plus any of `extra` that isn't paired.
    case list(extra: [String])
    /// Search for nearby devices for this many seconds (a Bluetooth inquiry),
    /// paired or not: a Magic Keyboard that no Mac holds shows up here.
    case discover(seconds: Int)
    /// Forget these devices on this Mac (System Settings' "Forget").
    case release([String])
    /// One attempt to take a device.
    case claim(address: String, mode: ClaimMode, answerWithin: TimeInterval)

    public var arguments: [String] {
        switch self {
        case .list(let extra):
            return ["list"] + extra
        case .discover(let seconds):
            return ["discover", String(seconds)]
        case .release(let addresses):
            return ["release"] + addresses
        case let .claim(address, mode, answerWithin):
            return ["claim", address, "--mode", mode.rawValue, "--answer-within", String(format: "%.1f", answerWithin)]
        }
    }

    public static func parse(_ args: [String]) -> HelperCommand? {
        guard let verb = args.first else { return nil }
        let rest = Array(args.dropFirst())
        switch verb {
        case "list":
            let extra = rest.compactMap(BluetoothAddress.normalize)
            return extra.count == rest.count ? .list(extra: extra) : nil
        case "discover":
            guard rest.count == 1, let n = Int(rest[0]), (1...30).contains(n) else { return nil }
            return .discover(seconds: n)
        case "release":
            let addresses = rest.compactMap(BluetoothAddress.normalize)
            return !addresses.isEmpty && addresses.count == rest.count ? .release(addresses) : nil
        case "claim":
            guard let first = rest.first, let address = BluetoothAddress.normalize(first) else { return nil }
            var mode = ClaimMode.pairFresh, answer: TimeInterval = 4
            var i = 1
            while i < rest.count {
                guard i + 1 < rest.count else { return nil }
                switch rest[i] {
                case "--mode": guard let m = ClaimMode(rawValue: rest[i + 1]) else { return nil }; mode = m
                case "--answer-within": guard let t = TimeInterval(rest[i + 1]), t > 0, t <= 60 else { return nil }; answer = t
                default: return nil
                }
                i += 2
            }
            return .claim(address: address, mode: mode, answerWithin: answer)
        default:
            return nil
        }
    }
}

public enum ClaimMode: String, Codable, Sendable {
    /// This Mac may still hold the device's pairing (it was asleep, or out
    /// of range): page it and let it reconnect natively. Changes nothing if
    /// it doesn't answer.
    case reconnect
    /// The device was paired elsewhere since, so any record here is stale
    /// and would make the device refuse us: drop it, then pair afresh.
    case pairFresh
}

public enum ClaimOutcome: String, Codable, Sendable, Equatable {
    case connected
    /// Didn't answer: asleep, switched off, out of range, or still held by
    /// the other Mac. The normal case for a device that's dozed off.
    case noAnswer
    /// The device asked for a PIN. Magic devices never do; an old keyboard
    /// might, and Hither won't type one for the user.
    case needsPIN
    case failed
}

extension ClaimOutcome {
    /// What an IOBluetoothDevicePair error (an HCI status) means for a
    /// switch. Codes that say "the device didn't take this pairing right
    /// now" are retryable: page timeout and no connection (asleep, off, out
    /// of range), authentication failure (still bonded to the other Mac,
    /// which may let go any moment), unspecified (seen in blueutil reports
    /// during the same hand-over), and a plain timeout. Anything else is a
    /// real failure. Unconfirmed on hardware: the helper logs every raw code.
    public static func forPairingStatus(_ status: Int32, timeout: Int32) -> ClaimOutcome {
        switch status {
        case 0: return .connected
        case 0x02, 0x04, 0x05, 0x1F, timeout: return .noAnswer
        default: return .failed
        }
    }
}

public struct HelperListResult: Codable, Sendable, Equatable {
    public var devices: [DeviceInfo]
    public var poweredOn: Bool
    public init(devices: [DeviceInfo], poweredOn: Bool) {
        self.devices = devices
        self.poweredOn = poweredOn
    }
}

public struct HelperReleaseResult: Codable, Sendable, Equatable {
    /// No longer paired here (or never were).
    public var released: [String]
    /// Still paired after the attempt.
    public var stillPaired: [String]
    public init(released: [String], stillPaired: [String]) {
        self.released = released
        self.stillPaired = stillPaired
    }
}

public struct HelperClaimResult: Codable, Sendable, Equatable {
    public var outcome: ClaimOutcome
    public var detail: String
    public var milliseconds: Int
    public init(outcome: ClaimOutcome, detail: String, milliseconds: Int) {
        self.outcome = outcome
        self.detail = detail
        self.milliseconds = milliseconds
    }
}

/// Exit codes, so a script can tell outcomes apart without parsing JSON.
public enum HelperExit: Int32 {
    case ok = 0
    case usage = 64
    case noAnswer = 2
    case failed = 1
    case bluetoothOff = 3
    case notPermitted = 4
}

public enum HelperJSON {
    public static func encode<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The last line of output that decodes: the helper prints exactly one,
    /// but a framework can write noise to stdout first.
    public static func decodeLast<T: Decodable>(_ type: T.Type, from output: String) -> T? {
        for line in output.split(whereSeparator: \.isNewline).reversed() {
            if let value = try? JSONDecoder().decode(T.self, from: Data(line.utf8)) { return value }
        }
        return nil
    }
}
