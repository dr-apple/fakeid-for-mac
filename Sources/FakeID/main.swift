import AppKit

if CommandLine.arguments.dropFirst().first == "--adopt" { exit(Handover.adopt() ? 0 : 1) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
