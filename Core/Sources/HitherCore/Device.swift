import Foundation

/// A Bluetooth device address in one canonical spelling: lower case, with
/// dashes (`aa-bb-cc-dd-ee-ff`), which is how IOBluetooth prints them.
/// Tools and people write them with colons or in upper case; every
/// comparison goes through this.
public enum BluetoothAddress {
    public static func normalize(_ raw: String) -> String? {
        let hex = raw.lowercased().filter { $0.isHexDigit }
        let separators = raw.filter { !$0.isHexDigit && !$0.isWhitespace }
        guard hex.count == 12, separators.allSatisfy({ $0 == ":" || $0 == "-" }) else { return nil }
        var out = ""
        for (i, c) in hex.enumerated() {
            if i > 0 && i % 2 == 0 { out.append("-") }
            out.append(c)
        }
        return out
    }
}

public enum DeviceKind: String, Codable, Sendable, CaseIterable {
    case keyboard, mouse, trackpad, other

    /// Keyboards first: the menu reads "Keyboard and Mouse".
    public var sortOrder: Int {
        switch self {
        case .keyboard: return 0
        case .mouse: return 1
        case .trackpad: return 2
        case .other: return 3
        }
    }

    public var noun: String {
        switch self {
        case .keyboard: return "Keyboard"
        case .mouse: return "Mouse"
        case .trackpad: return "Trackpad"
        case .other: return "Device"
        }
    }

    /// Only the keyboard has been tried on real hardware.
    /// Keyboard and mouse behave the same way (one pairing, page to connect);
    /// a trackpad should too, but it's left marked until someone tries one.
    public var isTested: Bool { self == .keyboard || self == .mouse }
}

/// A device Hither moves between Macs. The address is the device's own, so
/// it's the same on both Macs; the name is whatever the owner called it.
public struct ManagedDevice: Codable, Hashable, Sendable, Identifiable {
    public var address: String
    public var name: String
    public var kind: DeviceKind
    public var id: String { address }

    public init(address: String, name: String, kind: DeviceKind) {
        self.address = BluetoothAddress.normalize(address) ?? address
        self.name = name
        self.kind = kind
    }
}

/// What the Bluetooth helper reports about one device this Mac knows.
public struct DeviceInfo: Codable, Hashable, Sendable {
    public var address: String
    public var name: String
    public var paired: Bool
    public var connected: Bool
    /// Bluetooth Class of Device (major/minor), 0 if unknown.
    public var classOfDevice: UInt32
    /// USB-style vendor ID from the device's PnP record, 0 if unknown.
    public var vendorID: UInt16

    public init(address: String, name: String, paired: Bool, connected: Bool, classOfDevice: UInt32 = 0, vendorID: UInt16 = 0) {
        self.address = BluetoothAddress.normalize(address) ?? address
        self.name = name
        self.paired = paired
        self.connected = connected
        self.classOfDevice = classOfDevice
        self.vendorID = vendorID
    }

    public static let appleVendorID: UInt16 = 0x004C
    /// Apple's older Bluetooth SIG company ID, which some accessories report.
    public static let appleLegacyVendorID: UInt16 = 0x05AC

    /// Keyboard, mouse or trackpad, from the Class of Device first (the
    /// device says what it is) and the name second.
    public var kind: DeviceKind {
        let major = (classOfDevice >> 8) & 0x1F
        let minor = (classOfDevice >> 2) & 0x3F
        let lowerName = name.lowercased()
        if lowerName.contains("trackpad") { return .trackpad }
        if major == 0x05 {  // Peripheral
            let kbd = minor & 0x10 != 0, pointer = minor & 0x20 != 0
            if kbd { return .keyboard }  // also "combo" keyboard+pointer
            if pointer { return lowerName.contains("trackpad") ? .trackpad : .mouse }
        }
        if lowerName.contains("keyboard") { return .keyboard }
        if lowerName.contains("mouse") { return .mouse }
        return .other
    }

    /// Apple's own keyboards, mice and trackpads: the devices that hold one
    /// pairing at a time, which is what Hither exists for.
    public var isAppleInputDevice: Bool {
        guard kind != .other else { return false }
        if vendorID == Self.appleVendorID || vendorID == Self.appleLegacyVendorID { return true }
        // No PnP record (not connected since boot): fall back to the name
        // macOS gives them out of the box, which owners rarely change much.
        return vendorID == 0 && name.lowercased().contains("magic")
    }

    public var asManaged: ManagedDevice { ManagedDevice(address: address, name: name, kind: kind) }
}

extension Array where Element == ManagedDevice {
    /// "Keyboard", "Keyboard and Mouse", "Keyboard, Mouse and Trackpad".
    public var spokenList: String {
        let names = sorted { $0.kind.sortOrder < $1.kind.sortOrder }.map(\.kind.noun)
        var unique: [String] = []
        for n in names where !unique.contains(n) { unique.append(n) }
        switch unique.count {
        case 0: return "Nothing"
        case 1: return unique[0]
        default: return unique.dropLast().joined(separator: ", ") + " and " + unique.last!
        }
    }
}
