import AppKit
import FakeIDCore
import Security

/// Installs releases from GitHub. Three independent checks have to pass:
/// Ed25519 signature of the manifest, SHA-256 of the archive, and the new app
/// must carry the same code signing identity as the running one.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    enum State: Equatable { case idle, checking, upToDate, available(String), installing, failed(String) }

    @Published private(set) var state: State = .idle
    @Published var automatic: Bool { didSet { UserDefaults.standard.set(automatic, forKey: "autoUpdate") } }
    @Published private(set) var lastCheck: Date?
    private(set) var manifest: UpdateManifest?
    private var timer: Timer?

    private static let base = AppInfo.repository.appendingPathComponent("releases/latest/download")
    private static let publicKey = Bundle.main.object(forInfoDictionaryKey: "FakeIDUpdateKey") as? String ?? ""

    private init() { automatic = UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.background() }
        }
        Task { try? await Task.sleep(for: .seconds(15)); await background() }
    }

    private func background() async {
        guard automatic, !Screen.isLocked else { return }
        await check()
    }

    func check() async {
        guard state != .checking, state != .installing else { return }
        state = .checking
        do {
            let data = try await fetch("update.json", limit: 100_000)
            let sig = try await fetch("update.json.sig", limit: 1000)
            let m = try UpdateManifest.verified(data, signatureBase64: String(decoding: sig, as: UTF8.self),
                                                publicKeyBase64: Self.publicKey)
            lastCheck = Date()
            if m.isUpgrade(from: AppInfo.version, system: ProcessInfo.processInfo.operatingSystemVersion) {
                manifest = m
                state = .available(m.version)
            } else {
                state = .upToDate
            }
        } catch UpdateManifest.Failure.badSignature {
            state = .failed(L("update.badSignature"))
        } catch {
            state = .failed(L("update.offline"))
        }
    }

    /// Self-built copies have no stable identity and cannot verify a successor.
    var canInstall: Bool { (try? Self.ownRequirement()) != nil && !isTranslocated }
    private var isTranslocated: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }

    func install() async {
        guard let m = manifest, state != .installing else { return }
        guard canInstall else { NSWorkspace.shared.open(AppInfo.repository.appendingPathComponent("releases/latest")); return }
        state = .installing
        do {
            let target = Bundle.main.bundleURL
            let staging = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                      appropriateFor: target, create: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            // The tag, not "latest", so that the file belongs to this manifest.
            let url = AppInfo.repository.appendingPathComponent("releases/download/v\(m.version)/\(m.file)")
            let (tmp, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let zip = staging.appendingPathComponent(m.file)
            try FileManager.default.moveItem(at: tmp, to: zip)
            try await Task.detached { try Self.unpackAndVerify(zip, m, staging) }.value
            let fresh = staging.appendingPathComponent("out/FakeID.app")
            let undo = Handover.snapshot()
            do {
                try await Task.detached {
                    try Handover.give(to: fresh.appendingPathComponent("Contents/MacOS/FakeID"),
                                      requirement: Self.ownRequirement())
                }.value
            } catch Handover.Failure.notTrusted {
                throw Handover.Failure.notTrusted
            } catch {
                // Not fatal: the new version asks for access or the password.
                log.error("handover: \(error.localizedDescription)")
            }
            do {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: fresh)
            } catch {
                undo()
                throw error
            }
            relaunch(target)
        } catch {
            log.error("update: \(error.localizedDescription)")
            state = .failed(L("update.installFailed"))
        }
    }

    private nonisolated static func unpackAndVerify(_ zip: URL, _ m: UpdateManifest, _ staging: URL) throws {
        guard try m.matches(file: zip) else { throw CocoaError(.fileReadCorruptFile) }
        let out = staging.appendingPathComponent("out")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, out.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        let app = out.appendingPathComponent("FakeID.app")
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        let status = SecStaticCodeCheckValidity(code, flags, try ownRequirement())
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleShortVersionString"] as? String == m.version else { throw CocoaError(.fileReadCorruptFile) }
    }

    /// The running app's designated requirement, unless it is ad-hoc signed.
    private nonisolated static func ownRequirement() throws -> SecRequirement {
        func check(_ s: OSStatus) throws { if s != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(s)) } }
        var me: SecCode?, still: SecStaticCode?, requirement: SecRequirement?, info: CFDictionary?
        try check(SecCodeCopySelf([], &me))
        try check(SecCodeCopyStaticCode(me!, [], &still))
        try check(SecCodeCopySigningInformation(still!, SecCSFlags(rawValue: kSecCSSigningInformation), &info))
        let flags = ((info as? [String: Any])?[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        guard flags & SecCodeSignatureFlags.adhoc.rawValue == 0 else { throw CocoaError(.featureUnsupported) }
        try check(SecCodeCopyDesignatedRequirement(still!, [], &requirement))
        return requirement!
    }

    private func fetch(_ name: String, limit: Int) async throws -> Data {
        var request = URLRequest(url: Self.base.appendingPathComponent(name))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= limit else { throw URLError(.badServerResponse) }
        return data
    }

    private func relaunch(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Path and pid are passed as arguments, not pasted into the script.
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"", "sh",
                       String(ProcessInfo.processInfo.processIdentifier), app.path]
        try? p.run()
        NSApp.terminate(nil)
    }
}
