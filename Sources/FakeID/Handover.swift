import Foundation
import Security

/// Passes the Keychain items to a new build during an update.
///
/// macOS ties Keychain items of apps without an Apple team ID to the exact
/// build. So the old version starts the new one, checks the *running* process
/// against its own signing requirement, deletes its items and sends their
/// content through an anonymous pipe. The new version stores them as its own.
enum Handover {
    private struct Secrets: Codable { var items: [String: Data] }
    private static let all: [Keychain.Item] = [.password, .faceKey]

    enum Failure: Error { case notTrusted, notAdopted }

    static func give(to executable: URL, requirement: SecRequirement) throws {
        var secrets = Secrets(items: [:])
        for item in all {
            if let data = try Keychain.read(item, interactive: false) { secrets.items[item.rawValue] = data }
        }
        guard !secrets.items.isEmpty else { return }
        let payload = try JSONEncoder().encode(secrets)

        let child = Process(), pipe = Pipe()
        child.executableURL = executable
        child.arguments = ["--adopt"]
        child.standardInput = pipe
        // A child that dies early must not take this process down with SIGPIPE.
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try child.run()
        guard isTrusted(pid: child.processIdentifier, requirement) else {
            child.terminate()
            throw Failure.notTrusted
        }
        all.forEach(Keychain.delete)
        try? pipe.fileHandleForWriting.write(contentsOf: payload)
        try? pipe.fileHandleForWriting.close()
        child.waitUntilExit()
        guard child.terminationStatus == 0 else {
            try restore(secrets)
            throw Failure.notAdopted
        }
    }

    /// If the update fails after the handover, take the items back.
    static func snapshot() -> () -> Void {
        let saved = Secrets(items: Dictionary(uniqueKeysWithValues: all.compactMap { item in
            ((try? Keychain.read(item, interactive: false)) ?? nil).map { (item.rawValue, $0) }
        }))
        return { try? restore(saved) }
    }

    /// Runs in the new version. Never overwrites existing items.
    static func adopt() -> Bool {
        guard let data = try? FileHandle.standardInput.readToEnd(), data.count < 100_000,
              let secrets = try? JSONDecoder().decode(Secrets.self, from: data),
              !all.contains(where: Keychain.exists) else { return false }
        return (try? restore(secrets)) != nil
    }

    private static func restore(_ secrets: Secrets) throws {
        for item in all {
            if let data = secrets.items[item.rawValue] { try Keychain.write(data, item) }
        }
    }

    private static func isTrusted(pid: pid_t, _ requirement: SecRequirement) -> Bool {
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
