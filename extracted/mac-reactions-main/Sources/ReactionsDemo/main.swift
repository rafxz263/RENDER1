import AppKit

// Parse CLI args before starting any UI: `--effect <id>` routes into the headless QA harness
// instead of the full interactive demo window.
let arguments = Array(CommandLine.arguments.dropFirst())

if let harnessOptions = QAHarnessOptions(arguments: arguments) {
    QAHarness.run(with: harnessOptions)
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = DemoAppDelegate()
    if let probeIndex = arguments.firstIndex(of: "--probe"), arguments.indices.contains(probeIndex + 1) {
        delegate.probeEffectID = arguments[probeIndex + 1]
        delegate.probeUsesScreen = arguments.contains("--probe-screen")
    }
    app.delegate = delegate
    app.activate(ignoringOtherApps: true)
    app.run()
}
