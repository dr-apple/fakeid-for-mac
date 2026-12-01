import AppKit
import ApplicationServices
import Security

/// Recognises genuine macOS password dialogs.
enum SystemPrompt {
    /// Apple's own dialogs only. loginwindow is left out on purpose: the lock
    /// screen has its own, stricter path.
    private static let requirement: SecRequirement? = {
        let ids = ["com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent",
                   "com.apple.LocalAuthenticationRemoteService"]
        let text = "anchor apple and (" + ids.map { "identifier \"\($0)\"" }.joined(separator: " or ") + ")"
        var r: SecRequirement?
        SecRequirementCreateWithString(text as CFString, [], &r)
        return r
    }()

    /// The process whose password field has the keyboard. macOS switches secure
    /// input on for exactly as long as such a field is focused.
    static var secureInputOwner: pid_t? {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any],
              let pid = (d["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value, pid > 0 else { return nil }
        return pid
    }

    /// Checks the signature of the running process, not its name.
    static func isGenuine(_ pid: pid_t) -> Bool {
        guard let requirement else { return false }
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    /// Asked again before every key.
    static func stillFocused(_ pid: pid_t) -> Bool {
        guard !Screen.isLocked, secureInputOwner == pid else { return false }
        // If accessibility can name the focused app, it has to agree.
        var value: CFTypeRef?
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return true }
        let element = value as! AXUIElement
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success else { return true }
        return owner == pid
    }
}
