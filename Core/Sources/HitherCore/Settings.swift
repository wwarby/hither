import Foundation

/// Everything the owner can choose. Stored as JSON in UserDefaults.
public struct HitherSettings: Codable, Equatable, Sendable {
    /// The devices that move between Macs.
    public var devices: [ManagedDevice] = []
    /// Addresses the owner turned off in the Devices menu, so a fresh scan
    /// doesn't switch them straight back on.
    public var ignored: [String] = []
    /// Forget the devices as this Mac sleeps or shuts down, so a Mac that's
    /// asleep or off has always let go: the Mac you're at can take them
    /// without the sleeping one's help. Taken back on wake if nobody else
    /// has them. This is what makes switching work when the other Mac
    /// isn't on.
    public var letGoWhenAsleep = true

    public init() {}

    enum CodingKeys: String, CodingKey { case devices, ignored, letGoWhenAsleep }

    /// Tolerant decoding: a missing key keeps its default, so older
    /// settings always load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        devices = (try? c.decode([ManagedDevice].self, forKey: .devices)) ?? []
        ignored = (try? c.decode([String].self, forKey: .ignored)) ?? []
        letGoWhenAsleep = (try? c.decode(Bool.self, forKey: .letGoWhenAsleep)) ?? true
    }

    /// Valid addresses only, no duplicates, at most one of each kind.
    public func sanitized() -> HitherSettings {
        var s = self
        var seenAddress = Set<String>(), seenKind = Set<DeviceKind>()
        s.devices = devices.compactMap { d in
            guard let a = BluetoothAddress.normalize(d.address), !seenAddress.contains(a), !seenKind.contains(d.kind) else { return nil }
            seenAddress.insert(a)
            seenKind.insert(d.kind)
            return ManagedDevice(address: a, name: d.name, kind: d.kind)
        }
        s.ignored = Array(Set(ignored.compactMap(BluetoothAddress.normalize))).sorted()
        return s
    }

    /// Adds Apple input devices this Mac can see that aren't managed yet,
    /// one of each kind, unless the owner turned them off. Returns whether
    /// anything changed. `includeUnpaired` is for a Bluetooth search, which
    /// finds a keyboard or mouse that no Mac holds at the moment.
    @discardableResult
    public mutating func adopt(_ seen: [DeviceInfo], includeUnpaired: Bool = false) -> Bool {
        var changed = false
        for info in seen where info.isAppleInputDevice && (info.paired || includeUnpaired) {
            guard !ignored.contains(info.address),
                  !devices.contains(where: { $0.address == info.address || $0.kind == info.kind }) else { continue }
            devices.append(info.asManaged)
            changed = true
        }
        // Names follow what the owner calls them in Bluetooth settings.
        for info in seen {
            if let i = devices.firstIndex(where: { $0.address == info.address }), !info.name.isEmpty, devices[i].name != info.name {
                devices[i].name = info.name
                changed = true
            }
        }
        return changed
    }

    /// Takes devices the other Mac manages that this one doesn't know yet,
    /// so a Mac that has never been paired with the keyboard can still pull it.
    @discardableResult
    public mutating func merge(fromPeer peerDevices: [ManagedDevice]) -> Bool {
        var changed = false
        for d in peerDevices {
            guard let a = BluetoothAddress.normalize(d.address), !ignored.contains(a),
                  !devices.contains(where: { $0.address == a || $0.kind == d.kind }) else { continue }
            devices.append(ManagedDevice(address: a, name: d.name, kind: d.kind))
            changed = true
        }
        return changed
    }

    public mutating func setManaged(_ device: ManagedDevice, _ on: Bool) {
        if on {
            ignored.removeAll { $0 == device.address }
            devices.removeAll { $0.kind == device.kind || $0.address == device.address }
            devices.append(device)
        } else {
            devices.removeAll { $0.address == device.address }
            if !ignored.contains(device.address) { ignored.append(device.address) }
        }
        devices.sort { $0.kind.sortOrder < $1.kind.sortOrder }
    }
}
