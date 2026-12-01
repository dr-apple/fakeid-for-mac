import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = AppModel.shared
    private let updater = Updater.shared
    private var controller: UnlockController?
    private var item: NSStatusItem?
    private var window: NSWindow?
    private var bag: Set<AnyCancellable> = []

    nonisolated override init() { super.init() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A second copy would type the password twice.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 { return NSApp.terminate(nil) }

        installEditMenu()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item?.menu = menu
        model.probeKeychain()
        controller = UnlockController(model: model)
        SharedEmbedder.shared.preload()
        model.objectWillChange.merge(with: updater.objectWillChange)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                self?.updateIcon()
                PromptFiller.shared.update()
            }.store(in: &bag)
        updateIcon()
        PromptFiller.shared.update()
        if let i = CommandLine.arguments.firstIndex(of: "--snapshots"), CommandLine.arguments.count > i + 1 {
            return snapshots(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
        }
        if CommandLine.arguments.contains("--update") {
            Task { await updater.check(); await updater.install() }
        }
        updater.start()
        if model.status == .incomplete || model.status == .keychainDenied { showSettings() }
    }

    /// Never visible, but without it paste and Cmd-W do not work.
    private func installEditMenu() {
        let main = NSMenu(), edit = NSMenu(title: "Edit"), holder = NSMenuItem()
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        holder.submenu = edit
        main.addItem(holder)
        NSApp.mainMenu = main
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return true
    }

    /// Development aid: renders the settings pages to PNG files and quits.
    private func snapshots(into directory: URL) {
        showSettings()
        Task {
            for tab in 0..<4 {
                let w = NSWindow(contentViewController: NSHostingController(
                    rootView: SettingsView(model: model, updater: updater, tab: tab)))
                w.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .seconds(1))
                if let v = w.contentView?.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: directory.appendingPathComponent("settings-\(tab).png"))
                }
                w.close()
            }
            NSApp.terminate(nil)
        }
    }

    private func updateIcon() {
        let symbol: String
        switch model.status {
        case .ready: symbol = "face.smiling"
        case .paused, .incomplete: symbol = "face.dashed"
        default: symbol = "exclamationmark.triangle"
        }
        item?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: model.status.text)
        item?.button?.toolTip = "FakeID for Mac: \(model.status.text)"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.refresh()
        menu.removeAllItems()
        menu.addItem(withTitle: model.status.text, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let toggle = add(menu, L("menu.enabled"), #selector(toggleEnabled))
        toggle.state = model.enabled ? .on : .off
        add(menu, L("menu.settings"), #selector(showSettings), ",")
        if case .available(let v) = updater.state {
            add(menu, L("menu.install", v), #selector(installUpdate))
        } else {
            add(menu, L("menu.check"), #selector(checkUpdate))
        }
        menu.addItem(.separator())
        add(menu, L("menu.quit"), #selector(quit), "q")
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let i = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func toggleEnabled() { model.enabled.toggle() }
    @objc private func installUpdate() { showSettings(); Task { await updater.install() } }
    @objc private func checkUpdate() { showSettings(); Task { await updater.check() } }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc func showSettings() {
        model.refresh()
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(
                rootView: SettingsView(model: model, updater: updater)))
            w.title = "FakeID for Mac"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

extension AppModel.Status {
    var text: String {
        switch self {
        case .incomplete: L("status.incomplete")
        case .ready: L("status.ready")
        case .paused: L("status.paused")
        case .passwordSuspended: L("status.passwordSuspended")
        case .faceSuspended: L("status.faceSuspended")
        case .keychainDenied: L("status.keychainDenied")
        }
    }
}
