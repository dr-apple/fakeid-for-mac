import Foundation

/// Stops automatic unlocking after failures. Persisted, so that relaunching
/// the app does not reset the counters.
public struct AttemptPolicy: Codable, Equatable {
    public static let maxPasswordFailures = 2
    public static let maxRejectedScans = 5
    public static let scanTimeout: TimeInterval = 120

    public private(set) var passwordFailures = 0
    public private(set) var rejectedScans = 0

    public init() {}

    /// Wrong stored password: stays off until the password is saved again.
    public var passwordSuspended: Bool { passwordFailures >= Self.maxPasswordFailures }
    /// Unknown faces: stays off until the next manual unlock.
    public var faceSuspended: Bool { rejectedScans >= Self.maxRejectedScans }
    public var mayUnlock: Bool { !passwordSuspended && !faceSuspended }

    public mutating func passwordFailed() { passwordFailures += 1 }
    public mutating func scanRejected() { rejectedScans += 1 }
    public mutating func unlockedByFace() { passwordFailures = 0; rejectedScans = 0 }
    public mutating func unlockedManually() { rejectedScans = 0 }
    public mutating func passwordSaved() { passwordFailures = 0 }
}

/// Decides when a scan may start on the lock screen. Prevents locking by hand
/// from being undone at once because the user still sits in front of the Mac.
public struct ScanGate {
    public var grace: TimeInterval = 5
    private var lockedAt: TimeInterval?
    private var displayAwake = true
    private var consumedInput: TimeInterval = 0
    private var wakePending = false

    public init() {}

    public mutating func locked(at t: TimeInterval) {
        lockedAt = t
        consumedInput = t
        wakePending = false
    }
    public mutating func unlocked() { lockedAt = nil; wakePending = false }
    public mutating func displaySlept() { displayAwake = false; wakePending = false }
    public mutating func displayWoke() {
        if !displayAwake { wakePending = true }
        displayAwake = true
    }

    /// `lastInput` is the time of the latest keyboard, mouse or trackpad event.
    /// Each wake or input after the grace period allows exactly one scan.
    public mutating func shouldStart(now: TimeInterval, lastInput: TimeInterval) -> Bool {
        guard let lockedAt, displayAwake else { return false }
        if wakePending { wakePending = false; consumedInput = now; return true }
        guard lastInput > max(lockedAt + grace, consumedInput) else { return false }
        consumedInput = now
        return true
    }

    /// Call when a scan ended so that input during it does not trigger the next one.
    public mutating func scanEnded(at t: TimeInterval) { consumedInput = t }
}
