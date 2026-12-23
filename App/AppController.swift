import AppKit
import Combine
import CoreBluetooth
import HitherCore
import HitherSystem
import IOBluetooth
import ServiceManagement

/// Owns everything: settings, the Bluetooth helper, the link to the other
/// Mac, the switch coordinator, sleep and wake. The menu reads its
/// published state and calls its actions.
@MainActor
final class AppController: NSObject, ObservableObject {
    nonisolated static let bundleID = Bundle.main.bundleIdentifier ?? "com.wwarby.hither"
    static let repoURL = URL(string: "https://github.com/wwarby/hither")!
    static let issuesURL = repoURL.appending(path: "issues")
    private static let settingsKey = "settings.v1"
    private static let loginItemSetupKey = "loginItemSetUp"
    private static let instanceKey = "instanceID"
    /// Devices let go of on the way to sleep or shutdown, to take back after.
    private static let letGoKey = "letGoOnPowerDown"

    @Published var settings: HitherSettings {
        didSet {
            guard settings != oldValue else { return }
            save()
        }
    }
    @Published private(set) var phase: SwitchCoordinator.Phase = .idle
    @Published private(set) var lastResult: SwitchCoordinator.Result?
    /// Apple keyboards, mice and trackpads this Mac knows, for the Devices menu.
    @Published private(set) var candidates: [DeviceInfo] = []
    /// What the owner last asked to bring here, for the troubleshooting window.
    @Published private(set) var troubleDevices: [ManagedDevice] = []
    /// The troubleshooting window opens by itself once per pull the owner asked for.
    private var troubleshooterShownForPull = true
    @Published private(set) var localStates: [String: LocalState] = [:]
    /// What the other Mac said it holds; nil if it hasn't answered lately.
    @Published private(set) var peerHeld: Set<String>?
    @Published private(set) var peerVia: PeerTransportKind?
    @Published private(set) var peerName: String?
    @Published private(set) var isLinked = false
    /// A code is on screen or being typed, and the other Mac hasn't answered yet.
    @Published private(set) var isTryingCode = false
    /// Macs found by nearby linking, while the link window is looking.
    @Published private(set) var nearbyFound: [NearbyLink.Found] = []
    @Published private(set) var nearbyConfirmed: String?
    enum NearbyOutcome: Equatable { case linking(String), linked(String), failed(String) }
    /// After both Macs clicked Link: how the new link is going.
    @Published var nearbyOutcome: NearbyOutcome?
    /// Bumped each time the menu opens the link window, so it starts afresh
    /// even if SwiftUI kept the old window's state.
    @Published private(set) var linkWindowOpenings = 0
    func openingLinkWindow() { linkWindowOpenings += 1 }
    @Published private(set) var launchAtLogin = false
    @Published private(set) var bluetoothAllowed: Bool
    @Published private(set) var bluetoothOn = true

    let log = HitherLog(category: "app")
    let bluetooth: HelperBluetooth
    let link: PeerLink
    /// Linking without a code, while the link window is open.
    let nearby: NearbyLink
    let coordinator: SwitchCoordinator
    private let power = PowerMonitor()
    private var permissionProbe: CBCentralManager?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var refreshTask: Task<Void, Never>?
    private var poweringOff = false
    private var started = false

