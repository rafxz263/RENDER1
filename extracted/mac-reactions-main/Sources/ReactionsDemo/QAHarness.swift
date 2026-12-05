import AppKit
import SpriteKit
import MacReactions

/// `swift run ReactionsDemo --effect confetti --seed 42 --speed 0.25 --pause-at 1.5,3.0,4.5 [--auto-advance 2]`
///
/// Plays a single effect, pausing the scene at each `--pause-at` timestamp until either a
/// keypress or `--auto-advance` seconds elapse, so a screenshot tool can grab a frame at a known
/// point in the animation.
struct QAHarnessOptions {
    /// One or more effects, all begun simultaneously — `--effect confetti,fireworks,rain` is the
    /// cross-effect stress test. Capture filenames and the finish gate use all of them.
    let effects: [Reaction]
    let seed: UInt64?
    let speed: Double
    let pauseAt: [TimeInterval]
    let autoAdvance: TimeInterval?
    /// Directory to write an in-app scene snapshot into at each pause point. Rendering happens
    /// via `SKView.texture(from:)` inside the process, so it works without the Screen Recording
    /// permission that `screencapture` needs (sandboxed shells don't have it).
    let captureDirectory: String?
    let exitOnFinish: Bool
    let forceReduceMotion: Bool
    /// Scene backdrop for captures: "dark", "light", or "clear" (default). White-on-transparent
    /// effects are invisible in most PNG viewers, so light effects need --background dark.
    let background: String

    /// `nil` when `arguments` doesn't request harness mode (no `--effect` flag) — the caller
    /// falls back to the normal interactive demo.
    init?(arguments: [String]) {
        guard arguments.contains("--effect") else { return nil }

        var effectIDs: [String] = []
        var parsedSeed: UInt64?
        var parsedSpeed: Double = 1.0
        var parsedPauseAt: [TimeInterval] = []
        var parsedAutoAdvance: TimeInterval?
        var parsedCaptureDirectory: String?
        var parsedExitOnFinish = false
        var parsedForceReduceMotion = false
        var parsedBackground = "clear"

        var iterator = arguments.makeIterator()
        while let arg = iterator.next() {
            switch arg {
            case "--effect":
                effectIDs = (iterator.next() ?? "")
                    .split(separator: ",")
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            case "--seed":
                parsedSeed = iterator.next().flatMap { UInt64($0) }
            case "--speed":
                parsedSpeed = iterator.next().flatMap { Double($0) } ?? 1.0
            case "--pause-at":
                parsedPauseAt = (iterator.next() ?? "")
                    .split(separator: ",")
                    .compactMap { Double($0) }
                    .sorted()
            case "--auto-advance":
                parsedAutoAdvance = iterator.next().flatMap { Double($0) }
            case "--capture":
                parsedCaptureDirectory = iterator.next()
            case "--exit-on-finish":
                parsedExitOnFinish = true
            case "--reduce-motion":
                parsedForceReduceMotion = true
            case "--background":
                parsedBackground = iterator.next() ?? "clear"
            default:
                break
            }
        }

        guard !effectIDs.isEmpty else { return nil }
        effects = effectIDs.map { Reaction(id: $0) }
        seed = parsedSeed
        speed = parsedSpeed
        pauseAt = parsedPauseAt
        // Captures are only taken at pause points, so a capture run that forgot --auto-advance
        // would hang at the first pause waiting for a keypress nobody will send.
        autoAdvance = parsedAutoAdvance ?? (parsedCaptureDirectory != nil ? 0.5 : nil)
        captureDirectory = parsedCaptureDirectory
        exitOnFinish = parsedExitOnFinish || parsedCaptureDirectory != nil
        forceReduceMotion = parsedForceReduceMotion
        background = parsedBackground
    }
}

@MainActor
final class QAHarness: NSObject, NSApplicationDelegate {
    private static let tickInterval: TimeInterval = 1.0 / 60.0

    private let options: QAHarnessOptions
    private var window: NSWindow?
    private var scene: ReactionScene?
    private var displayTimer: Timer?
    private var keyMonitor: Any?

    private var runToken: ReactionToken?
    private var effectElapsed: TimeInterval = 0
    private var pauseTargets: [TimeInterval]

    /// Capture runs step the scene clock manually instead of letting SpriteKit's real-time loop
    /// drive it. Real-time drive can never guarantee a pause target lands: the NSTimer that
    /// checks targets gets delayed by its own closure work (PNG encode/write) and by CPU
    /// contention, while the scene advances on SpriteKit's schedule regardless — so targets near
    /// the end of an effect get walked past. Manual stepping makes the timer's tick the ONLY
    /// clock, so a delayed tick delays the whole world uniformly and every target is hit exactly.
    private var manualDrive: Bool { options.captureDirectory != nil }
    private var isWaitingAtPause = false
    private var autoAdvanceDeadline: Date?

    private init(options: QAHarnessOptions) {
        self.options = options
        self.pauseTargets = options.pauseAt
    }

