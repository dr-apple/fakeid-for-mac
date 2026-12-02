import AppKit
import SwiftUI
import FakeIDCore

/// A status line on top of the lock screen. macOS hides every app window
/// there, so this uses a private WindowServer layer, the same one the system
/// uses for notifications on the lock screen. If that ever disappears, the
/// overlay simply stays off. It never takes clicks or keys.
@MainActor
final class LockOverlay: ObservableObject {
    static let shared = LockOverlay()

    enum Message: Equatable {
        case look, blink, light, unlocking, rejected, noLight, timeout, off(String)

        var text: String {
            switch self {
            case .look: L("overlay.look")
            case .blink: L("overlay.blink")
            case .light: L("overlay.light")
            case .noLight: L("overlay.noLight")
            case .unlocking: L("overlay.unlocking")
            case .rejected: L("overlay.rejected")
            case .timeout: L("overlay.timeout")
            case .off(let reason): "FakeID: " + reason
            }
        }

        var symbol: String {
            switch self {
            case .look: "camera.fill"
            case .blink: "eye"
            case .light: "lightbulb.fill"
            case .noLight: "lightbulb.slash"
            case .unlocking: "lock.open.fill"
            case .rejected, .off: "exclamationmark.triangle.fill"
            case .timeout: "moon.zzz.fill"
            }
        }
    }

    private static let size = NSSize(width: 1000, height: 48)
    @Published private(set) var message: Message?
    private var window: NSWindow?
    private var space: UInt64 = 0
    private var generation = 0
    private let sky = SkyLight()

    /// `linger` hides it again after that many seconds.
    func show(_ m: Message, linger: TimeInterval? = nil) {
        guard UserDefaults.standard.object(forKey: "lockOverlay") as? Bool ?? true, Screen.isLocked,
              let window = prepare() else { return }
        generation += 1
        let run = generation
        message = m
        place(window)
        window.alphaValue = 1
        if let linger {
            DispatchQueue.main.asyncAfter(deadline: .now() + linger) { [weak self] in
                if self?.generation == run { self?.hide() }
            }
        }
    }

    func hide() {
        generation += 1
        message = nil
        window?.alphaValue = 0
        if space != 0, !ScreenFlash.shared.isOn { sky?.hide(space) }
    }

    /// Puts another window into the lock screen layer, below the status line.
    func adopt(_ w: NSWindow) -> Bool {
        guard let sky, makeSpace() else { return false }
        sky.move(w.windowNumber, to: space)
        if let window { sky.move(window.windowNumber, to: space) } // back on top
        sky.show(space)
        return true
    }

    func releaseSpace() {
        if space != 0, message == nil { sky?.hide(space) }
    }

    private func makeSpace() -> Bool {
        guard let sky else { return false }
        if space == 0 { space = sky.makeSpace(above: 400) }
        return space != 0
    }

    private func prepare() -> NSWindow? {
        guard let sky, makeSpace() else { return nil }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: .borderless,
                             backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.ignoresMouseEvents = true
            w.hasShadow = false
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            let host = NSHostingView(rootView: OverlayView(overlay: self))
            host.sizingOptions = [] // the window keeps its size, the text stays centred
            w.contentView = host
            w.alphaValue = 0
            w.level = .floating
            w.orderFrontRegardless()
            sky.move(w.windowNumber, to: space)
            window = w
        }
        sky.show(space)
        return window
    }

    /// Low and centred, clear of the clock and the password field.
    private func place(_ w: NSWindow) {
        guard let screen = NSScreen.screens.first else { return }
        let f = screen.frame
        w.setFrame(NSRect(x: f.midX - Self.size.width / 2, y: f.minY + f.height * 0.1,
                          width: Self.size.width, height: Self.size.height), display: true)
    }
}

private struct OverlayView: View {
    @ObservedObject var overlay: LockOverlay

    var body: some View {
        if let m = overlay.message {
            // Not Label: outside a normal window it may show only the icon.
            HStack(spacing: 8) {
                Image(systemName: m.symbol)
                Text(m.text).lineLimit(1).fixedSize()
            }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(height: 40)
                .background(.black.opacity(0.45), in: Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Colours every screen for the light check. Never takes clicks or keys.
@MainActor
final class ScreenFlash {
    static let shared = ScreenFlash()
    private var windows: [NSWindow] = []
    private(set) var isOn = false

    func show(_ colour: FlashChallenge.Colour) {
        let screens = NSScreen.screens
        while windows.count < screens.count {
            let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
            w.ignoresMouseEvents = true
            w.hasShadow = false
            w.isReleasedWhenClosed = false
            w.animationBehavior = .none
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            windows.append(w)
        }
        let locked = Screen.isLocked
        for (w, screen) in zip(windows, screens) {
            w.backgroundColor = colour == .red ? NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
                                               : NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
            w.setFrame(screen.frame, display: false)
            w.level = locked ? .normal : .screenSaver
            w.alphaValue = 1
            if !isOn {
                w.orderFrontRegardless()
                // macOS hides every normal window on the lock screen.
                if locked { _ = LockOverlay.shared.adopt(w) }
            }
            w.display()
        }
        isOn = true
    }

    func hide() {
        guard isOn else { return }
        isOn = false
        for w in windows { w.alphaValue = 0; w.orderOut(nil) }
        LockOverlay.shared.releaseSpace()
    }
}

/// The few private SkyLight calls needed, looked up at run time.
private struct SkyLight {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias Level = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Spaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias Add = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    private let cid: Int32
    private let create: Create, level: Level, showSpaces: Spaces, hideSpaces: Spaces, add: Add

    init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { return nil }
        func f<T>(_ name: String, _: T.Type) -> T? { dlsym(h, name).map { unsafeBitCast($0, to: T.self) } }
        guard let connection = f("SLSMainConnectionID", Connection.self),
              let create = f("SLSSpaceCreate", Create.self),
              let level = f("SLSSpaceSetAbsoluteLevel", Level.self),
              let show = f("SLSShowSpaces", Spaces.self),
              let hide = f("SLSHideSpaces", Spaces.self),
              let add = f("SLSSpaceAddWindowsAndRemoveFromSpaces", Add.self) else { return nil }
        (cid, self.create, self.level, showSpaces, hideSpaces, self.add) = (connection(), create, level, show, hide, add)
    }

    func makeSpace(above absoluteLevel: Int32) -> UInt64 {
        let s = create(cid, 1, nil)
        _ = level(cid, s, absoluteLevel)
        return s
    }

    func move(_ window: Int, to space: UInt64) { _ = add(cid, space, [NSNumber(value: window)] as CFArray, 7) }
    func show(_ space: UInt64) { _ = showSpaces(cid, [NSNumber(value: space)] as CFArray) }
    func hide(_ space: UInt64) { _ = hideSpaces(cid, [NSNumber(value: space)] as CFArray) }
}
