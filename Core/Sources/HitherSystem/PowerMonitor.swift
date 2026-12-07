import AppKit
import HitherCore
import IOKit
import IOKit.pwr_mgt

/// Sleep, wake and shutdown.
///
/// NSWorkspace's willSleep can't hold sleep off, so a release started there
/// can freeze halfway. IOKit's system power notifications wait for an
/// acknowledgement: we give it once the keyboard has been let go (or after
/// `maxSleepDelay`, whichever is first).
///
/// Wake uses NSWorkspace's didWake and screensDidWake, which fire on a full
/// wake the owner can see. Power Nap's dark wakes run the app with the lid
/// shut; nothing may take a keyboard then.
@MainActor
public final class PowerMonitor {
    /// Before sleep. Call the completion when done; sleep waits for it.
    public var onWillSleep: ((@escaping @Sendable () -> Void) -> Void)?
    public var onDidWake: (() -> Void)?
    /// Logging out, restarting or shutting down.
    public var onWillPowerOff: (() -> Void)?

    /// IOKit waits up to about 30 s for an acknowledgement.
    public static let maxSleepDelay: TimeInterval = 15

    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var observers: [NSObjectProtocol] = []

    // IOMessage.h's iokit_common_msg() macros don't import into Swift.
    private static let canSystemSleep: UInt32 = 0xE000_0270
    private static let systemWillSleep: UInt32 = 0xE000_0280

    public init() {}

    public func start(log: EventLog) {
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(refcon, &notifyPort, { refcon, _, messageType, argument in
            guard let refcon else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.handle(messageType, argument) }
        }, &notifier)
        if rootPort != 0, let notifyPort {
            CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(notifyPort).takeUnretainedValue(), .commonModes)
        } else {
            log.log("IORegisterForSystemPower failed: sleep can't be held off for a release")
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onDidWake?() }
            })
        }
        observers.append(ws.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onWillPowerOff?() }
        })
    }

    private func handle(_ messageType: UInt32, _ argument: UnsafeMutableRawPointer?) {
        let id = Int(bitPattern: argument)
        switch messageType {
        case Self.canSystemSleep:
            IOAllowPowerChange(rootPort, id)
        case Self.systemWillSleep:
            let port = rootPort
            let ack = AckOnce { IOAllowPowerChange(port, id) }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.maxSleepDelay) { ack.fire() }
            if let onWillSleep { onWillSleep { ack.fire() } } else { ack.fire() }
        default:
            break
        }
    }

    /// True when the main display is on: a full wake, not a dark wake.
    public static var displayAwake: Bool { CGDisplayIsAsleep(CGMainDisplayID()) == 0 }

    public static func lidState() -> LidState {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(service) }
        func flag(_ key: String) -> Bool? {
            guard service != 0, let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() else { return nil }
            return value as? Bool
        }
        // Desktops have no AppleClamshellState: never closed.
        return LidState(closed: flag("AppleClamshellState") ?? false, causesSleep: flag("AppleClamshellCausesSleep") ?? true)
    }
}

private final class AckOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (() -> Void)?
    init(_ action: @escaping () -> Void) { self.action = action }
    func fire() {
        let a = lock.withLock { () -> (() -> Void)? in let a = action; action = nil; return a }
        a?()
    }
}
