import AppKit
import AVFoundation
import FakeIDCore
import ServiceManagement

/// Settings, stored secrets and the state shown in the UI. Main thread only.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    enum Status: Equatable { case incomplete, ready, paused, passwordSuspended, faceSuspended, keychainDenied }

    private let defaults = UserDefaults.standard
    let store = EnrollmentStore(url: AppInfo.supportDirectory.appendingPathComponent("face.bin"))

    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: "enabled") } }
    @Published var cameraID: String? { didSet { defaults.set(cameraID, forKey: "cameraID") } }
    @Published private(set) var strict: Bool
    /// Red and blue flashes against photos and videos on a phone.
    @Published private(set) var lightCheck: Bool
    @Published private(set) var fillPrompts: Bool
    @Published var pressReturn: Bool { didSet { defaults.set(pressReturn, forKey: "pressReturn") } }
    @Published private(set) var trusted: [TrustedNetwork]
    @Published var policy: AttemptPolicy { didSet { save(policy, "policy") } }
    @Published private(set) var hasPassword = false
    @Published private(set) var hasFace = false
    @Published private(set) var keychainDenied = false
    @Published var cameraAllowed = false
    @Published var accessibilityAllowed = false
    @Published var launchAtLogin = false

    var threshold: Float { strict ? 0.55 : 0.45 }

    private init() {
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        cameraID = defaults.string(forKey: "cameraID")
        strict = defaults.bool(forKey: "strict")
        lightCheck = defaults.object(forKey: "lightCheck") as? Bool ?? true
        fillPrompts = defaults.bool(forKey: "fillPrompts")
        pressReturn = defaults.object(forKey: "pressReturn") as? Bool ?? true
        trusted = Self.load("trusted", from: defaults) ?? []
        policy = Self.load("policy", from: defaults) ?? AttemptPolicy()
        refresh()
    }

    func refresh() {
        cameraAllowed = Permissions.camera
        accessibilityAllowed = Permissions.accessibility
        hasPassword = Keychain.exists(.password)
        hasFace = store.exists && Keychain.exists(.faceKey)
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    var status: Status {
        if !(hasPassword && hasFace && cameraAllowed && accessibilityAllowed) { return .incomplete }
        if !enabled { return .paused }
        if keychainDenied { return .keychainDenied }
        if policy.passwordSuspended { return .passwordSuspended }
        if policy.faceSuspended { return .faceSuspended }
        return .ready
    }

    /// Checks while the user is present that the secrets can be read later
    /// without a dialog, for example after an update.
    func probeKeychain() {
        guard hasPassword || hasFace else { return keychainDenied = false }
        do {
            _ = try Keychain.read(.password, interactive: false)
            _ = try Keychain.read(.faceKey, interactive: false)
            keychainDenied = false
            log.notice("keychain readable")
        } catch {
            keychainDenied = true
            log.notice("keychain not readable")
        }
    }

    /// Lets macOS show its own "allow access" dialog.
    func grantKeychain() {
        do {
            // Writing the item back binds it to the running build.
            for item in [Keychain.Item.password, .faceKey] {
                if let data = try Keychain.read(item, interactive: true) { try Keychain.write(data, item) }
            }
        } catch {
            log.error("keychain access refused")
        }
        refresh()
        probeKeychain()
    }

    // MARK: Protected changes

    func savePassword(_ password: String) async -> Bool {
        let ok = await Task.detached { Account.verify(password: password) }.value
        guard ok else { return false }
        do { try Keychain.write(Data(password.utf8), .password) } catch { return false }
        policy.passwordSaved()
        refresh()
        probeKeychain()
        return true
    }

    /// Keychain and disk may be slow or show a dialog, so not on the main thread.
    func saveFace(_ vectors: [[Float]]) async throws {
        let store = store
        try await Task.detached {
            guard let key = try Keychain.faceKey(create: true, interactive: true) else { throw CocoaError(.fileWriteUnknown) }
            try store.save(Enrollment(modelID: AppInfo.modelID, vectors: vectors), key: key)
        }.value
        refresh()
        probeKeychain()
    }

    func loadFace(interactive: Bool) throws -> Enrollment? {
        guard let key = try Keychain.faceKey(create: false, interactive: interactive) else { return nil }
        return try store.load(key: key, modelID: AppInfo.modelID)
    }

    func deleteEverything() {
        Keychain.delete(.password)
        Keychain.delete(.faceKey)
        try? store.delete()
        trusted = []
        save(trusted, "trusted")
        policy = AttemptPolicy()
        fillPrompts = false
        defaults.set(false, forKey: "fillPrompts")
        refresh()
        probeKeychain()
    }

    func setStrict(_ on: Bool) async {
        // Only loosening needs proof of identity.
        if !on, !(await Account.confirm(L("auth.loosen"))) { return objectWillChange.send() }
        strict = on
        defaults.set(on, forKey: "strict")
    }

    func setLightCheck(_ on: Bool) async {
        if !on, !(await Account.confirm(L("auth.loosen"))) { return objectWillChange.send() }
        lightCheck = on
        defaults.set(on, forKey: "lightCheck")
    }

    func setFillPrompts(_ on: Bool) async {
        if on, !(await Account.confirm(L("auth.prompts"))) { return objectWillChange.send() }
        fillPrompts = on
        defaults.set(on, forKey: "fillPrompts")
    }

    var currentNetworkTrusted: Bool {
        guard let id = Network.currentID() else { return false }
        return trusted.contains { $0.id == id }
    }

    func trustCurrentNetwork(name: String) async {
        guard let id = Network.currentID(), !trusted.contains(where: { $0.id == id }),
              await Account.confirm(L("auth.trust")) else { return }
        trusted.append(TrustedNetwork(id: id, name: name))
        save(trusted, "trusted")
    }

    func removeNetwork(_ id: String) {
        trusted.removeAll { $0.id == id }
        save(trusted, "trusted")
    }

    func setLaunchAtLogin(_ on: Bool) {
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch {
            log.error("login item: \(error.localizedDescription)")
        }
        refresh()
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<T: Decodable>(_ key: String, from d: UserDefaults) -> T? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
