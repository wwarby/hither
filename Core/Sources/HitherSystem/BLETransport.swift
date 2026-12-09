@preconcurrency import CoreBluetooth
import Foundation
import HitherCore

/// The other Mac over Bluetooth LE, Mac to Mac. It needs no network at all,
/// so it still works when a VPN, a firewall or a guest Wi-Fi keeps the two
/// Macs apart on the LAN. Range is a room, which is all a desk needs.
///
/// Each Mac advertises a GATT service whose UUID is derived from the link
/// key, so it only ever finds its own partner. A request is written to one
/// characteristic, the reply comes back as notifications on another. Long
/// messages are split into chunks whose first byte says whether more follow.
@MainActor
public final class BLETransport: NSObject, PeerTransport {
    public let kind = PeerTransportKind.bluetooth
    public var onRequest: ((Data) async -> Data?)?

    static let requestUUID = CBUUID(string: "6D1F0001-5C3B-4B8F-9E2A-48495448C0DE")
    static let responseUUID = CBUUID(string: "6D1F0002-5C3B-4B8F-9E2A-48495448C0DE")
    static let maxMessage = 16 * 1024

    private let log: EventLog
    private var serviceUUID: CBUUID?
    private var peripheralManager: CBPeripheralManager?
    private var centralManager: CBCentralManager?
    private var responseCharacteristic: CBMutableCharacteristic?
    /// Incoming request chunks, per central.
    private var inbox: [UUID: Data] = [:]
    /// Outgoing reply chunks waiting for room in the notify queue.
    private var outbox: [(Data, CBCentral)] = []

    // Client side
    private var partner: CBPeripheral?
    private var exchange: Exchange?
    /// Waiters for a scan; resumed with whether a partner turned up (the
    /// peripheral itself stays here, on the main actor).
    private var waitingForPartner: [CheckedContinuation<Bool, Never>] = []
    private var lastPartnerID: UUID? {
        get { UserDefaults.standard.string(forKey: partnerKey).flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: partnerKey) }
    }
    private let partnerKey: String

    /// `partnerKey` is where the partner's Bluetooth identity is remembered.
    public init(log: EventLog, partnerKey: String = "ble.partner") {
        self.log = log
        self.partnerKey = partnerKey
        super.init()
    }

    public func start(linkID: String, serviceUUID: UUID) {
        stop()
        self.serviceUUID = CBUUID(nsuuid: serviceUUID)
        peripheralManager = CBPeripheralManager(delegate: self, queue: .main)
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    public func stop() {
        peripheralManager?.stopAdvertising()
        peripheralManager?.removeAllServices()
        peripheralManager = nil
        if let p = partner { centralManager?.cancelPeripheralConnection(p) }
        centralManager?.stopScan()
        centralManager = nil
        partner = nil
        exchange?.finish(nil)
        exchange = nil
        for c in waitingForPartner { c.resume(returning: false) }
        waitingForPartner = []
        inbox = [:]
        outbox = []
    }

    // MARK: Chunks

    nonisolated static func chunks(_ data: Data, size: Int) -> [Data] {
        let size = max(20, size) - 1
        var out: [Data] = []
        var i = data.startIndex
        repeat {
            let end = data.index(i, offsetBy: size, limitedBy: data.endIndex) ?? data.endIndex
            let last = end == data.endIndex
            out.append(Data([last ? 0 : 1]) + data[i..<end])
            i = end
        } while i < data.endIndex
        return out
    }

    // MARK: Server: advertise and answer

    private func publish() {
        guard let pm = peripheralManager, pm.state == .poweredOn, let serviceUUID else { return }
        let request = CBMutableCharacteristic(type: Self.requestUUID, properties: [.write], value: nil, permissions: [.writeable])
        let response = CBMutableCharacteristic(type: Self.responseUUID, properties: [.notify], value: nil, permissions: [.readable])
        let service = CBMutableService(type: serviceUUID, primary: true)
        service.characteristics = [request, response]
        responseCharacteristic = response
        pm.removeAllServices()
        pm.add(service)
        pm.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [serviceUUID]])
    }

    private func received(_ chunk: Data, from central: CBCentral) {
        guard let flag = chunk.first else { return }
        var buffer = inbox[central.identifier] ?? Data()
        buffer.append(chunk.dropFirst())
        guard buffer.count <= Self.maxMessage else { inbox[central.identifier] = nil; return }
        if flag == 1 { inbox[central.identifier] = buffer; return }
        inbox[central.identifier] = nil
        guard let onRequest else { return }
        Task { @MainActor in
            guard let reply = await onRequest(buffer), let pm = self.peripheralManager else { return }
            for c in Self.chunks(reply, size: central.maximumUpdateValueLength) { self.outbox.append((c, central)) }
            self.flush(pm)
        }
    }

    private func flush(_ pm: CBPeripheralManager) {
        guard let characteristic = responseCharacteristic else { return }
        while let (chunk, central) = outbox.first {
            guard pm.updateValue(chunk, for: characteristic, onSubscribedCentrals: [central]) else { return }  // ready callback resumes
            outbox.removeFirst()
        }
    }

    // MARK: Client: find, connect, write, wait

    /// Cancelling the calling task ends the exchange at once (the link races
    /// transports and drops the losers).
    public func exchange(_ request: Data, timeout: TimeInterval) async -> Data? {
        await withTaskCancellationHandler {
            await exchangeUncancellable(request, timeout: timeout)
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.endExchange(nil)
                let waiting = self.waitingForPartner
                self.waitingForPartner = []
                for c in waiting { c.resume(returning: false) }
            }
        }
    }

    private func exchangeUncancellable(_ request: Data, timeout: TimeInterval) async -> Data? {
        guard !Task.isCancelled, centralManager != nil, exchange == nil else { return nil }
        let deadline = Date().addingTimeInterval(timeout)
        guard let peripheral = await findPartner(within: timeout) else { return nil }
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0.2, !Task.isCancelled, let cm = centralManager else { return nil }
        return await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            let ex = Exchange(request: request, continuation: cont)
            exchange = ex
            peripheral.delegate = self
            if peripheral.state == .connected { discover(peripheral) } else { cm.connect(peripheral) }
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.exchange === ex else { return }
                    self.endExchange(nil)
                }
            }
        }
    }

    private func findPartner(within timeout: TimeInterval) async -> CBPeripheral? {
        if let partner { return partner }
        guard let cm = centralManager, cm.state == .poweredOn, let serviceUUID else { return nil }
        if let id = lastPartnerID, let known = cm.retrievePeripherals(withIdentifiers: [id]).first {
            partner = known
            return known
        }
        cm.scanForPeripherals(withServices: [serviceUUID])
        let found = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            waitingForPartner.append(cont)
            DispatchQueue.main.asyncAfter(deadline: .now() + min(timeout, 3)) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.centralManager?.stopScan()
                    let waiting = self.waitingForPartner
                    self.waitingForPartner = []
                    for c in waiting { c.resume(returning: self.partner != nil) }
                }
            }
        }
        return found ? partner : nil
    }

    private func discover(_ peripheral: CBPeripheral) {
        guard let serviceUUID else { return endExchange(nil) }
        if let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }),
           let chars = service.characteristics, chars.count >= 2 {
            subscribe(peripheral, service)
        } else {
            peripheral.discoverServices([serviceUUID])
        }
    }

    private func subscribe(_ peripheral: CBPeripheral, _ service: CBService) {
        guard let response = service.characteristics?.first(where: { $0.uuid == Self.responseUUID }) else { return endExchange(nil) }
        if response.isNotifying { writeNext(peripheral, service) } else { peripheral.setNotifyValue(true, for: response) }
    }

    private func writeNext(_ peripheral: CBPeripheral, _ service: CBService) {
        guard let ex = exchange,
              let request = service.characteristics?.first(where: { $0.uuid == Self.requestUUID }) else { return endExchange(nil) }
        if ex.pending == nil { ex.pending = Self.chunks(ex.request, size: peripheral.maximumWriteValueLength(for: .withResponse)) }
        guard var pending = ex.pending, !pending.isEmpty else { return }
        let chunk = pending.removeFirst()
        ex.pending = pending
        peripheral.writeValue(chunk, for: request, type: .withResponse)
    }

    private func endExchange(_ reply: Data?) {
        guard let ex = exchange else { return }
        exchange = nil
        ex.finish(reply)
        // Drop the link between requests: nothing stays connected.
        if let p = partner, p.state != .disconnected { centralManager?.cancelPeripheralConnection(p) }
        if reply == nil { partner = nil }  // look afresh next time
    }

    final class Exchange {
        let request: Data
        var pending: [Data]?
        var reply = Data()
        private var continuation: CheckedContinuation<Data?, Never>?
        init(request: Data, continuation: CheckedContinuation<Data?, Never>) {
            self.request = request
            self.continuation = continuation
        }
        func finish(_ data: Data?) {
            continuation?.resume(returning: data)
            continuation = nil
        }
    }
}

