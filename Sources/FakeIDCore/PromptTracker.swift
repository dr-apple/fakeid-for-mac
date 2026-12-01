import Foundation

/// Follows which process owns the focused password field and decides whether
/// FakeID may offer its help. One offer is used up per appearance, so a wrong
/// password is never typed twice into the same dialog.
public struct PromptTracker {
    public private(set) var offered: Int32?
    private var current: Int32?
    private var used = false

    public init() {}

    /// `owner` is nil if no password field has the focus. `isSystemDialog` is
    /// only asked when the owner changes.
    @discardableResult
    public mutating func feed(owner: Int32?, isSystemDialog: (Int32) -> Bool) -> Int32? {
        if owner != current {
            current = owner
            used = false
            offered = owner.flatMap { isSystemDialog($0) ? $0 : nil }
        }
        return used ? nil : offered
    }

    /// Takes the offer. Nil if there is none or it was taken before.
    public mutating func take() -> Int32? {
        guard !used, let offered else { return nil }
        used = true
        return offered
    }
}
