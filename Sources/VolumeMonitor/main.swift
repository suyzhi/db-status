import AppKit

if let exitCode = SelfTestRunner.runIfRequested(arguments: CommandLine.arguments) {
    exit(exitCode)
}

// MARK: - App Entry Point
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