    /// `checksBluetoothPermission` is false only in snapshot tests: asking
    /// from a process with no Bluetooth usage description (xctest) crashes it.
    init(checksBluetoothPermission: Bool = true) {
        settings = Self.loadSettings()
        bluetoothAllowed = checksBluetoothPermission ? CBManager.authorization == .allowedAlways : true
        let helper = Bundle.main.url(forAuxiliaryExecutable: "hither-bt")
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/hither-bt")
        bluetooth = HelperBluetooth(helperURL: helper, log: log)
        let defaults = UserDefaults.standard
        let instance = defaults.string(forKey: Self.instanceKey) ?? {
            let id = String(UUID().uuidString.prefix(8)).lowercased()
            defaults.set(id, forKey: Self.instanceKey)
            return id
        }()
        let name = Host.current().localizedName ?? "Mac"
        link = PeerLink(myName: name, instanceID: instance,
                        transports: [LANTransport(instanceID: instance, log: log), BLETransport(log: log)],
                        store: LinkStore(), log: log)
        nearby = NearbyLink(myName: name, instanceID: instance,
                            transports: [LANTransport(instanceID: instance, log: log,
                                                      defaults: UserDefaults(suiteName: "com.wwarby.hither.pairing") ?? .standard),
                                         BLETransport(log: log, partnerKey: "ble.pairingPartner")],
                            log: log)
        coordinator = SwitchCoordinator(bluetooth: bluetooth, peer: link, clock: SystemClock(), sleeper: TaskSleeper(), log: log)
        super.init()
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        log.log("launch \(Self.version) on \(ProcessInfo.processInfo.operatingSystemVersionString)")

        coordinator.onChange = { [weak self] in self?.syncFromCoordinator() }
        coordinator.onResult = { [weak self] result, reason in self?.finished(result, reason) }
        link.onRequest = { [weak self] request in
            guard let self else { return PeerResponse(re: request.id, ok: false, from: "", ts: 0) }
            return await self.coordinator.handle(request, devices: self.settings.devices, myName: self.link.myName,
                                                 now: Date().timeIntervalSince1970)
        }
        link.onLinked = { [weak self] name in
            guard let self else { return }
            self.isTryingCode = false
            self.isLinked = true
            self.peerName = name
            Task { await self.sayHello() }
        }
        nearby.onChange = { [weak self] in
            guard let self else { return }
            self.nearbyFound = self.nearby.found
            self.nearbyConfirmed = self.nearby.confirmed
        }
        nearby.onAgreed = { [weak self] key, name in
            guard let self else { return }
            self.nearbyOutcome = .linking(name)
            Task {
                let linked = await self.tryKey(key)
                guard self.nearbyOutcome == .linking(name) else { return }
                self.nearbyOutcome = linked ? .linked(self.peerName ?? name) : .failed(name)
            }
        }
        link.onPeerInfo = { [weak self] name, known in
            guard let self else { return }
            self.peerName = name
            if let known { self.settings.merge(fromPeer: known) }
        }
        power.onWillSleep = { [weak self] done in self?.willSleep(done) ?? done() }
        power.onDidWake = { [weak self] in self?.didWake() }
        power.onWillPowerOff = { [weak self] in self?.poweringOff = true }
        power.start(log: log)

        setUpLoginItemOnFirstLaunch()
        requestBluetoothPermission()
        isLinked = link.isLinked
        peerName = link.peerName
        link.start()
        startWatchingConnections()
        Task { await rescan() }
        Task { await sayHello() }
        startRefreshLoop()
        // A shutdown let the devices go; take them back now.
        takeBackAfterPowerDown()
        refresh()
    }

