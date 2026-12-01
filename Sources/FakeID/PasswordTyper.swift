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
}
