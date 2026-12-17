import SwiftUI

/// Now Playing's More: the playlist and how it plays, the effects, the sleep timer.
struct PlayerMenuView: View {
    @EnvironmentObject private var player: PlayerModel
    @ObservedObject private var sleep = SleepTimer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var shuffle = FPEngine.shared.shuffle
    @State private var repeatMode = FPEngine.shared.repeatMode

    var body: some View {
        List {
            if player.trackCount > 0 {
                NavigationLink {
                    TracksView()
                } label: {
                    LabeledContent("Tracks", value: "\(FPEngine.shared.currentTrack + 1) of \(player.trackCount)")
                }
            }
            Toggle("Shuffle", isOn: Binding(get: { shuffle }, set: {
                shuffle = $0
                FPEngine.shared.shuffle = $0
            }))
            Picker("Repeat", selection: Binding(get: { repeatMode }, set: {
                repeatMode = $0
                FPEngine.shared.repeatMode = $0
            })) {
                Text("Off").tag(0)
                Text("One").tag(1)
                Text("All").tag(2)
            }
            .pickerStyle(.navigationLink)
            NavigationLink("Effects") { EffectsView() }
            NavigationLink {
                SleepTimerView()
            } label: {
                LabeledContent("Sleep Timer", value: sleep.summary)
            }
            Button("Reset \(FPEngine.shared.paramName)") {
                FPEngine.shared.resetParam()
                player.refresh()
            }
            Button("Stop", role: .destructive) {
                FPEngine.shared.stop()
                dismiss()
            }
        }
        .navigationTitle("More")
    }
}

