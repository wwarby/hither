import AppKit
import HitherCore
import SwiftUI

/// Walks the owner through getting a device here when Hither can't do it by
/// itself. Hither keeps trying the whole time, so the window closes on its
/// own once the device turns up, whichever step did it.
struct TroubleshootView: View {
    @ObservedObject var controller: AppController
    let close: () -> Void

    var body: some View {
        let devices = controller.troubleDevices
        let noun = devices.isEmpty ? DeviceKind.keyboard.nounInSentence : devices.spokenListInSentence
        VStack(alignment: .leading, spacing: 16) {
            Text("Let's get your \(noun) here").font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            status
            if !arrived {
                if let intro = Troubleshooting.intro(isTrying: controller.phase != .idle) {
                    Text(intro)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 12) {
                    let steps = Troubleshooting.steps(for: devices, otherMac: controller.otherMacForTroubleshooting,
                                                      probablyQuiet: controller.deviceProbablyQuiet)
                    ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                        stepRow(index + 1, step)
                    }
                }
            }
            // One row, or two when a language's button names are too long for it.
            ViewThatFits(in: .horizontal) {
                HStack {
                    helpButtons
                    Spacer()
                    closingButtons
                }
                VStack(spacing: 10) {
                    HStack { helpButtons; Spacer() }
                    HStack { Spacer(); closingButtons }
                }
            }
        }
        .padding(24)
        .frame(width: 500)
        .onChange(of: arrived) { _, now in
            guard now else { return }
            Task { try? await Task.sleep(for: .seconds(2.5)); if arrived { close() } }
        }
    }

    @ViewBuilder private var helpButtons: some View {
        if !arrived {
            Button("Show Log") { controller.showLog() }
            Button("Report an Issue…") { NSWorkspace.shared.open(AppController.issuesURL) }
        }
    }

    @ViewBuilder private var closingButtons: some View {
        if !arrived && controller.phase == .idle {
            Button("Try Again") { controller.pull(controller.troubleDevices) }
                .keyboardShortcut(.defaultAction)
        }
        Button(arrived ? "Done" : "Close", action: close)
            .keyboardShortcut(arrived ? .defaultAction : .cancelAction)
    }

    private var arrived: Bool {
        !controller.troubleDevices.isEmpty && controller.troubleDevices.allSatisfy { d in controller.here.contains { $0.address == d.address } }
    }

    @ViewBuilder private var status: some View {
        if arrived {
            Label("Connected. You're all set.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else if controller.phase != .idle {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(controller.progressText ?? String(localized: "Trying to connect…", comment: "Troubleshooter status while Hither works.")).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Label("Hither has stopped trying. Do the steps below, then click Try Again.", systemImage: "pause.circle")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stepRow(_ number: Int, _ step: Troubleshooting.Step) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: "\(number)")
                .font(.callout.weight(.semibold).monospacedDigit())
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(step.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if step.kind == .settings {
                    Button("Open Bluetooth Settings") { controller.openBluetoothSettings() }
                        .padding(.top, 2)
                }
            }
        }
    }
}

/// The troubleshooting window, opened from the menu or by itself when a pull
/// the owner asked for is struggling. A plain NSWindow, so the controller
/// can open it without a SwiftUI scene.
@MainActor
final class TroubleshootWindow {
    private static var window: NSWindow?

    static func show(controller: AppController) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Hither"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: TroubleshootView(controller: controller) { TroubleshootWindow.close() })
        w.center()
        window = w
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { window = nil }
        }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func close() { window?.close() }
}
