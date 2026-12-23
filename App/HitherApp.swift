import HitherCore
import HitherSystem
import Sparkle
import SwiftUI

@main
struct HitherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        AppLanguage.followTextDirection()
        #if DEBUG
        // Before the menu exists: it reads the devices' Bluetooth state.
        if WindowGallery.renderIfAsked() { exit(0) }
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(controller: delegate.controller, updater: delegate.updater.updater)
        } label: {
            MenuBarIcon(controller: delegate.controller)
        }
        .menuBarExtraStyle(.menu)

        Window("Link Your Other Mac", id: LinkView.windowID) {
            LinkView(controller: delegate.controller)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = AppController()
    /// Sparkle: checks the appcast in the latest GitHub release daily (and
    /// shortly after launch), downloads updates in the background, verifies
    /// the EdDSA signature and Developer ID, and installs them.
    lazy var updater = SPUStandardUpdaterController(startingUpdater: !relocating, updaterDelegate: nil, userDriverDelegate: nil)
    private var relocating = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The old self-installed copy (updated in place by Sparkle) moves
        // itself to Applications, starts that copy and quits.
        if SelfInstaller.moveLegacyCopyIfNeeded(log: controller.log) {
            relocating = true
            NSApp.terminate(nil)
            return
        }
        // Started by that moving copy: wait for it to quit first, or the
        // single-instance check below would see it and quit this copy.
        let mover = InstallLocation.relocatedFromPID(arguments: ProcessInfo.processInfo.arguments)
        Task { @MainActor in
            if let mover { await Self.waitForExit(of: mover, upTo: 15) }
            // An old copy in Application Support: quit it, remove its login
            // item and delete it, before it counts as a second Hither.
            let removedLegacy = await SelfInstaller.removeLegacyCopyIfPresent(log: controller.log)
            if AppController.anotherInstanceIsRunning() {
                NSApp.terminate(nil)
                return
            }
            _ = updater
            controller.start()
            if removedLegacy { controller.setLaunchAtLogin(true) }
        }
    }

    private static func waitForExit(of pid: Int32, upTo seconds: Double) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        relocating ? .terminateNow : controller.shouldTerminate()
    }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: s) else { return }
        controller.handle(url)
    }
}

private struct MenuBarIcon: View {
    @ObservedObject var controller: AppController

    var body: some View {
        Image(systemName: controller.iconName)
            .accessibilityLabel("Hither")
    }
}