    /// Quitting from the menu keeps the keyboard where it is. Logging out,
    /// restarting or shutting down lets it go, like sleep does.
    func shouldTerminate() -> NSApplication.TerminateReply {
        guard poweringOff else { return .terminateNow }
        let letGo = PowerPolicy.letGo(on: .powerOff, settings: settings, lid: PowerMonitor.lidState(), pairedHere: pairedHere)
        guard !letGo.isEmpty else { return .terminateNow }
        Task {
            let released = await coordinator.release(letGo)
            rememberLetGo(released)
            log.log("let go of \(released.spokenList.lowercased()) for shutdown")
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    static func anotherInstanceIsRunning() -> Bool {
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains { $0.processIdentifier != me && !$0.isTerminated }
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

    // MARK: - Actions

    var pairedHere: [ManagedDevice] { settings.devices.filter { bluetooth.state(of: $0.address).paired } }
    var here: [ManagedDevice] { settings.devices.filter { localStates[$0.address]?.isHere ?? false } }
    var away: [ManagedDevice] { settings.devices.filter { !(localStates[$0.address]?.isHere ?? false) } }

    /// Everything that isn't here (the hither://pull URL).
    func pull() { pull(away) }

    func pull(_ devices: [ManagedDevice]) {
        let wanted = devices.filter { d in away.contains { $0.address == d.address } }
        guard !wanted.isEmpty else { return }
        troubleDevices = wanted
        troubleshooterShownForPull = false
        coordinator.pull(wanted, reason: .user)
    }

    func showTroubleshooter() {
        if troubleDevices.isEmpty { troubleDevices = away.isEmpty ? settings.devices : away }
        troubleshooterShownForPull = true
        TroubleshootWindow.show(controller: self)
    }

    /// Something has gone wrong worth helping with: a pull is struggling, or gave up.
    var needsHelp: Bool {
        if case .pulling(_, hint: let hint) = phase, hint != .none { return true }
        if case .gaveUp? = lastResult, phase == .idle { return true }
        if case .needsPIN? = lastResult, phase == .idle { return true }
        return false
    }

    /// Past the point where a key press helps (about 30 s after a release).
    var deviceProbablyQuiet: Bool {
        if case .pulling(_, hint: .powerCycle) = phase { return true }
        if case .gaveUp? = lastResult, phase == .idle { return true }
        return false
    }

    var otherMacForTroubleshooting: Troubleshooting.OtherMac {
        guard isLinked else { return .notLinked }
        let name = peerName ?? String(localized: "Your other Mac", comment: "Stands in for the other Mac's name at the start of a sentence.")
        guard peerVia != nil, let held = peerHeld else { return .unreachable(name: name) }
        return troubleDevices.contains { held.contains($0.address) } ? .holds(name: name) : .doesNotHold(name: name)
    }

    func sendToOtherMac() {
        let devices = here.isEmpty ? pairedHere : here
        guard !devices.isEmpty else { return }
        Task {
            let result = await coordinator.send(devices)
            if case .unreachable = result { log.log("other Mac didn't answer; devices are free for whichever Mac pulls next") }
            await refreshPeer()
            refresh()
        }
    }

    func letGo() {
        let devices = pairedHere
        guard !devices.isEmpty else { return }
        Task { _ = await coordinator.release(devices); refresh() }
    }

    func cancel() { coordinator.cancel() }

    func setManaged(_ device: ManagedDevice, _ on: Bool) {
        settings.setManaged(device, on)
    }

    func setLetGoWhenAsleep(_ on: Bool) { settings.letGoWhenAsleep = on }

    /// Starts looking for a nearby Mac with its link window open. The link's
    /// own transports pause meanwhile (one Bluetooth advert at a time).
    func startNearby() {
        nearbyOutcome = nil
        guard !nearby.isRunning, !link.isTrying else { return }
        link.stop()
        nearby.start()
    }

    func stopNearby() {
        guard nearby.isRunning else { return }
        nearby.stop()
        nearbyFound = []
        nearbyConfirmed = nil
        if !link.isTrying { link.start() }
    }

    /// The owner checked the number and clicked Link for this Mac.
    func confirmNearby(_ id: String) { nearby.confirm(id) }

    /// Shows a code here: it's tried, and saved when the other Mac types it.
    func showCode(_ code: LinkCode) {
        beginTrying(LinkKey(code: code))
    }

    /// Tries a code typed here. True once linked.
    func enterCode(_ code: LinkCode) async -> Bool {
        await tryKey(LinkKey(code: code))
    }

    /// Tries a new key for up to `patience` seconds, saying hello until the
    /// other Mac answers. True once linked; otherwise the old link is back.
    func tryKey(_ key: LinkKey, patience: TimeInterval = 20) async -> Bool {
        beginTrying(key)
        let deadline = Date().addingTimeInterval(patience)
        while link.isTrying, link.key == key, !Task.isCancelled {
            if case .reply = await sayHello() { return true }
            guard Date() < deadline else { break }
            try? await Task.sleep(for: .seconds(1))
        }
        if link.isTrying, link.key == key { cancelLinking() }
        return isLinked && link.key == key
    }

    /// Gives up on a new link the other Mac never answered; any earlier link stays.
    func cancelLinking() {
        guard link.isTrying else { return }
        link.cancelTrying()
        isTryingCode = false
        isLinked = link.isLinked
        peerName = link.peerName
        peerHeld = nil
        peerVia = nil
        if isLinked { Task { await sayHello() } }
    }

    private func beginTrying(_ key: LinkKey) {
        if nearby.isRunning {
            nearby.stop()
            nearbyFound = []
            nearbyConfirmed = nil
        }
        link.tryKey(key)
        isTryingCode = true
        isLinked = false
        peerName = nil
        peerHeld = nil
        peerVia = nil
    }

    func unlink() {
        link.unlink()
        isLinked = false
        isTryingCode = false
        peerName = nil
        peerHeld = nil
        peerVia = nil
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log.log("launch at login \(on): \(error)")
        }
        refresh()
    }

    /// Text is looked up in the language the app started in, so a new one
    /// takes effect by starting Hither again, which takes about a second.
    /// nil follows the Mac's own language.
    func setLanguage(_ code: String?) {
        guard code != AppLanguage.chosen else { return }
        AppLanguage.store(code)
        log.log("language: \(code ?? "same as this Mac"); restarting")
        SelfInstaller.startAgain(at: Bundle.main.bundleURL, log: log) { NSApp.terminate(nil) }
    }

    func openBluetoothSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
    }

    func showLog() {
        NSWorkspace.shared.activateFileViewerSelecting([HitherLog.defaultFileURL])
    }

    /// hither://pull, hither://send, hither://release: for Shortcuts,
    /// Raycast, a hotkey tool, or a script.
    func handle(_ url: URL) {
        guard url.scheme == "hither" else { return }
        log.log("url \(url.absoluteString)")
        switch url.host ?? url.path {
        case "pull": pull()
        case "send": sendToOtherMac()
        case "release": letGo()
        default: break
        }
    }

    // MARK: - Status for the menu

    var iconName: String {
        if !bluetoothAllowed || !bluetoothOn { return "keyboard.badge.exclamationmark" }
        if case .needsPIN? = lastResult { return "keyboard.badge.exclamationmark" }
        if case .gaveUp? = lastResult, phase == .idle { return "keyboard.badge.exclamationmark" }
        if phase != .idle { return "keyboard.badge.ellipsis" }
        return here.isEmpty ? "keyboard" : "keyboard.fill"
    }

    func whereabouts(_ d: ManagedDevice) -> StatusText.Whereabouts {
        StatusText.whereabouts(of: d, local: localStates[d.address] ?? LocalState(paired: false, connected: false),
                               peerHeld: peerHeld, peerName: peerName)
    }

    var progressText: String? { StatusText.progress(phase, peerName: peerName) }
    var resultText: String? { phase == .idle ? StatusText.result(lastResult) : nil }

    var linkStatus: String {
        if isTryingCode { return String(localized: "Linking…", comment: "Other Mac menu: status while a link is being made.") }
        guard isLinked else { return String(localized: "Not linked to another Mac", comment: "Other Mac menu: status.") }
        let name = peerName ?? Self.otherMacFallback
        switch peerVia {
        case .network?: return String(localized: "Linked to \(name) (over network)", comment: "Other Mac menu: status. Argument: the other Mac's name.")
        case .bluetooth?: return String(localized: "Linked to \(name) (over Bluetooth)", comment: "Other Mac menu: status. Argument: the other Mac's name.")
        case nil: return String(localized: "Linked to \(name) (not reachable now)", comment: "Other Mac menu: status. Argument: the other Mac's name.")
        }
    }

    /// Stands in for the other Mac's name inside a sentence when it isn't known.
    static var otherMacFallback: String {
        String(localized: "your other Mac", comment: "Stands in for the other Mac's name inside a sentence, e.g. 'Linked to your other Mac'.")
    }

    // MARK: - Sleep and wake

    private func willSleep(_ done: @escaping @Sendable () -> Void) {
        coordinator.cancel()
        let letGo = PowerPolicy.letGo(on: .sleep, settings: settings, lid: PowerMonitor.lidState(), pairedHere: pairedHere)
        guard !letGo.isEmpty else { done(); return }
        Task {
            let released = await coordinator.release(letGo)
            rememberLetGo(released)
            log.log("let go of \(released.spokenList.lowercased()) for sleep")
            done()
        }
    }

    private func didWake() {
        refresh()
        guard PowerMonitor.displayAwake else { return }  // a dark wake: hands off
        takeBackAfterPowerDown()
        Task { await refreshPeer() }
    }

    private func rememberLetGo(_ devices: [ManagedDevice]) {
        guard !devices.isEmpty, let data = try? JSONEncoder().encode(devices) else { return }
        UserDefaults.standard.set(data, forKey: Self.letGoKey)
    }

    private func takeBackAfterPowerDown() {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: Self.letGoKey),
              let devices = try? JSONDecoder().decode([ManagedDevice].self, from: data) else { return }
        defaults.removeObject(forKey: Self.letGoKey)
        let back = PowerPolicy.takeBack(letGo: devices, settings: settings)
        guard !back.isEmpty else { return }
        log.log("taking back \(back.spokenList.lowercased()) after waking")
        coordinator.pull(back, reason: .wake)
    }

