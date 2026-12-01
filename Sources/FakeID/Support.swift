import AppKit
import ApplicationServices
import AVFoundation
import CryptoKit
import FakeIDCore
import LocalAuthentication
import OpenDirectory
import os
import SystemConfiguration

func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), arguments: args)
}

let log = Logger(subsystem: "io.github.dr-apple.fakeid", category: "app")

enum AppInfo {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    static let repository = URL(string: "https://github.com/dr-apple/fakeid-for-mac")!
    static let modelID = "auraface-v1-p8"
    static var modelURL: URL? { Bundle.main.url(forResource: "AuraFace", withExtension: "mlmodelc") }
    static let supportDirectory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FakeID")
}

/// Login keychain access. Items are bound to this app's code signature.
enum Keychain {
    private static let service = "io.github.dr-apple.fakeid"
    enum Item: String { case password = "login-password", faceKey = "face-key" }

    static func write(_ data: Data, _ item: Item) throws {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword,
                                      kSecAttrService: service, kSecAttrAccount: item.rawValue]
        // Recreate, so that an item made by an older build gets a fresh access list.
        delete(item)
        var add = query
        add[kSecValueData] = data
        add[kSecAttrLabel] = "FakeID for Mac"
        add[kSecAttrSynchronizable] = false
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw error(status) }
    }

    /// With `interactive: false` macOS never shows a dialog; needed on the lock screen.
    static func read(_ item: Item, interactive: Bool) throws -> Data? {
        let context = LAContext()
        context.interactionNotAllowed = !interactive
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                      kSecAttrAccount: item.rawValue, kSecReturnData: true,
                                      kSecUseAuthenticationContext: context]
        var out: CFTypeRef?
        lock.lock()
        defer { lock.unlock() }
        // The login keychain ignores the context, so switch dialogs off as well.
        var before: DarwinBoolean = true
        SecKeychainGetUserInteractionAllowed(&before)
        SecKeychainSetUserInteractionAllowed(interactive)
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        SecKeychainSetUserInteractionAllowed(before.boolValue)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw error(status) }
        return out as? Data
    }

    static func delete(_ item: Item) {
        let status = SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                    kSecAttrAccount: item.rawValue] as CFDictionary)
        guard status != errSecSuccess, status != errSecItemNotFound else { return }
        // Without an Apple team ID macOS ties items to the exact build, so one
        // left behind by another build has to go via the system tool.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["delete-generic-password", "-s", service, "-a", item.rawValue]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }

    /// Does not decrypt and therefore never asks.
    static func exists(_ item: Item) -> Bool {
        SecItemCopyMatching([kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                             kSecAttrAccount: item.rawValue] as CFDictionary, nil) == errSecSuccess
    }

    static func faceKey(create: Bool, interactive: Bool) throws -> SymmetricKey? {
        if let d = try read(.faceKey, interactive: interactive) { return SymmetricKey(data: d) }
        guard create else { return nil }
        let key = SymmetricKey(size: .bits256)
        try write(key.withUnsafeBytes { Data($0) }, .faceKey)
        return key
    }

    private static let lock = NSLock()
    private static func error(_ s: OSStatus) -> NSError { NSError(domain: NSOSStatusErrorDomain, code: Int(s)) }
}

enum Account {
    /// FakeID must never answer its own questions.
    @MainActor private(set) static var isConfirming = false

    /// Asks macOS whether the password is right before it is ever stored.
    static func verify(password: String) -> Bool {
        guard let node = try? ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication)),
              let record = try? node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
        else { return false }
        return (try? record.verifyPassword(password)) != nil
    }

    /// Touch ID or password. Guards everything that could let someone else in.
    @MainActor static func confirm(_ reason: String) async -> Bool {
        isConfirming = true
        defer { isConfirming = false }
        return (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

enum Permissions {
    static var camera: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }
    static var accessibility: Bool { AXIsProcessTrusted() }

    static func requestCamera() async {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        } else if !camera {
            open("Privacy_Camera")
        }
    }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

/// Identifies the network by the router's hardware address. Unlike the Wi-Fi
/// name this needs no location permission and also works with Ethernet.
enum Network {
    static func currentID() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "FakeID" as CFString, nil, nil),
              let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let service = global["PrimaryService"] as? String,
              let info = SCDynamicStoreCopyValue(store, "State:/Network/Service/\(service)/IPv4" as CFString) as? [String: Any],
              let mac = info["ARPResolvedHardwareAddress"] as? String, !mac.isEmpty else { return nil }
        return SHA256.hash(data: Data("fakeid:\(mac.lowercased())".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct TrustedNetwork: Codable, Identifiable, Equatable {
    var id: String
    var name: String
}

/// What the lock screen is doing right now.
enum Screen {
    static var isLocked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool ?? false)
            && (d[kCGSessionOnConsoleKey as String] as? Bool ?? false)
    }

    static var isDisplayAsleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }

    static var secondsSinceInput: TimeInterval {
        let kinds: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .mouseMoved, .scrollWheel]
        return kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }

    static var secondsSinceKey: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
    }
}
