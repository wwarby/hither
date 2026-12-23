import AppKit
import HitherCore
import HitherSystem
import SwiftUI

/// Linking the two Macs, once, and optionally. By default both Macs find
/// each other nearby and show the same six-digit number; a code shown on one
/// and typed on the other is the fallback. Nothing is saved until the two
/// Macs have actually heard each other, so giving up part way leaves things
/// as they were.
struct LinkView: View {
    static let windowID = "link"
    @ObservedObject var controller: AppController
    @Environment(\.dismiss) private var dismiss

    enum Mode: Equatable { case nearby, choose, show(LinkCode), enter }
    /// `linked` carries the other Mac's name, nil when it isn't known.
    enum Attempt: Equatable { case idle, looking, failed, linked(String?) }

    @State private var mode: Mode = .nearby
    @State private var typed = ""
    @State private var attempt: Attempt = .idle
    @State private var attemptTask: Task<Void, Never>?
    @FocusState private var fieldFocused: Bool
    /// False only in snapshot tests: show the given state without starting
    /// to look for the other Mac or resetting on appear.
    private let live: Bool

    init(controller: AppController, mode: Mode = .nearby, typed: String = "", attempt: Attempt = .idle, live: Bool = true) {
        self.controller = controller
        _mode = State(initialValue: mode)
        _typed = State(initialValue: typed)
        _attempt = State(initialValue: attempt)
        self.live = live
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch mode {
            case .nearby: nearby
            case .choose: choose
            case .show(let code): show(code)
            case .enter: enter
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear { if live { startAfresh() } }
        .onChange(of: controller.linkWindowOpenings) { _, _ in startAfresh() }
        .onDisappear {
            guard live else { return }
            attemptTask?.cancel()
            controller.stopNearby()
            controller.cancelLinking()
            controller.nearbyOutcome = nil
            reset()
        }
    }

    // MARK: Nearby

    private var nearby: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Link your other Mac").font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Text("This is optional. Linking lets this Mac ask your other Mac to let go of your keyboard and mouse while it's awake, so they come over in one click. Without it, Hither guides you instead.")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
            Text("On your other Mac, choose Other Mac › Link Your Other Mac… in Hither's menu, and keep both windows open.")
                .fixedSize(horizontal: false, vertical: true)
            nearbyStatus
            HStack {
                Button("Use a Code Instead") {
                    controller.stopNearby()
                    mode = .choose
                }
                .buttonStyle(.link)
                .disabled(isNearbyBusy)
                Spacer()
                if case .linked = controller.nearbyOutcome {
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    private var isNearbyBusy: Bool {
        if case .linking = controller.nearbyOutcome { true } else if case .linked = controller.nearbyOutcome { true } else { false }
    }

    @ViewBuilder private var nearbyStatus: some View {
        switch controller.nearbyOutcome {
        case .linking(let name):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Linking with \(name)…").foregroundStyle(.secondary)
            }
        case .linked(let name):
            Label("Linked with \(name)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let name):
            VStack(alignment: .leading, spacing: 10) {
                Label("Couldn't finish linking with \(name). Nothing was saved.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { controller.startNearby() }
            }
        case nil:
            if controller.nearbyFound.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for your other Mac nearby…").foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(controller.nearbyFound) { mac in nearbyRow(mac) }
                    Text("Check that both Macs show the same number, then click Link on both.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// One Mac found nearby: its name, the number to compare and Link on
    /// one line, and what to do next on its own line below, at full width,
    /// so it doesn't wrap beside the number however long the name is.
    private func nearbyRow(_ mac: NearbyLink.Found) -> some View {
        let clickedHere = controller.nearbyConfirmed == mac.id
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: "laptopcomputer")
                .font(.system(size: 22))
                .foregroundStyle(.tint)
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 14) {
                    Text(mac.name)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    // Marked as left to right: Arabic or Hebrew would swap the two
                    // groups of digits, and the Macs' numbers wouldn't match.
                    Text(verbatim: "\u{2066}\(mac.check)\u{2069}")
                        .font(.system(size: 22, weight: .medium, design: .monospaced))
                        .fixedSize()
                    Button("Link") { controller.confirmNearby(mac.id) }
                        .keyboardShortcut(controller.nearbyFound.count == 1 ? .defaultAction : nil)
                        .disabled(clickedHere)
                }
                Group {
                    if clickedHere {
                        Text("Now click Link on \(mac.name)")
                    } else if mac.theyConfirmed {
                        Text("Clicked Link on \(mac.name)")
                    } else {
                        Text("Shows this number too")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }

    // MARK: Choose

    private var choose: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Link with a code").font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Text("Use this if your Macs can't find each other nearby. Show a code on one Mac and type it on the other.")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
            VStack(spacing: 10) {
                ChoiceButton(symbol: "number.square", title: "Show a Code on This Mac",
                             detail: "Then type it on your other Mac.") {
                    let code = LinkCode.random()
                    controller.showCode(code)
                    mode = .show(code)
                }
                ChoiceButton(symbol: "keyboard", title: "Type a Code From Your Other Mac",
                             detail: "Use this if the other Mac is already showing one.") {
                    mode = .enter
                    fieldFocused = true
                }
            }
            if controller.isLinked {
                Label(alreadyLinkedNote, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Back") {
                    mode = .nearby
                    controller.startNearby()
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
    }

    // MARK: Show

    private func show(_ code: LinkCode) -> some View {
        let linkedName = controller.isLinked && !controller.isTryingCode ? Self.linkedWith(controller.peerName) : nil
        return VStack(alignment: .leading, spacing: 18) {
            Text("Type this code on your other Mac").font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(code.description)
                    .font(.system(size: 30, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code.description, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless)
                    .help("Copy the code")
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.1)))
            Text("On the other Mac, open Hither's menu and choose Other Mac › Link Your Other Mac… › Use a Code Instead › Type a Code From Your Other Mac.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let linkedName {
                Label(linkedName, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for your other Mac… Keep this window open until it links.").foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                if linkedName == nil {
                    Button("Back") { controller.cancelLinking(); mode = .choose }
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                } else {
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    // MARK: Enter

    private var enter: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Type the code from your other Mac").font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            TextField("XXXX-XXXX-XXXX-XXXX", text: $typed)
                .font(.system(size: 22, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .disabled(attempt == .looking)
                .onSubmit(submit)
                .onChange(of: typed) { _, new in
                    let shown = LinkCode.formatting(new)
                    if shown != new { typed = shown }
                    if attempt == .failed { attempt = .idle }
                    if LinkCode(shown) != nil, attempt == .idle { submit() }
                }
            Group {
                switch attempt {
                case .idle:
                    Text("Letters and numbers only: the dashes go in by themselves.").foregroundStyle(.secondary)
                case .looking:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Looking for your other Mac…").foregroundStyle(.secondary)
                    }
                case .failed:
                    Label("No Mac answered with this code. Check it matches the one on your other Mac, that its window is still open there, and that both Macs are on the same network or have Bluetooth on. Nothing was saved.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                case .linked(let name):
                    Label(Self.linkedWith(name), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Back") {
                    attemptTask?.cancel()
                    controller.cancelLinking()
                    attempt = .idle
                    typed = ""
                    mode = .choose
                }
                .disabled(isLinkedNow)
                Spacer()
                Group {
                    if attempt == .failed {
                        Button("Try Again", action: submit)
                    } else {
                        Button("Link", action: submit)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(LinkCode(typed) == nil || attempt == .looking || isLinkedNow)
            }
        }
    }

    /// "Linked with <name>", or a whole sentence of its own when the name
    /// isn't known, so no translation has to splice a phrase in.
    static func linkedWith(_ name: String?) -> String {
        if let name {
            String(localized: "Linked with \(name)", comment: "Link window, once linked. Argument: the other Mac's name.")
        } else {
            String(localized: "Linked with your other Mac", comment: "Link window, once linked, when the other Mac's name isn't known.")
        }
    }

    private var alreadyLinkedNote: String {
        if let name = controller.peerName {
            String(localized: "Linked to \(name) now. A new link replaces it, but only once the new one works.",
                   comment: "Link window, choosing how to link while already linked. Argument: the other Mac's name.")
        } else {
            String(localized: "Linked to your other Mac now. A new link replaces it, but only once the new one works.",
                   comment: "Link window, choosing how to link while already linked, when the other Mac's name isn't known.")
        }
    }

    private var isLinkedNow: Bool { if case .linked = attempt { true } else { false } }

    private func submit() {
        guard let code = LinkCode(typed), attempt != .looking, !isLinkedNow else { return }
        attempt = .looking
        attemptTask = Task {
            let linked = await controller.enterCode(code)
            guard !Task.isCancelled else { return }
            if linked {
                attempt = .linked(controller.peerName)
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { dismiss() }
            } else {
                attempt = .failed
                fieldFocused = true
            }
        }
    }

    private func startAfresh() {
        attemptTask?.cancel()
        controller.cancelLinking()
        reset()
        controller.startNearby()
    }

    private func reset() {
        attemptTask = nil
        mode = .nearby
        typed = ""
        attempt = .idle
    }
}

/// A big, plain row for one of the two ways to link.
private struct ChoiceButton: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(.tint)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(12)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}
