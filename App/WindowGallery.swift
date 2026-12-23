#if DEBUG
import AppKit
import HitherCore
import HitherSystem
import SwiftUI

/// Debug only: draws the windows in the app's current language to PNGs and
/// quits, to look for clipped or badly wrapped text. scripts/render-windows.sh
/// runs it once per language. Nothing starts: no Bluetooth, helper or network.
@MainActor
enum WindowGallery {
    static let flag = "--render-windows"

    /// Returns true when the app was started only to draw its windows.
    static func renderIfAsked(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return false }
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: arguments[i + 1])
        let keyboard = ManagedDevice(address: "aa-bb-cc-dd-ee-01", name: "Magic Keyboard", kind: .keyboard)
        let mouse = ManagedDevice(address: "aa-bb-cc-dd-ee-02", name: "Magic Mouse", kind: .mouse)
        let found = NearbyLink.Found(id: "work", name: "Work MacBook", check: "482 913", theyConfirmed: false)
        let controller = AppController(checksBluetoothPermission: false)

        func draw(_ name: String, _ view: some View) {
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 100, height: 100),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
        }

        controller.stageForSnapshot(devices: [keyboard, mouse], lastResult: .gaveUp([keyboard, mouse]),
                                    troubleDevices: [keyboard, mouse], isLinked: true, peerName: "Work MacBook")
        draw("troubleshoot-both", TroubleshootView(controller: controller) {})
        controller.stageForSnapshot(devices: [keyboard], phase: .pulling(waitingFor: [keyboard], hint: .powerCycle), troubleDevices: [keyboard])
        draw("troubleshoot-keyboard", TroubleshootView(controller: controller) {})
        controller.stageForSnapshot(nearbyFound: [found], nearbyConfirmed: found.id)
        draw("link-nearby", LinkView(controller: controller, live: false))
        controller.stageForSnapshot(isLinked: true)
        draw("link-choose", LinkView(controller: controller, mode: .choose, live: false))
        controller.stageForSnapshot(isTryingCode: true)
        draw("link-show", LinkView(controller: controller, mode: .show(.init("7K3M-9QXP-2RTV-H4WZ")!), live: false))
        draw("link-failed", LinkView(controller: controller, mode: .enter, typed: "7K3M-9QXP-2RTV-H4WZ", attempt: .failed, live: false))
        return true
    }
}
#endif
