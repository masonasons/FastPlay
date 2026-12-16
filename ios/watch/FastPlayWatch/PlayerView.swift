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
    private var observer: NSObjectProtocol?
    private var timer: Timer?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .FPEngineStateDidChange, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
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
    }

    /// "1:23 of 45:00", or the time alone for a live stream
    var timeText: String {
        let at = FPEngine.formatTime(position)
        return length > 0 && !live ? "\(at) of \(FPEngine.formatTime(length))" : at
    }
}

/// The app's first screen: what is playing, and where to find something to play.
struct RootView: View {
    @EnvironmentObject private var player: PlayerModel
    // For a script's screenshots: "-FPShowNowPlaying" opens the player
    @State private var showNowPlaying = CommandLine.arguments.contains("-FPShowNowPlaying")

    var body: some View {
        NavigationStack {
            List {
                if player.loaded {
                    NavigationLink {
                        NowPlayingView()
                    } label: {
                        VStack(alignment: .leading) {
                            Text(player.title).font(.headline).lineLimit(2)
                            Text(player.playing ? "Playing" : "Paused")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel("Now playing: \(player.title), \(player.playing ? "playing" : "paused")")
                }
                NavigationLink("Files") { FilesView() }
                NavigationLink("Radio") { RadioView() }
                NavigationLink("Podcasts") { PodcastsView() }
            }
            .navigationTitle("FastPlay")
            .navigationDestination(isPresented: $showNowPlaying) { NowPlayingView() }
        }
    }
}

/// The player: what is playing, and its controls.
struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                VStack(spacing: 2) {
                    Text(player.loaded ? player.title : "Nothing playing")
                        .font(.headline).multilineTextAlignment(.center)
                    if !player.artist.isEmpty {
                        Text(player.artist).font(.footnote).foregroundStyle(.secondary)
                    }
                    if player.loaded {
                        Text(player.timeText).font(.footnote).monospacedDigit()
                        if !player.status.isEmpty {
                            Text(player.status).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Button {
                        FPEngine.shared.seekStep(-1)
                    } label: {
                        Image(systemName: "gobackward")
                    }
                    .accessibilityLabel("Back \(player.seekUnit)")
                    Button {
                        FPEngine.shared.playPause()
                    } label: {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                    }
                    .accessibilityLabel(player.playing ? "Pause" : "Play")
                    Button {
                        FPEngine.shared.seekStep(1)
                    } label: {
                        Image(systemName: "goforward")
                    }
                    .accessibilityLabel("Forward \(player.seekUnit)")
                }
                .disabled(!player.loaded)

                // The seek unit: what Back and Forward move by
                HStack {
                    Button {
                        FPEngine.shared.changeSeekUnit(-1)
                    } label: {
                        Image(systemName: "minus")
                    }
                    .accessibilityLabel("Smaller seek")
                    Text(player.seekUnit).font(.footnote).frame(maxWidth: .infinity)
                        .accessibilityLabel("Seek by \(player.seekUnit)")
                    Button {
                        FPEngine.shared.changeSeekUnit(1)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Larger seek")
                }

                if player.trackCount > 1 {
                    HStack {
                        Button {
                            FPEngine.shared.previousTrack()
                        } label: {
                            Image(systemName: "backward.end.fill")
                        }
                        .accessibilityLabel("Previous track")
                        Button {
                            FPEngine.shared.nextTrack()
                        } label: {
                            Image(systemName: "forward.end.fill")
                        }
                        .accessibilityLabel("Next track")
                    }
                }

                Button("Stop", role: .destructive) { FPEngine.shared.stop() }
                    .disabled(!player.loaded)
            }
        }
        .navigationTitle("Now Playing")
    }
}
