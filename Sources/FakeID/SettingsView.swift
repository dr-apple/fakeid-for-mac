import AVFoundation
import Combine
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: Updater
    @State var tab = 0
    private let poll = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        TabView(selection: $tab) {
            SetupTab(model: model).tabItem { Label(L("tab.setup"), systemImage: "face.smiling") }.tag(0)
            SecurityTab(model: model).tabItem { Label(L("tab.security"), systemImage: "lock.shield") }.tag(1)
            TestTab(model: model, filler: .shared).tabItem { Label(L("tab.test"), systemImage: "checklist") }.tag(3)
            GeneralTab(model: model, updater: updater).tabItem { Label(L("tab.general"), systemImage: "gearshape") }.tag(2)
        }
        .padding(16)
        .frame(width: 560, height: 560)
        .onReceive(poll) { _ in
            // Permissions are granted in System Settings, outside this window.
            if model.cameraAllowed != Permissions.camera || model.accessibilityAllowed != Permissions.accessibility {
                model.refresh()
            }
        }
    }
}

private struct Step<Content: View>: View {
    let done: Bool, title: String, detail: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            content
        }
        .padding(.vertical, 4)
    }
}

private struct SetupTab: View {
    @ObservedObject var model: AppModel
    @State private var enrolling = false
    @State private var askPassword = false

    var body: some View {
        Form {
            Section {
                Label(model.status.text, systemImage: model.status == .ready ? "checkmark.seal.fill" : "info.circle")
                    .foregroundStyle(model.status == .ready ? .green : .primary)
                if model.status == .keychainDenied {
                    HStack {
                        Text(L("keychain.explain")).font(.callout)
                        Spacer()
                        Button(L("keychain.grant")) { model.grantKeychain() }
                    }
                }
            }
            Section {
                Step(done: model.cameraAllowed, title: L("step.camera"), detail: L("step.camera.detail")) {
                    if !model.cameraAllowed {
                        Button(L("allow")) { Task { await Permissions.requestCamera(); model.refresh() } }
                    }
                }
                Step(done: model.accessibilityAllowed, title: L("step.ax"), detail: L("step.ax.detail")) {
                    if !model.accessibilityAllowed { Button(L("allow")) { Permissions.requestAccessibility() } }
                }
                Step(done: model.hasFace, title: L("step.face"), detail: L("step.face.detail")) {
                    Button(L(model.hasFace ? "again" : "setUp")) {
                        Task { if await Account.confirm(L("auth.face")) { enrolling = true } }
                    }
                    .disabled(!model.cameraAllowed)
                }
                Step(done: model.hasPassword, title: L("step.password"), detail: L("step.password.detail")) {
                    Button(L(model.hasPassword ? "change" : "setUp")) { askPassword = true }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $enrolling) { FaceCaptureView(mode: .enroll, model: model) }
        .sheet(isPresented: $askPassword) { PasswordSheet(model: model) }
    }
}

private struct PasswordSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var busy = false
    @State private var wrong = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("password.title")).font(.headline)
            Text(L("password.detail")).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField(L("password.field"), text: $password).onSubmit(save)
            if wrong { Text(L("password.wrong")).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button(L("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("save"), action: save).keyboardShortcut(.defaultAction).disabled(password.isEmpty || busy)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onDisappear { password = "" }
    }

    private func save() {
        guard !busy, !password.isEmpty else { return }
        busy = true
        Task {
            if await model.savePassword(password) { dismiss() } else { wrong = true; password = "" }
            busy = false
        }
    }
}

private struct SecurityTab: View {
    @ObservedObject var model: AppModel
    @State private var name = ""
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { model.strict }, set: { on in Task { await model.setStrict(on) } })) {
                    Text(L("strict"))
                    Text(L("strict.detail"))
                }
                Toggle(isOn: Binding(get: { model.lightCheck }, set: { on in Task { await model.setLightCheck(on) } })) {
                    Text(L("light"))
                    Text(L("light.detail"))
                }
            }
            Section(L("prompts")) {
                Toggle(isOn: Binding(get: { model.fillPrompts }, set: { on in Task { await model.setFillPrompts(on) } })) {
                    Text(L("prompts.toggle"))
                    Text(L("prompts.detail", PromptFiller.shortcut))
                }
                Toggle(L("prompts.return"), isOn: $model.pressReturn).disabled(!model.fillPrompts)
            }
            Section(L("networks")) {
                Text(L("networks.detail")).font(.callout).foregroundStyle(.secondary)
                ForEach(model.trusted) { n in
                    HStack {
                        Text(n.name)
                        Spacer()
                        Button(L("remove")) { model.removeNetwork(n.id) }
                    }
                }
                if model.currentNetworkTrusted {
                    Label(L("networks.current"), systemImage: "checkmark").foregroundStyle(.green)
                } else {
                    HStack {
                        TextField(L("networks.name"), text: $name, prompt: Text(L("networks.prompt")))
                        Button(L("networks.trust")) {
                            let n = name.isEmpty ? L("networks.prompt") : name
                            Task { await model.trustCurrentNetwork(name: n); name = "" }
                        }
                        .disabled(Network.currentID() == nil)
                    }
                }
            }
            Section {
                Text(L("caveat")).font(.callout).foregroundStyle(.secondary)
                Button(L("delete"), role: .destructive) { confirmDelete = true }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(L("delete.confirm"), isPresented: $confirmDelete) {
            Button(L("delete"), role: .destructive) { model.deleteEverything() }
        }
    }
}

private struct GeneralTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: Updater

    var body: some View {
        Form {
            Section {
                Toggle(L("menu.enabled"), isOn: $model.enabled)
                Toggle(isOn: Binding(get: { UserDefaults.standard.object(forKey: "lockOverlay") as? Bool ?? true },
                                     set: { UserDefaults.standard.set($0, forKey: "lockOverlay"); model.objectWillChange.send() })) {
                    Text(L("overlay.toggle"))
                    Text(L("overlay.detail"))
                }
                Toggle(L("login"), isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin))
                Picker(L("camera"), selection: $model.cameraID) {
                    Text(L("camera.auto")).tag(String?.none)
                    ForEach(Camera.devices, id: \.uniqueID) { Text($0.localizedName).tag(String?.some($0.uniqueID)) }
                }
            }
            Section(L("updates")) {
                Toggle(L("updates.auto"), isOn: $updater.automatic)
                HStack {
                    Text(stateText)
                    Spacer()
                    if case .available = updater.state {
                        Button(L(updater.canInstall ? "updates.install" : "updates.page")) { Task { await updater.install() } }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button(L("updates.check")) { Task { await updater.check() } }
                            .disabled(updater.state == .checking || updater.state == .installing)
                    }
                }
                if case .available = updater.state, let notes = updater.manifest?.notes, !notes.isEmpty {
                    Text(notes).font(.callout).foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent(L("version"), value: AppInfo.version)
                Link(L("source"), destination: AppInfo.repository)
            }
        }
        .formStyle(.grouped)
    }

    private var stateText: String {
        switch updater.state {
        case .idle: L("updates.idle")
        case .checking: L("updates.checking")
        case .upToDate: L("updates.current")
        case .available(let v): L("updates.available", v)
        case .installing: L("updates.installing")
        case .failed(let m): m
        }
    }
}
