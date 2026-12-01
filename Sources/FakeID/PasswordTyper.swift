import CoreGraphics
import Foundation

/// Types into the lock screen the way a keyboard would.
enum PasswordTyper {
    enum Outcome { case typed, aborted }

    static func type(_ password: String, isLocked: () -> Bool = { Screen.isLocked }) -> Outcome {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return .aborted }

        func key(_ code: CGKeyCode, flags: CGEventFlags = [], text: String? = nil) -> Bool {
            // If the screen opened meanwhile, the next key would land in some app.
            guard isLocked() else { return false }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return false }
                event.flags = flags
                if let text {
                    let units = Array(text.utf16)
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                }
                event.post(tap: .cghidEventTap)
            }
            usleep(12_000)
            return true
        }

        // A space brings up the password field; then clear whatever is in it.
        guard key(49) else { return .aborted }
        usleep(450_000)
        guard key(0, flags: .maskCommand), key(51) else { return .aborted }
        usleep(60_000)
        for character in password {
            guard key(0, text: String(character)) else { return .aborted }
        }
        usleep(40_000)
        return key(36) ? .typed : .aborted
    }

    /// Types into a system dialog that has the keyboard. Key codes are limited
    /// to ones that mean the same on every keyboard layout.
    static func fill(_ password: String, into pid: pid_t, pressReturn: Bool) -> Outcome {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return .aborted }

        func key(_ code: CGKeyCode, flags: CGEventFlags = [], text: String? = nil) -> Bool {
            guard SystemPrompt.stillFocused(pid) else { return false }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return false }
                // Explicit, so that a shortcut still held down does not leak in.
                event.flags = flags
                if let text {
                    let units = Array(text.utf16)
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                }
                event.post(tap: .cghidEventTap)
            }
            usleep(12_000)
            return true
        }

        // To the end of the line, then delete back to its start.
        guard key(124, flags: .maskCommand), key(51, flags: .maskCommand) else { return .aborted }
        usleep(60_000)
        for character in password {
            guard key(0, text: String(character)) else { return .aborted }
        }
        usleep(40_000)
        return !pressReturn || key(36) ? .typed : .aborted
    }
}
