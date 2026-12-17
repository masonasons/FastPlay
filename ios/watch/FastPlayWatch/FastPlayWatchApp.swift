import SwiftUI

/// FastPlay on the Apple Watch: radio and podcasts, on the same engine as the
/// iPhone app.
@main
struct FastPlayWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(delegate.player)
        }
    }
}

final class AppDelegate: NSObject, WKApplicationDelegate {
    /// Made once the engine has started (in applicationDidFinishLaunching)
    @MainActor lazy var player = PlayerModel()

    func applicationDidFinishLaunching() {
        guard FPEngine.shared.start() else {
            NSLog("FastPlay: the engine did not start")
            return
        }
        // Files from the phone
        WatchFiles.shared.start()
        // An end-of-track sleep timer the app was closed during: auto advance set back
        _ = SleepTimer.shared
        // Episode downloads under way, from before
        PodcastDownloads.shared.start()
        // What FastPlay says (track changes, effect values), given to VoiceOver.
        // The engine posts it; watchOS announces only from here.
        NotificationCenter.default.addObserver(forName: Notification.Name("FPSpeak"), object: nil,
                                               queue: .main) { note in
            guard let text = note.userInfo?["text"] as? String else { return }
            AccessibilityNotification.Announcement(text).post()
        }
        #if DEBUG
        // What the engine is doing, every 2 seconds while something is loaded, for the log
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            let engine = FPEngine.shared
            guard engine.loaded else { return }
            NSLog("FPState: playing=%d position=%.1f status=%@ title=%@", engine.playing, engine.position,
                  engine.statusText, engine.title)
        }
        #endif
        #if DEBUG
        if CommandLine.arguments.contains("-FPNetTest") { NetTest.run() }
        // "-FPDownloadFirst <feed>": downloads a feed's newest episode, logging when it is kept
        if let index = CommandLine.arguments.firstIndex(of: "-FPDownloadFirst"), index + 1 < CommandLine.arguments.count {
            let feed = CommandLine.arguments[index + 1]
            FPEngine.shared.loadEpisodes(ofFeed: feed) { title, episodes, _ in
                guard let first = episodes.first else { return NSLog("FPDownload: no episodes") }
                MainActor.assumeIsolated { PodcastDownloads.shared.download(first, podcast: title) }
                Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        let downloads = PodcastDownloads.shared
                        NSLog("FPDownload: %@ progress %@ kept at %@", first.title,
                              downloads.progress[first.audioURL].map { String(format: "%.2f", $0) } ?? "none",
                              downloads.localPath(for: first) ?? "nowhere")
                    }
                }
            }
        }
        #endif
        // For trying things from a script: "-FPPlayURL <url>" plays a stream
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "-FPPlayURL"), index + 1 < arguments.count {
            let url = arguments[index + 1]
            WatchAudio.play { FPEngine.shared.playURL(url, name: nil) }
            // What the engine is doing, once a second, for the script to read
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                let engine = FPEngine.shared
                NSLog("FPState: loaded=%d playing=%d position=%.1f status=%@ title=%@", engine.loaded,
                      engine.playing, engine.position, engine.statusText, engine.title)
            }
        }
        // "-FPRadioSearch <name>": the first stations Radio Browser finds, and the
        // address of the first
        if let index = arguments.firstIndex(of: "-FPRadioSearch"), index + 1 < arguments.count {
            FPEngine.shared.searchRadio(arguments[index + 1], directory: .radioBrowser) { results in
                NSLog("FPTest: radio: %d stations: %@", results.count,
                      results.prefix(3).map(\.name).joined(separator: " | "))
                guard let first = results.first else { return }
                FPEngine.shared.resolveRadioResult(first) { url in
                    NSLog("FPTest: radio: %@ plays from %@", first.name, url ?? "nowhere")
                }
            }
        }
        // "-FPPodcastSearch <name>": the podcasts found, and the first one's episodes
        if let index = arguments.firstIndex(of: "-FPPodcastSearch"), index + 1 < arguments.count {
            FPEngine.shared.searchPodcasts(arguments[index + 1]) { results in
                NSLog("FPTest: podcasts: %d found: %@", results.count,
                      results.prefix(3).map(\.name).joined(separator: " | "))
                guard let first = results.first else { return }
                FPEngine.shared.loadEpisodes(ofFeed: first.feedURL) { title, episodes, error in
                    NSLog("FPTest: podcasts: %@ has %d episodes, the newest %@ (%@)", title, episodes.count,
                          episodes.first?.title ?? "none", error ?? "no error")
                }
            }
        }
    }

    /// Woken for a download that finished with the app closed
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let session = task as? WKURLSessionRefreshBackgroundTask,
               session.sessionIdentifier == PodcastDownloads.sessionIdentifier {
                MainActor.assumeIsolated { PodcastDownloads.shared.handle(session) }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }

    func applicationWillResignActive() {
        FPEngine.shared.saveState()
    }
}
