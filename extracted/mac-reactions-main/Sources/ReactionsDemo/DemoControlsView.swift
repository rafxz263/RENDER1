import SwiftUI
import MacReactions

enum DemoBackground: String, CaseIterable, Identifiable {
    case dark, light, gradient
    var id: String { rawValue }
}

enum DemoPlaybackSpeed: Double, CaseIterable, Identifiable {
    case full = 1.0
    case half = 0.5
    case quarter = 0.25

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .full: "1×"
        case .half: "0.5×"
        case .quarter: "0.25×"
        }
    }
}

/// The interactive QA instrument: one button per registered reaction, plus controls for every
/// dimension `ReactionConfiguration` and `ReactionCenter` expose.
struct DemoControlsView: View {
    private let center = ReactionCenter.shared

    @State private var intensity: Double = 1.0
    @State private var speed: DemoPlaybackSpeed = .full
    @State private var loopEnabled = false
    @State private var seedText = ""
    @State private var background: DemoBackground = .dark
    @State private var forceReduceMotion = false
    @State private var playFullScreen = false
    @State private var lastPlayStarted: Date?

    var body: some View {
        HStack(spacing: 0) {
            backgroundStage
            controlPanel
                .frame(width: 320)
        }
        .frame(minWidth: 1280, minHeight: 720)
        .onChange(of: speed) { _, newValue in
            center.playbackSpeed = newValue.rawValue
        }
    }

    private var backgroundStage: some View {
        ZStack(alignment: .topLeading) {
            backgroundFill
            if let lastPlayStarted {
                TimelineView(.periodic(from: lastPlayStarted, by: 0.1)) { context in
                    Text(String(format: "elapsed: %.1fs", context.date.timeIntervalSince(lastPlayStarted)))
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                        .padding()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    @ViewBuilder
    private var backgroundFill: some View {
        switch background {
        case .dark:
            Color(nsColor: .windowBackgroundColor)
        case .light:
            Color.white
        case .gradient:
            LinearGradient(colors: [.indigo, .purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var controlPanel: some View {
        Form {
            Section("Reactions") {
                // Plain bordered buttons in a grid, not Form rows — Form row buttons on macOS
                // have unreliable click targets (only the label text is hittable in some styles).
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    ForEach(ReactionRegistry.shared.allRegistered, id: \.self) { reaction in
                        Button(reaction.id) { play(reaction) }
                            .buttonStyle(.borderedProminent)
                            .frame(maxWidth: .infinity)
                    }
                }
                Toggle("Play over the whole screen", isOn: $playFullScreen)
            }

            Section("Playback") {
                VStack(alignment: .leading) {
                    Text("Intensity: \(intensity, specifier: "%.2f")")
                    Slider(value: $intensity, in: 0.25...2.0)
                }
                Picker("Speed", selection: $speed) {
                    ForEach(DemoPlaybackSpeed.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                Toggle("Loop", isOn: $loopEnabled)
                Toggle("Force Reduce Motion", isOn: $forceReduceMotion)
                TextField("Seed (optional)", text: $seedText)
            }

            Section("Background") {
                Picker("Background", selection: $background) {
                    ForEach(DemoBackground.allCases) { option in
                        Text(option.rawValue.capitalized).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Button("Stop All") { center.stopAll() }
            }
        }
        .formStyle(.grouped)
    }

    private func play(_ reaction: Reaction) {
        let seed = UInt64(seedText)
        let configuration = ReactionConfiguration(
            intensity: intensity,
            reduceMotion: forceReduceMotion ? .alwaysReduce : .system,
            seed: seed
        )
        lastPlayStarted = Date()
        center.play(reaction, configuration: configuration, on: playFullScreen ? .screen : .attachedOverlay) {
            if loopEnabled {
                play(reaction)
            }
        }
    }
}
