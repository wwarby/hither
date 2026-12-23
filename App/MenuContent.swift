import HitherCore
import Sparkle
import SwiftUI

/// The whole UI apart from linking: a native menu (MenuBarExtra .menu style).
struct MenuContent: View {
    @ObservedObject var controller: AppController
    let updater: SPUUpdater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if !controller.bluetoothAllowed {
            Text("Hither needs Bluetooth permission")
            Button("Allow Bluetooth…") { controller.openBluetoothSettings() }
            Divider()
        } else if !controller.bluetoothOn {
            Text("Bluetooth is off")
            Divider()
        }

        if controller.settings.devices.isEmpty {
            Text("No keyboard or mouse chosen yet")
            if controller.candidates.isEmpty {
                Text("Pair it once in System Settings › Bluetooth")
                Button("Open Bluetooth Settings…") { controller.openBluetoothSettings() }
            } else {
                Text("Choose yours under Devices")
            }
        }
        ForEach(controller.settings.devices) { d in
            Text(StatusText.line(for: d, controller.whereabouts(d)))
        }
        if let progress = controller.progressText {
            Text(progress)
        } else if let result = controller.resultText {
            Text(result)
        }
        if controller.needsHelp {
            Button("Help Me Connect It…") { controller.showTroubleshooter() }
        }

        Divider()

        if controller.phase == .idle {
            let choices = StatusText.bringChoices(controller.away)
            if choices.isEmpty {
                Button("Bring Here") {}.disabled(true)
            }
            ForEach(choices) { choice in
                Button(choice.title) { controller.pull(choice.devices) }
                    .disabled(!controller.bluetoothAllowed)
            }
            if controller.isLinked {
                Button(controller.peerName.map { String(localized: "Send to \($0)", comment: "Menu item. Argument: the other Mac's name.") }
                       ?? String(localized: "Send to Other Mac", comment: "Menu item, when the other Mac's name isn't known.")) { controller.sendToOtherMac() }
                    .disabled(controller.pairedHere.isEmpty)
            } else {
                Button("Let Go") { controller.letGo() }
                    .disabled(controller.pairedHere.isEmpty)
            }
        } else {
            Button("Stop") { controller.cancel() }
        }

        Divider()

        Menu("Devices") {
            ForEach(deviceChoices) { d in
                Toggle(d.displayName, isOn: Binding(
                    get: { controller.settings.devices.contains { $0.address == d.address } },
                    set: { controller.setManaged(d, $0) }))
            }
            if deviceChoices.isEmpty {
                Text("None paired with this Mac yet")
                Button("Pair One in Bluetooth Settings…") { controller.openBluetoothSettings() }
            }
            Divider()
            Button("Look Again") { Task { await controller.rescan() } }
        }
        Menu("Other Mac") {
            Text(controller.linkStatus)
            Divider()
            Button(controller.isLinked ? "Link Again…" : "Link Your Other Mac…") {
                controller.openingLinkWindow()
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: LinkView.windowID)
            }
            if controller.isLinked {
                Button("Unlink") { controller.unlink() }
            }
        }
        Toggle("Let Go When This Mac Sleeps or Shuts Down", isOn: Binding(
            get: { controller.settings.letGoWhenAsleep },
            set: { controller.setLetGoWhenAsleep($0) }))

        Divider()

        Toggle("Launch at Login", isOn: Binding(
            get: { controller.launchAtLogin },
            set: { controller.setLaunchAtLogin($0) }))
        Picker("Language", selection: Binding(
            get: { AppLanguage.chosen },
            set: { controller.setLanguage($0) })) {
            Text("Same as This Mac", comment: "Language menu, first choice: use the language macOS is set to.").tag(String?.none)
            Divider()
            ForEach(AppLanguage.choices) { Text(verbatim: $0.name).tag(String?.some($0.code)) }
        }
        .disabled(controller.phase != .idle)
        Button("Check for Updates…") { updater.checkForUpdates() }
        Button("Show Log") { controller.showLog() }
        Button("Hither \(AppController.version) on GitHub…") { NSWorkspace.shared.open(AppController.repoURL) }
        Button("Report an Issue…") { NSWorkspace.shared.open(AppController.issuesURL) }
            .help("Hither comes with no support. Issues are read on a best-endeavours basis, with no guarantee they'll be fixed.")
        Button("Quit Hither") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// Managed devices first, then other Apple input devices this Mac knows.
    private var deviceChoices: [ManagedDevice] {
        var out = controller.settings.devices
        for c in controller.candidates where !out.contains(where: { $0.address == c.address }) { out.append(c.asManaged) }
        return out
    }
}