extension BLETransport: CBPeripheralManagerDelegate {
    nonisolated public func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        MainActor.assumeIsolated {
            if peripheral.state == .poweredOn { publish() }
        }
    }

    nonisolated public func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        // Delivered on the main queue; CBATTRequest isn't Sendable.
        nonisolated(unsafe) let requests = requests
        MainActor.assumeIsolated {
            for r in requests where r.characteristic.uuid == Self.requestUUID {
                if let value = r.value { received(value, from: r.central) }
            }
            if let first = requests.first { peripheral.respond(to: first, withResult: .success) }
        }
    }

    nonisolated public func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        MainActor.assumeIsolated { flush(peripheral) }
    }

    nonisolated public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        MainActor.assumeIsolated { outbox.removeAll { $0.1.identifier == central.identifier } }
    }
}

extension BLETransport: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            if central.state != .poweredOn { partner = nil }
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                           advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            central.stopScan()
            partner = peripheral
            lastPartnerID = peripheral.identifier
            let waiting = waitingForPartner
            waitingForPartner = []
            for c in waiting { c.resume(returning: true) }
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated { if exchange != nil { discover(peripheral) } }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { endExchange(nil) }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { if exchange != nil { endExchange(nil) } }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else { return endExchange(nil) }
            peripheral.discoverCharacteristics([Self.requestUUID, Self.responseUUID], for: service)
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard error == nil else { return endExchange(nil) }
            subscribe(peripheral, service)
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard error == nil, characteristic.isNotifying, let service = characteristic.service else { return endExchange(nil) }
            writeNext(peripheral, service)
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard error == nil, let service = characteristic.service else { return endExchange(nil) }
            writeNext(peripheral, service)
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard characteristic.uuid == Self.responseUUID, let ex = exchange, let value = characteristic.value, let flag = value.first else { return }
            ex.reply.append(value.dropFirst())
            if ex.reply.count > Self.maxMessage { return endExchange(nil) }
            if flag == 0 { endExchange(ex.reply) }
        }
    }
}