    static func run(with options: QAHarnessOptions) {
        // Markers like WINDOW_ID=/PAUSED_AT= are consumed by scripts reading a pipe; without
        // line buffering they'd sit in stdio's block buffer until exit.
        setlinebuf(stdout)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let harness = QAHarness(options: options)
        app.delegate = harness
        app.activate(ignoringOtherApps: true)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The harness drives a ReactionScene directly (bypassing ReactionCenter/.reactionOverlay)
        // because it needs frame-accurate pause/step control that the high-level API doesn't
        // expose — appropriate for a low-level diagnostic tool, not for a typical app integration.
        let scene = ReactionScene(size: CGSize(width: 1280, height: 720))
        scene.playbackSpeed = options.speed
        switch options.background {
        case "dark":
            scene.backgroundColor = NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1)
        case "light":
            scene.backgroundColor = NSColor(srgbRed: 0.93, green: 0.93, blue: 0.92, alpha: 1)
        default:
            break
        }
        self.scene = scene

        let skView = SKView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        skView.allowsTransparency = true
        skView.presentScene(scene)
        if manualDrive {
            // Freezes the render loop's own clock (ReactionScene.update guards on isPaused) so
            // tick()'s advance(by:) is the only thing moving time; rendering itself continues,
            // which is all texture(from:) needs. Must happen AFTER presentScene — presenting
            // resets the scene's paused state, which silently re-enabled real-time drive when
            // this ran earlier in setup.
            scene.isPaused = true
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "MacReactions QA Harness — \(options.effects.map(\.id).joined(separator: "+"))"
        window.contentView = skView
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        print("WINDOW_ID=\(window.windowNumber)")

        var configuration = ReactionConfiguration(seed: options.seed)
        if options.forceReduceMotion {
            configuration.reduceMotion = .alwaysReduce
        }
        var remaining = options.effects.count
        for reaction in options.effects {
            let token = ReactionToken()
            // The pause-target clock follows the first effect's run; simultaneous runs share the
            // same scene clock, so any of them would do.
            if runToken == nil { runToken = token }
            scene.begin(token: token, reaction: reaction, configuration: configuration) { [weak self] in
                remaining -= 1
                print("REACTION_FINISHED id=\(reaction.id) remaining=\(remaining)")
                guard remaining == 0 else { return }
                self?.stopTicking()
                if self?.options.exitOnFinish == true {
                    // Give the final RunLoop turn a beat to flush stdout before tearing down.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exit(0) }
                }
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.resumeIfWaiting()
            return event
        }

        displayTimer = Timer.scheduledTimer(withTimeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard let scene else { return }

        if isWaitingAtPause {
            checkAutoAdvance()
            return
        }
        if !manualDrive, scene.isPaused {
            return
        }

        if manualDrive {
            scene.advance(by: Self.tickInterval * options.speed)
        }

        // Read the run's authoritative clock — a locally-accumulated Timer clock lags SpriteKit's
        // frame timestamps under load, which made late pause targets on short effects get skipped
        // (the run finished before this timer thought the target had arrived).
        if let token = runToken, let sceneElapsed = scene.elapsed(forToken: token) {
            effectElapsed = sceneElapsed
        } else if !manualDrive {
            effectElapsed += Self.tickInterval * options.speed
        }

        if let next = pauseTargets.first, effectElapsed >= next {
            pauseTargets.removeFirst()
            if !manualDrive {
                scene.isPaused = true
            }
            isWaitingAtPause = true
            print("PAUSED_AT=\(next)")
            if let directory = options.captureDirectory {
                capture(at: next, into: directory)
            }
            autoAdvanceDeadline = options.autoAdvance.map { Date().addingTimeInterval($0) }
        }
    }

    /// Renders the paused scene in-process and writes it as a PNG — no Screen Recording
    /// permission required, unlike `screencapture`.
    private func capture(at time: TimeInterval, into directory: String) {
        guard let scene, let view = scene.view, let texture = view.texture(from: scene) else {
            print("CAPTURE_FAILED=\(time) reason=no-renderable-scene")
            return
        }
        let rep = NSBitmapImageRep(cgImage: texture.cgImage())
        guard let data = rep.representation(using: .png, properties: [:]) else {
            print("CAPTURE_FAILED=\(time) reason=png-encode")
            return
        }
        // Reduced-variant captures get their own name so a reduce-motion run can't silently
        // overwrite the standard run's frames at the same timestamps.
        let variant = options.forceReduceMotion ? "-reduced" : ""
        let name = options.effects.map(\.id).joined(separator: "+")
        let url = URL(fileURLWithPath: directory, isDirectory: true)
            .appendingPathComponent("\(name)\(variant)-\(time)s.png")
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try data.write(to: url)
            print("CAPTURED=\(url.path)")
        } catch {
            print("CAPTURE_FAILED=\(time) reason=\(error.localizedDescription)")
        }
    }

    private func checkAutoAdvance() {
        guard isWaitingAtPause, let deadline = autoAdvanceDeadline, Date() >= deadline else { return }
        resumeIfWaiting()
    }

    private func resumeIfWaiting() {
        guard isWaitingAtPause else { return }
        isWaitingAtPause = false
        autoAdvanceDeadline = nil
        if !manualDrive {
            // Manual drive leaves the scene paused for its whole life — stepping resumes via
            // tick() calling advance(by:) again, not via SpriteKit's clock.
            scene?.isPaused = false
        }
        print("RESUMED")
    }

    private func stopTicking() {
        displayTimer?.invalidate()
        displayTimer = nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }
}
