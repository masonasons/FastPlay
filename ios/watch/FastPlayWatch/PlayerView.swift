import SwiftUI

/// What is playing, kept up to date from the engine: at once on every change, and
/// twice a second for the position.
@MainActor
final class PlayerModel: ObservableObject {
    @Published var loaded = false
    @Published var playing = false
    @Published var live = false
    @Published var title = ""
    @Published var artist = ""
    @Published var status = ""
    @Published var position: Double = 0
    @Published var length: Double = 0
    @Published var seekUnit = ""
    @Published var trackCount = 0
    @Published var effect = ""  // the effect the Crown adjusts, with its value: "Tempo 5%"
    /// Now Playing is showing (it opens when something is chosen to play)
    @Published var showingNowPlaying = CommandLine.arguments.contains("-FPShowNowPlaying")
    private var observer: NSObjectProtocol?
    private var showObserver: NSObjectProtocol?
    private var timer: Timer?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .FPEngineStateDidChange, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        showObserver = NotificationCenter.default.addObserver(forName: .showNowPlaying, object: nil,
                                                              queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
                self?.showingNowPlaying = true
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.loaded else { return }
                self.position = FPEngine.shared.position
            }
        }
        refresh()
    }

    func refresh() {
        let engine = FPEngine.shared
        loaded = engine.loaded
        playing = engine.playing
        live = engine.live
        title = engine.title
        artist = engine.artist
        status = engine.statusText
        position = engine.position
        length = engine.length
        seekUnit = engine.seekUnitText
        trackCount = engine.trackCount
        effect = engine.paramText
    }

    /// "1:23 of 45:00", or the time alone for a live stream
    var timeText: String {
        let at = FPEngine.formatTime(position)
        return length > 0 && !live ? "\(at) of \(FPEngine.formatTime(length))" : at
    }

    /// Play or pause; playing (re)activates the watch's audio session first
    func playPause() {
        if playing {
            FPEngine.shared.playPause()
        } else {
            WatchAudio.play { FPEngine.shared.playPause() }
        }
    }

    /// A change VoiceOver reads by itself (an adjustable's new value): FastPlay's
    /// own speech of it is held back, so it is not said twice
    func quietly(_ change: () -> Void) {
        let engine = FPEngine.shared
        engine.speechMuted = true
        change()
        engine.speechMuted = false
        refresh()
    }
}

/// The app's first screen: what is playing, and where to find something to play.
struct RootView: View {
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        NavigationStack {
            List {
                if player.loaded {
                    Button {
                        player.showingNowPlaying = true
                    } label: {
                        VStack(alignment: .leading) {
                            Text(player.title).font(.headline).lineLimit(2)
                            Text(player.playing ? "Playing" : "Paused")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel("Now Playing: \(player.title), \(player.playing ? "playing" : "paused")")
                }
                NavigationLink("Files") { FilesView() }
                NavigationLink("Radio") { RadioView() }
                NavigationLink("Podcasts") { PodcastsView() }
                NavigationLink("Play an Address") { AddressView() }
                NavigationLink("Settings") { SettingsView() }
            }
            .navigationTitle("FastPlay")
        }
        // Over whatever screen it was chosen from
        .sheet(isPresented: $player.showingNowPlaying) {
            NavigationStack { NowPlayingView() }
        }
        // Two-finger double tap, anywhere: play or pause
        .accessibilityAction(.magicTap) { player.playPause() }
    }
}

/// The player. Four things: what is playing; Back, Play or Pause, Forward; the
/// seek amount; the effect the Digital Crown adjusts (as the desktop's Up and Down).
/// The rest is in More (PlayerMenuView); Stop and the track controls are VoiceOver
/// actions of what is playing too.
struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerModel
    @State private var crown = 0.0
    @State private var crownApplied = 0.0