    // MARK: - Keeping the menu current

    private func syncFromCoordinator() {
        phase = coordinator.phase
        lastResult = coordinator.lastResult
        refresh()
        // A pull the owner asked for that needs them: open the guide once.
        if !troubleshooterShownForPull, case .pulling(_, hint: .powerCycle) = phase {
            troubleshooterShownForPull = true
            Task { await refreshPeer() }
            TroubleshootWindow.show(controller: self)
        }
    }

    private func finished(_ result: SwitchCoordinator.Result, _ reason: SwitchCoordinator.Reason) {
        refresh()
        Task { await refreshPeer() }
    }

    private func refresh() {
        var states: [String: LocalState] = [:]
        for d in settings.devices { states[d.address] = bluetooth.state(of: d.address) }
        if states != localStates { localStates = states }
        bluetoothOn = bluetooth.poweredOn
        bluetoothAllowed = CBManager.authorization == .allowedAlways
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// What this Mac knows: paired devices and the managed ones. (macOS
    /// doesn't let Hither search for unpaired ones: IOBluetoothDeviceInquiry returns nothing for third-party apps.)
    func rescan() async {
        guard bluetoothAllowed else { return }
        guard let result = await bluetooth.list(extra: settings.devices.map(\.address)) else { return }
        candidates = result.devices.filter(\.isAppleInputDevice).sorted { $0.kind.sortOrder < $1.kind.sortOrder }
        settings.adopt(result.devices)
        refresh()
    }

    @discardableResult
    private func sayHello() async -> PeerSendResult {
        guard link.isLinked else { return .unreachable }
        let result = await link.send(.hello, devices: [], known: settings.devices, timeout: 4)
        apply(result)
        return result
    }

    private func refreshPeer() async {
        guard link.isLinked else { return }
        apply(await link.send(.status, devices: [], known: nil, timeout: 3))
    }

    private func apply(_ result: PeerSendResult) {
        switch result {
        case let .reply(response, via):
            peerHeld = Set(response.held)
            peerVia = via
            peerName = response.from
        case .unreachable:
            peerHeld = nil
            peerVia = nil
        }
    }

    private func startRefreshLoop() {
        refreshTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self else { return }
                self.refresh()
                tick += 1
                if tick % 4 == 0 && self.phase == .idle { await self.refreshPeer() }
                if tick % 20 == 0 && self.phase == .idle { await self.rescan() }
            }
        }
    }

    /// Connection changes show in the menu at once, without polling.
    private func startWatchingConnections() {
        guard bluetoothAllowed, connectNotification == nil else { return }
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))
    }

    // IOBluetooth posts these from a CoreBluetooth queue, not the main
    // thread, so they must be nonisolated: a main-actor @objc method traps
    // in the isolation check the moment any Bluetooth device connects.
    @objc nonisolated private func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        nonisolated(unsafe) let device = device
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.noteConnected(device) }
        }
    }

    @objc nonisolated private func deviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = device.addressString.flatMap(BluetoothAddress.normalize)
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.noteDisconnected(address) }
        }
    }

    private func noteConnected(_ device: IOBluetoothDevice) {
        if let address = device.addressString.flatMap(BluetoothAddress.normalize), disconnectNotifications[address] == nil {
            disconnectNotifications[address] = device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:)))
        }
        refresh()
    }

    private func noteDisconnected(_ address: String?) {
        if let address {
            disconnectNotifications.removeValue(forKey: address)?.unregister()
        }
        refresh()
    }

    // MARK: - Permission and login item

    /// IOBluetooth and CoreBluetooth share one permission; CoreBluetooth is
    /// the one that can ask for it.
    private func requestBluetoothPermission() {
        guard CBManager.authorization == .notDetermined else { return }
        permissionProbe = CBCentralManager(delegate: self, queue: .main)
    }

    private func setUpLoginItemOnFirstLaunch() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.loginItemSetupKey) else { return }
        defaults.set(true, forKey: Self.loginItemSetupKey)
        setLaunchAtLogin(true)
    }

    // MARK: - Persistence

    private static func loadSettings() -> HitherSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsKey),
              let s = try? JSONDecoder().decode(HitherSettings.self, from: data) else { return HitherSettings() }
        return s.sanitized()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
        refresh()
    }
}

