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

    /// Whether a device's "name" is only an address, in any spelling. One was
    /// found saved as `AA:BB:CC:DD:EE:FF`, which isn't how `addressString`
    /// prints it, so checking for a missing name isn't enough.
    public static func isStandingInForName(_ name: String) -> Bool {
        name.allSatisfy(\.isWhitespace) || normalize(name) != nil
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

    /// "Keyboard": on its own, as in "Bring Keyboard Here".
    public var noun: String {
        switch self {
        case .keyboard: return String(localized: "Keyboard", bundle: .module, comment: "Device type, capitalised: menu titles and the start of a sentence.")
        case .mouse: return String(localized: "Mouse", bundle: .module, comment: "Device type, capitalised: menu titles and the start of a sentence.")
        case .trackpad: return String(localized: "Trackpad", bundle: .module, comment: "Device type, capitalised: menu titles and the start of a sentence.")
        case .other: return String(localized: "Device", bundle: .module, comment: "Device type, capitalised: menu titles and the start of a sentence.")
        }
    }

    /// "keyboard": inside a sentence, as in "Switch the keyboard off and on".
    public var nounInSentence: String {
        switch self {
        case .keyboard: return String(localized: "keyboard", bundle: .module, comment: "Device type inside a sentence, e.g. 'Switch the keyboard off and on'.")
        case .mouse: return String(localized: "mouse", bundle: .module, comment: "Device type inside a sentence, e.g. 'Switch the mouse off and on'.")
        case .trackpad: return String(localized: "trackpad", bundle: .module, comment: "Device type inside a sentence, e.g. 'Switch the trackpad off and on'.")
        case .other: return String(localized: "device", bundle: .module, comment: "Device type inside a sentence, e.g. 'Switch the device off and on'.")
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

extension ManagedDevice {
    /// False while all Hither has is the device's address.
    public var hasRealName: Bool { !BluetoothAddress.isStandingInForName(name) }

    /// The owner's name for it, or "Keyboard" while its name isn't known:
    /// an address means nothing to the owner.
    public var spokenName: String { hasRealName ? name : kind.noun }

    /// `spokenName`, marked when the kind hasn't been tried on real hardware.
    public var displayName: String {
        guard !kind.isTested else { return spokenName }
        let name = spokenName
        return String(localized: "\(name) (untested)", bundle: .module, comment: "A device name, marked as not tried with Hither on real hardware.")
    }
}

extension Array where Element == ManagedDevice {
    /// "Keyboard", "Keyboard and Mouse", "Keyboard, Mouse and Trackpad".
    public var spokenList: String { Self.join(nouns(\.noun)) }

    /// The same list for use inside a sentence: "keyboard and mouse".
    public var spokenListInSentence: String { Self.join(nouns(\.nounInSentence)) }

    private func nouns(_ word: (DeviceKind) -> String) -> [String] {
        var kinds: [DeviceKind] = []
        for k in sorted(by: { $0.kind.sortOrder < $1.kind.sortOrder }).map(\.kind) where !kinds.contains(k) { kinds.append(k) }
        return kinds.map(word)
    }

    private static func join(_ words: [String]) -> String {
        guard var list = words.first else {
            return String(localized: "Nothing", bundle: .module, comment: "An empty list of devices.")
        }
        for (i, word) in words.enumerated().dropFirst() {
            list = i == words.count - 1
                ? String(localized: "\(list) and \(word)", bundle: .module, comment: "Joins the last two items of a list: 'Keyboard and Mouse'.")
                : String(localized: "\(list), \(word)", bundle: .module, comment: "Joins earlier items of a list: 'Keyboard, Mouse and Trackpad'.")
        }
        return list
    }
}
