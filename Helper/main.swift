// hither-bt: does one Bluetooth change for Hither, prints one JSON line and
// exits. A fresh process per change, because IOBluetooth inside a
// long-running process goes stale (see HelperCommand in HitherCore).
//
//   hither-bt list [address…]
//   hither-bt discover <seconds>
//   hither-bt release <address>…
//   hither-bt claim <address> [--mode reconnect|pairFresh] [--answer-within seconds]
//
// SIGINT stops a page or pairing in flight and exits cleanly; the app sends
// it when a switch is cancelled or overruns.
import CoreBluetooth
import Foundation
import HitherCore
import IOBluetooth

setvbuf(stdout, nil, _IOLBF, 0)

func emit<T: Encodable>(_ value: T, exit code: HelperExit) -> Never {
    print(HelperJSON.encode(value))
    exit(code.rawValue)
}

struct Failure: Encodable { var error: String }

guard let command = HelperCommand.parse(Array(CommandLine.arguments.dropFirst())) else {
    FileHandle.standardError.write(Data("usage: hither-bt list [address…] | discover <seconds> | release <address>… | claim <address> [--mode reconnect|pairFresh] [--answer-within s]\n".utf8))
    exit(HelperExit.usage.rawValue)
}

// Without Bluetooth permission IOBluetooth aborts the process; say so instead.
// .notDetermined too: the app asks first, and the helper never runs before
// the answer.
switch CBManager.authorization {
case .denied, .restricted, .notDetermined:
    emit(Failure(error: "Bluetooth permission denied"), exit: .notPermitted)
default:
    break
}

let started = Date()
func elapsedMs() -> Int { Int(Date().timeIntervalSince(started) * 1000) }

/// Runs the main run loop (IOBluetooth calls back on it) until `done`.
func waitUntil(timeout: TimeInterval, _ done: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !done() && Date() < deadline {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
}

func device(_ address: String) -> IOBluetoothDevice? { IOBluetoothDevice(addressString: address) }

/// No public API forgets a device. -remove is what System Settings'
/// "Forget This Device" and blueutil use. Returns true once it's gone.
func forget(_ address: String) -> Bool {
    guard let d = device(address) else { return true }
    guard d.isPaired() else { return true }
    let remove = NSSelectorFromString("remove")
    guard d.responds(to: remove) else { return false }
    if d.isConnected() { d.closeConnection() }
    d.perform(remove)
    waitUntil(timeout: 3) { !(device(address)?.isPaired() ?? false) }
    return !(device(address)?.isPaired() ?? false)
}

/// The PnP vendor ID from the device's cached SDP records, 0 if unknown.
func vendorID(_ d: IOBluetoothDevice) -> UInt16 {
    for case let record as IOBluetoothSDPServiceRecord in d.services ?? [] {
        if let element = record.getAttributeDataElement(0x0201), let n = element.getNumberValue() {
            return n.uint16Value
        }
    }
    return 0
}

func info(_ d: IOBluetoothDevice) -> DeviceInfo {
    DeviceInfo(address: d.addressString ?? "", name: d.name ?? d.addressString ?? "", paired: d.isPaired(),
               connected: d.isConnected(), classOfDevice: d.classOfDevice, vendorID: vendorID(d))
}

// MARK: - Interrupt handling

final class Interrupt: @unchecked Sendable {
    var requested = false
    var onInterrupt: (() -> Void)?
}
let interrupt = Interrupt()
signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler {
    interrupt.requested = true
    interrupt.onInterrupt?()
}
sigint.resume()

// MARK: - Connect and pair

final class ConnectTarget: NSObject {
    var status: IOReturn?
    @objc func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) { self.status = status }
}

final class PairDelegate: NSObject, IOBluetoothDevicePairDelegate {
    var finished: IOReturn?
    var askedForPIN = false

    func devicePairingFinished(_ sender: Any!, error: IOReturn) { finished = error }

    // Magic devices pair "Just Works". If one asks to confirm a number
    // anyway, accept: the owner started this switch.
    func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
        (sender as? IOBluetoothDevicePair)?.replyUserConfirmation(true)
    }

    func devicePairingPINCodeRequest(_ sender: Any!) {
        askedForPIN = true
        (sender as? IOBluetoothDevicePair)?.stop()
        finished = kIOReturnUnsupported
    }
}

/// Pages the device; true if it connected. Slots are 0.625 ms.
func openConnection(_ address: String, within seconds: TimeInterval) -> Bool {
    guard let d = device(address) else { return false }
    let target = ConnectTarget()
    let slots = BluetoothHCIPageTimeout(min(65535, max(1600, seconds / 0.000625)))
    interrupt.onInterrupt = { d.closeConnection() }
    defer { interrupt.onInterrupt = nil }
    guard d.openConnection(target, withPageTimeout: slots, authenticationRequired: false) == kIOReturnSuccess else { return false }
    waitUntil(timeout: seconds + 3) { target.status != nil || interrupt.requested }
    if target.status == nil { d.closeConnection() }
    return target.status == kIOReturnSuccess && d.isConnected()
}

