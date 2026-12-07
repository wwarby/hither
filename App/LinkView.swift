import HitherCore
import SwiftUI

/// Linking the two Macs, once: one shows a code, the other types it.
struct LinkView: View {
    static let windowID = "link"
    @ObservedObject var controller: AppController
    @Environment(\.dismiss) private var dismiss

    enum Mode { case choose, show(LinkCode), enter }
    @State private var mode: Mode = .choose
    @State private var typed = ""
    @State private var status: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch mode {
            case .choose:
                Text("Link your other Mac").font(.title2.weight(.semibold))
                Text("Hither runs on both Macs. Linking lets this Mac ask the other one to let go of the keyboard when you pull it here. Do this once: show a code on one Mac and type it on the other.")
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Show a Code") {
                        let code = LinkCode.random()
                        Task { _ = await controller.linkWith(code) }
                        mode = .show(code)
                    }
                    .keyboardShortcut(.defaultAction)
                    Button("Enter a Code") { mode = .enter }
                }
            case .show(let code):
                Text("Type this on your other Mac").font(.title2.weight(.semibold))
                Text(code.description)
                    .font(.system(size: 30, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
                Text("In Hither's menu on the other Mac: Other Mac › Link Your Other Mac… › Enter a Code.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let name = controller.peerName, controller.peerVia != nil {
                    Label("Linked with \(name)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("Waiting for the other Mac…", systemImage: "hourglass").foregroundStyle(.secondary)
                }
                HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
            case .enter:
                Text("Enter the code from your other Mac").font(.title2.weight(.semibold))
                TextField("XXXX-XXXX-XXXX-XXXX", text: $typed)
                    .font(.system(size: 20, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submit)
                if let status { Text(status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Button("Back") { mode = .choose; status = nil }
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    Button("Link", action: submit)
                        .keyboardShortcut(.defaultAction)
                        .disabled(LinkCode(typed) == nil || working)
                }
            }
        }
        .padding(24)
        .frame(width: 440)
    }

    private func submit() {
        guard let code = LinkCode(typed), !working else { return }
        working = true
        status = "Looking for your other Mac…"
        Task {
            let result = await controller.linkWith(code)
            working = false
            switch result {
            case let .reply(response, via):
                status = "Linked with \(response.from) over \(via.rawValue)."
                try? await Task.sleep(for: .seconds(1.5))
                dismiss()
            case .unreachable:
                status = "Saved. The other Mac didn't answer yet: check Hither is running there and showing this code. They'll find each other when both are awake."
            }
        }
    }
}