extension AppController: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            refresh()
            if bluetoothAllowed {
                permissionProbe = nil
                startWatchingConnections()
                link.start()
                Task { await rescan() }
            }
        }
    }
}

#if DEBUG
extension AppController {
    /// Test-only: puts the published state where a window snapshot needs it,
    /// without Bluetooth, the helper or the other Mac. HitherAppTests uses it.
    func stageForSnapshot(devices: [ManagedDevice] = [], hereAddresses: Set<String> = [],
                          phase: SwitchCoordinator.Phase = .idle, lastResult: SwitchCoordinator.Result? = nil,
                          troubleDevices: [ManagedDevice] = [],
                          isLinked: Bool = false, peerName: String? = nil, peerVia: PeerTransportKind? = nil, peerHeld: Set<String>? = nil,
                          isTryingCode: Bool = false,
                          nearbyFound: [NearbyLink.Found] = [], nearbyConfirmed: String? = nil, nearbyOutcome: NearbyOutcome? = nil) {
        // Through the wrapper's storage: settings' didSet saves and refreshes
        // from Bluetooth, which a snapshot test mustn't touch.
        var staged = settings
        staged.devices = devices
        _settings = Published(initialValue: staged)
        localStates = Dictionary(uniqueKeysWithValues: devices.map {
            ($0.address, LocalState(paired: hereAddresses.contains($0.address), connected: hereAddresses.contains($0.address)))
        })
        self.phase = phase
        self.lastResult = lastResult
        self.troubleDevices = troubleDevices
        self.isLinked = isLinked
        self.peerName = peerName
        self.peerVia = peerVia
        self.peerHeld = peerHeld
        self.isTryingCode = isTryingCode
        self.nearbyFound = nearbyFound
        self.nearbyConfirmed = nearbyConfirmed
        self.nearbyOutcome = nearbyOutcome
    }
}
#endif