func claim(_ address: String, mode: ClaimMode, answerWithin: TimeInterval) -> Never {
    func done(_ outcome: ClaimOutcome, _ detail: String) -> Never {
        emit(HelperClaimResult(outcome: outcome, detail: detail, milliseconds: elapsedMs()),
             exit: outcome == .connected ? .ok : outcome == .noAnswer ? .noAnswer : .failed)
    }
    guard IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON else { done(.failed, "Bluetooth is off") }
    guard let d = device(address) else { done(.failed, "invalid address") }
    if d.isPaired() && d.isConnected() { done(.connected, "already connected") }

    switch mode {
    case .reconnect:
        // Only for a pairing this Mac holds: a page to an unpaired device
        // makes bluetoothd start its own pairing and show a dialog.
        guard d.isPaired() else { done(.noAnswer, "no pairing here") }
        if openConnection(address, within: answerWithin) { done(.connected, "reconnected") }
        done(interrupt.requested ? .failed : .noAnswer, interrupt.requested ? "interrupted" : "no answer")

    case .pairFresh:
        if d.isPaired() && !forget(address) { done(.failed, "couldn't drop the stale pairing") }
        guard let fresh = device(address), let pairing = IOBluetoothDevicePair(device: fresh) else { done(.failed, "couldn't start pairing") }
        let delegate = PairDelegate()
        pairing.delegate = delegate
        interrupt.onInterrupt = { pairing.stop() }
        guard pairing.start() == kIOReturnSuccess else { done(.failed, "pairing didn't start") }
        // The device gets `answerWithin` to come up on the link (it's
        // asleep, or still held by the other Mac, if it doesn't); then the
        // pairing itself gets up to 25 s to finish.
        waitUntil(timeout: answerWithin) { delegate.finished != nil || fresh.isConnected() || interrupt.requested }
        if delegate.finished == nil && !fresh.isConnected() {
            pairing.stop()
            done(interrupt.requested ? .failed : .noAnswer, interrupt.requested ? "interrupted" : "no answer")
        }
        waitUntil(timeout: 25) { delegate.finished != nil || interrupt.requested }
        pairing.delegate = nil
        if delegate.askedForPIN { done(.needsPIN, "device asked for a PIN") }
        guard let status = delegate.finished else {
            pairing.stop()
            done(.failed, interrupt.requested ? "interrupted" : "pairing timed out")
        }
        // The detail carries the raw code so the app's log records every
        // one; ClaimOutcome.forPairingStatus decides which are retryable.
        if status != kIOReturnSuccess {
            let code = String(UInt32(bitPattern: status), radix: 16)
            done(ClaimOutcome.forPairingStatus(status, timeout: kIOReturnTimeout), "pairing failed 0x\(code)")
        }
        guard let paired = device(address), paired.isPaired() else { done(.failed, "pairing reported success but nothing is paired") }
        if !paired.isConnected() { _ = openConnection(address, within: 5) }
        if paired.isConnected() { done(.connected, "paired") }
        done(.noAnswer, "paired but not connected yet")
    }
}

// MARK: - Discover

/// Collects what a classic Bluetooth inquiry finds: anything discoverable
/// nearby, including a Magic Keyboard that no Mac holds (System Settings'
/// "Nearby Devices").
final class InquiryCollector: NSObject, IOBluetoothDeviceInquiryDelegate {
    var found: [String: IOBluetoothDevice] = [:]
    var complete = false
    func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!) {
        if let device, let a = device.addressString { found[a] = device }
    }
    func deviceInquiryDeviceNameUpdated(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!, devicesRemaining: UInt32) {
        if let device, let a = device.addressString { found[a] = device }
    }
    func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry!, error: IOReturn, aborted: Bool) { complete = true }
}

func discover(seconds: Int) -> Never {
    guard IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON else {
        emit(HelperListResult(devices: [], poweredOn: false), exit: .ok)
    }
    let collector = InquiryCollector()
    var devices: [String: IOBluetoothDevice] = [:]
    // Devices this Mac has seen lately (Nearby Devices keeps them too).
    for case let d as IOBluetoothDevice in IOBluetoothDevice.recentDevices(20) ?? [] {
        if let a = d.addressString { devices[a] = d }
    }
    if let inquiry = IOBluetoothDeviceInquiry(delegate: collector) {
        inquiry.inquiryLength = UInt8(min(30, max(1, seconds)))
        inquiry.updateNewDeviceNames = true
        interrupt.onInterrupt = { inquiry.stop() }
        if inquiry.start() == kIOReturnSuccess {
            // Names are asked for after the inquiry itself; allow for that.
            waitUntil(timeout: TimeInterval(seconds) + 10) { collector.complete || interrupt.requested }
            inquiry.stop()
        }
    }
    for (a, d) in collector.found { devices[a] = d }
    emit(HelperListResult(devices: devices.values.map(info).sorted { $0.address < $1.address }, poweredOn: true), exit: .ok)
}

// MARK: - Main

switch command {
case .list(let extra):
    var seen = Set<String>()
    var devices: [DeviceInfo] = []
    for case let d as IOBluetoothDevice in IOBluetoothDevice.pairedDevices() ?? [] {
        let i = info(d)
        if seen.insert(i.address).inserted { devices.append(i) }
    }
    for a in extra where !seen.contains(a) {
        if let d = device(a) { devices.append(info(d)) }
    }
    let on = IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON
    emit(HelperListResult(devices: devices, poweredOn: on), exit: .ok)

case .discover(let seconds):
    discover(seconds: seconds)

case .release(let addresses):
    var released: [String] = [], still: [String] = []
    for a in addresses {
        if forget(a) { released.append(a) } else { still.append(a) }
    }
    emit(HelperReleaseResult(released: released, stillPaired: still), exit: still.isEmpty ? .ok : .failed)

case let .claim(address, mode, answerWithin):
    claim(address, mode: mode, answerWithin: answerWithin)
}