/// The playlist: the track playing marked, any track played by choosing it.
struct TracksView: View {
    @EnvironmentObject private var player: PlayerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollViewReader { scroller in
            List(0..<player.trackCount, id: \.self) { index in
                let current = index == FPEngine.shared.currentTrack
                Button {
                    WatchAudio.play { FPEngine.shared.playTrack(at: index) }
                    dismiss()
                } label: {
                    HStack {
                        Text(FPEngine.shared.trackName(at: index)).lineLimit(2)
                        if current {
                            Spacer()
                            Image(systemName: "speaker.wave.2.fill").accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityLabel(FPEngine.shared.trackName(at: index))
                .accessibilityValue(current ? "Playing" : "")
                .id(index)
            }
            .onAppear { scroller.scrollTo(max(FPEngine.shared.currentTrack, 0), anchor: .center) }
        }
        .navigationTitle("Tracks")
    }
}

/// The effects: which are on, and each setting of those that are. Choosing a
/// setting makes it the one the Digital Crown adjusts in Now Playing; VoiceOver can
/// adjust it here too.
struct EffectsView: View {
    @EnvironmentObject private var player: PlayerModel
    @State private var effects: [FPEffect] = []
    @State private var params: [FPParam] = []
    @State private var current = 0

    var body: some View {
        List {
            Section("On or off") {
                ForEach(effects, id: \.identifier) { effect in
                    Toggle(effect.name, isOn: Binding(get: { effect.enabled }, set: {
                        FPEngine.shared.setEffect(effect.identifier, enabled: $0)
                        reload()
                    }))
                }
            }
            Section {
                ForEach(params, id: \.identifier) { param in
                    Button {
                        FPEngine.shared.selectParam(param.identifier)
                        reload()
                    } label: {
                        HStack {
                            Text(param.text)
                            if param.identifier == current {
                                Spacer()
                                Image(systemName: "digitalcrown.horizontal.arrow.clockwise").accessibilityHidden(true)
                            }
                        }
                    }
                    .accessibilityLabel(param.name)
                    .accessibilityValue(value(of: param))
                    .accessibilityHint(param.identifier == current ? "The Digital Crown adjusts this"
                                                                   : "Choose to adjust it with the Digital Crown")
                    .accessibilityAdjustableAction { direction in
                        FPEngine.shared.selectParam(param.identifier)
                        player.quietly { FPEngine.shared.adjustParam(direction == .increment ? 1 : -1) }
                        reload()
                    }
                }
            } header: {
                Text("Settings")
            } footer: {
                Text("Choose one for the Digital Crown to adjust in Now Playing.")
            }
        }
        .navigationTitle("Effects")
        .onAppear(perform: reload)
    }

    private func value(of param: FPParam) -> String {
        param.text.replacingOccurrences(of: param.name, with: "").trimmingCharacters(in: .whitespaces)
    }

    private func reload() {
        effects = FPEngine.shared.effects
        params = FPEngine.shared.params
        current = FPEngine.shared.currentParam
        player.refresh()
    }
}

/// Pausing after a while, or at the end of the track playing.
@MainActor
final class SleepTimer: ObservableObject {
    static let shared = SleepTimer()

    @Published private(set) var endsAt: Date?
    @Published private(set) var atTrackEnd = false
    @Published private(set) var now = Date()
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private var track = -1
    // Auto advance as it was, while it is held off for the end of a track
    private static let restoreKey = "SleepTimerRestoreAutoAdvance"

    private init() {
        // Set back after an end-of-track timer the app was closed during
        if let was = UserDefaults.standard.object(forKey: Self.restoreKey) as? Bool {
            FPEngine.shared.autoAdvance = was
            UserDefaults.standard.removeObject(forKey: Self.restoreKey)
        }
    }

    var summary: String {
        if atTrackEnd { return "End of track" }
        guard let endsAt else { return "Off" }
        return Self.remaining(endsAt.timeIntervalSince(now))
    }

    static func remaining(_ seconds: TimeInterval) -> String {
        let minutes = Int((max(seconds, 0) / 60).rounded(.up))
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    func start(minutes: Int) {
        cancel()
        endsAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// At the end of the track playing: it plays to its end and the next does not
    /// start (auto advance held off until then)
    func startAtTrackEnd() {
        cancel()
        atTrackEnd = true
        track = FPEngine.shared.currentTrack
        UserDefaults.standard.set(FPEngine.shared.autoAdvance, forKey: Self.restoreKey)
        FPEngine.shared.autoAdvance = false
        observer = NotificationCenter.default.addObserver(forName: .FPEngineStateDidChange, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Ended, or another track chosen: done
                if !FPEngine.shared.playing || FPEngine.shared.currentTrack != self.track { self.cancel() }
            }
        }
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        endsAt = nil
        if atTrackEnd, let was = UserDefaults.standard.object(forKey: Self.restoreKey) as? Bool {
            FPEngine.shared.autoAdvance = was
            UserDefaults.standard.removeObject(forKey: Self.restoreKey)
        }
        atTrackEnd = false
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    private func tick() {
        now = Date()
        guard let endsAt, now >= endsAt else { return }
        cancel()
        if FPEngine.shared.playing { FPEngine.shared.pause() }
    }
}

struct SleepTimerView: View {
    @ObservedObject private var sleep = SleepTimer.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if sleep.endsAt != nil || sleep.atTrackEnd {
                Text(sleep.atTrackEnd ? "Pauses at the end of the track"
                                      : "Pauses in \(sleep.summary)")
                Button("Turn Off") { sleep.cancel() }
            }
            Section("Pause after") {
                ForEach([5, 10, 15, 20, 30, 45, 60, 90, 120], id: \.self) { minutes in
                    Button(minutes < 60 ? "\(minutes) minutes" : minutes == 60 ? "1 hour"
                           : minutes % 60 == 0 ? "\(minutes / 60) hours" : "1 hour 30 minutes") {
                        sleep.start(minutes: minutes)
                        dismiss()
                    }
                }
                Button("End of Track") {
                    sleep.startAtTrackEnd()
                    dismiss()
                }
            }
        }
        .navigationTitle("Sleep Timer")
    }
}