    var body: some View {
        VStack(spacing: 6) {
            info
            transport
            seekAmount
            effect
        }
        .padding(.horizontal, 4)
        .focusable()
        .digitalCrownRotation($crown, from: -100_000, through: 100_000, by: 1, sensitivity: .low,
                              isContinuous: true, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, value in
            // A step of the Crown, a step of the effect
            let steps = Int(value - crownApplied)
            guard steps != 0 else { return }
            crownApplied += Double(steps)
            for _ in 0..<abs(steps) { FPEngine.shared.adjustParam(steps > 0 ? 1 : -1) }
            player.refresh()
        }
        .accessibilityAction(.magicTap) { player.playPause() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    PlayerMenuView()
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More")
            }
        }
    }

    /// Title, then the artist (or the station's own title for the song), then where
    /// it is: one thing for VoiceOver
    private var info: some View {
        VStack(spacing: 1) {
            Text(player.loaded ? player.title : "Nothing playing")
                .font(.headline).lineLimit(2).multilineTextAlignment(.center)
            if !player.artist.isEmpty {
                Text(player.artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            if player.loaded {
                Text(player.timeText).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(infoLabel)
        .accessibilityActions {
            if player.trackCount > 1 {
                Button("Previous track") { FPEngine.shared.previousTrack() }
                Button("Next track") { FPEngine.shared.nextTrack() }
            }
            if player.loaded { Button("Stop") { FPEngine.shared.stop() } }
        }
    }

    private var infoLabel: String {
        guard player.loaded else { return "Nothing playing" }
        var parts = [player.title]
        if !player.artist.isEmpty { parts.append(player.artist) }
        parts.append(player.playing ? "Playing" : "Paused")
        parts.append(player.timeText)
        return parts.joined(separator: ", ")
    }

    private var transport: some View {
        HStack(spacing: 4) {
            Button { FPEngine.shared.seekStep(-1) } label: {
                Image(systemName: "gobackward").font(.title3).frame(maxWidth: .infinity)
            }
            .accessibilityLabel("Back \(player.seekUnit)")
            Button { player.playPause() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.title2).frame(maxWidth: .infinity)
            }
            .accessibilityLabel(player.playing ? "Pause" : "Play")
            Button { FPEngine.shared.seekStep(1) } label: {
                Image(systemName: "goforward").font(.title3).frame(maxWidth: .infinity)
            }
            .accessibilityLabel("Forward \(player.seekUnit)")
        }
        .buttonStyle(.bordered)
        .disabled(!player.loaded)
    }

    /// What Back and Forward move by: tap for the next larger, or adjust it
    private var seekAmount: some View {
        Button {
            FPEngine.shared.changeSeekUnit(1)  // FastPlay says the new amount
            player.refresh()
        } label: {
            Text("Seek \(player.seekUnit)").font(.footnote).frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Seek amount")
        .accessibilityValue(player.seekUnit)
        .accessibilityAdjustableAction { direction in
            player.quietly { FPEngine.shared.changeSeekUnit(direction == .increment ? 1 : -1) }
        }
    }

    /// The effect the Crown adjusts: tap for the next one, or adjust it
    private var effect: some View {
        Button {
            FPEngine.shared.cycleParam(1)  // FastPlay says which, and its value
            player.refresh()
        } label: {
            Text(player.effect).font(.footnote).frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(FPEngine.shared.paramName)
        .accessibilityValue(player.effect.replacingOccurrences(of: FPEngine.shared.paramName, with: "")
            .trimmingCharacters(in: .whitespaces))
        .accessibilityHint("Turn the Digital Crown to adjust")
        .accessibilityAdjustableAction { direction in
            player.quietly { FPEngine.shared.adjustParam(direction == .increment ? 1 : -1) }
        }
        .accessibilityActions {
            // FastPlay says which, and its value
            Button("Next effect") { FPEngine.shared.cycleParam(1); player.refresh() }
            Button("Previous effect") { FPEngine.shared.cycleParam(-1); player.refresh() }
            Button("Reset") { FPEngine.shared.resetParam(); player.refresh() }
        }
    }
}
