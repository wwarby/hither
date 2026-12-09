@preconcurrency import CoreBluetooth
import Foundation
import HitherCore
import IOBluetooth

/// BluetoothControlling for the real app: reads in-process (cheap, and
/// reading never goes stale in a harmful way), changes through a fresh
/// `hither-bt` process each time.
@MainActor
public final class HelperBluetooth: BluetoothControlling {
    private let helperURL: URL
    private let log: EventLog
    private let isAuthorized: () -> Bool

    /// `isAuthorized` is injectable so tests can run stand-in helpers
    /// without the test runner holding Bluetooth permission.
    public init(helperURL: URL, log: EventLog,
                isAuthorized: @escaping () -> Bool = { CBManager.authorization == .allowedAlways }) {
        self.helperURL = helperURL
        self.log = log
        self.isAuthorized = isAuthorized
    }

    public func state(of address: String) -> LocalState {
        guard let d = IOBluetoothDevice(addressString: address) else { return LocalState(paired: false, connected: false) }
        return LocalState(paired: d.isPaired(), connected: d.isConnected())
    }

    public var poweredOn: Bool {
        IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON
    }

    public func list(extra: [String]) async -> HelperListResult? {
        let out = await run(.list(extra: extra), timeout: 10)
        return out.flatMap { HelperJSON.decodeLast(HelperListResult.self, from: $0) }
    }

    public func discover(seconds: Int) async -> HelperListResult? {
        let out = await run(.discover(seconds: seconds), timeout: TimeInterval(seconds) + 15)
        return out.flatMap { HelperJSON.decodeLast(HelperListResult.self, from: $0) }
    }

    public func release(_ addresses: [String]) async -> HelperReleaseResult? {
        let out = await run(.release(addresses), timeout: 10)
        return out.flatMap { HelperJSON.decodeLast(HelperReleaseResult.self, from: $0) }
    }

    public func claim(_ address: String, mode: ClaimMode, answerWithin: TimeInterval) async -> HelperClaimResult {
        // Pairing gets its own budget once the device answers (see the helper).
        let out = await run(.claim(address: address, mode: mode, answerWithin: answerWithin), timeout: answerWithin + 35)
        guard let out, let result = HelperJSON.decodeLast(HelperClaimResult.self, from: out) else {
            return HelperClaimResult(outcome: .failed, detail: "helper gave no answer", milliseconds: 0)
        }
        // Every pairing failure is logged with its raw code (the detail),
        // retryable or not, so the real codes can be learnt on hardware.
        if result.outcome != .noAnswer || result.detail.hasPrefix("pairing failed") { log.log("claim \(address) \(mode.rawValue): \(result.outcome.rawValue) \(result.detail) \(result.milliseconds) ms") }
        return result
    }

    /// Runs the helper and returns its stdout, or nil if it couldn't start
    /// or overran `timeout` (then it's killed). Cancelling the calling task
    /// interrupts the helper, which stops its page or pairing cleanly.
    private func run(_ command: HelperCommand, timeout: TimeInterval) async -> String? {
        // The app asks for Bluetooth permission first; until it's granted
        // the helper would only be refused (or abort), so don't start it.
        guard isAuthorized() else {
            log.log("helper \(command.arguments.first ?? "") skipped: Bluetooth permission not granted yet")
            return nil
        }
        let process = Process()
        process.executableURL = helperURL
        process.arguments = command.arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let url = helperURL
        let log = self.log
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
                let once = OneShot(cont)
                let collected = OutputBuffer()
                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty { handle.readabilityHandler = nil } else { collected.append(data) }
                }
                process.terminationHandler = { _ in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    collected.append(pipe.fileHandleForReading.readDataToEndOfFile())
                    once.resume(collected.string)
                }
                do {
                    try process.run()
                } catch {
                    log.log("helper \(url.path) didn't start: \(error)")
                    once.resume(nil)
                    return
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning {
                        log.log("helper \(command.arguments.first ?? "") overran \(Int(timeout)) s; stopping it")
                        process.interrupt()
                        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                            if process.isRunning { process.terminate() }
                        }
                    }
                }
            }
        } onCancel: {
            if process.isRunning { process.interrupt() }
        }
    }
}

private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ d: Data) { lock.withLock { data.append(d) } }
    var string: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}
