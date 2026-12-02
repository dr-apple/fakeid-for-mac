import LocalAuthentication
import Security
import SwiftUI

/// Tries every part of the app without locking the Mac.
struct TestTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var filler: PromptFiller
    @State private var recognition = false
    @State private var running = false
    @State private var result: (text: String, ok: Bool)?

    var body: some View {
        Form {
            Section(L("test.parts")) {
                row(L("step.camera"), model.cameraAllowed)
                row(L("step.ax"), model.accessibilityAllowed)
                row(L("step.face"), model.hasFace)
                row(L("step.password"), model.hasPassword)
                row(L("test.keychain"), model.hasPassword && !model.keychainDenied)
                LabeledContent(L("test.engine"), value: SharedEmbedder.shared.summary ?? L("test.loading"))
            }
            Section(L("test.face")) {
                HStack {
                    Text(L("test.detail")).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("test.button")) { recognition = true }.disabled(!model.hasFace || !model.cameraAllowed)
                }
            }
            Section(L("test.prompt")) {
                Text(L("test.prompt.detail", PromptFiller.shortcut)).font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button(L("test.prompt.admin")) { run { await Self.adminPrompt() } }
                    Button(L("test.prompt.user")) { run { await Self.userPrompt() } }
                }
                .disabled(running || !model.fillPrompts || model.status != .ready)
                if !model.fillPrompts { Text(L("test.prompt.off")).font(.callout) }
                if let result {
                    Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(result.ok ? .green : .red)
                }
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    LabeledContent(L("test.field"), value: filler.focusedField)
                }
                if let last = filler.lastResult { LabeledContent(L("test.last"), value: last) }
            }
            Section(L("test.lock")) {
                Text(L("test.lock.detail")).font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $recognition) { FaceCaptureView(mode: .test, model: model) }
        .onAppear { model.refresh(); model.probeKeychain() }
    }

    private func row(_ title: String, _ ok: Bool) -> some View {
        LabeledContent(title) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle").foregroundStyle(ok ? .green : .red)
        }
    }

    private func run(_ action: @escaping () async -> Bool) {
        running = true
        result = nil
        Task {
            let ok = await action()
            result = (L(ok ? "test.prompt.ok" : "test.prompt.no"), ok)
            running = false
        }
    }

    /// Opens a genuine administrator dialog. The right is never used and is
    /// given back at once.
    private static func adminPrompt() async -> Bool {
        await Task.detached {
            var auth: AuthorizationRef?
            guard AuthorizationCreate(nil, nil, [], &auth) == errAuthorizationSuccess, let auth else { return false }
            defer { AuthorizationFree(auth, [.destroyRights]) }
            return "system.privilege.admin".withCString { name in
                var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
                return withUnsafeMutablePointer(to: &item) { p in
                    var rights = AuthorizationRights(count: 1, items: p)
                    return AuthorizationCopyRights(auth, &rights, nil, [.interactionAllowed, .extendRights], nil) == errAuthorizationSuccess
                }
            }
        }.value
    }

    private static func userPrompt() async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("test.prompt.reason"))) ?? false
    }
}
