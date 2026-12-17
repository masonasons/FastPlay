import AVFoundation
import SwiftUI

/// Starting playback on the watch. watchOS lets an app use the network's sockets
/// (which FFmpeg opens streams with) only while its long-form audio session is
/// active, so the session is activated first, and what plays is opened after. The
/// first time, the watch may ask where to play (its speaker, or headphones).
extension Notification.Name {
    /// Something was chosen and plays: Now Playing opens
    static let showNowPlaying = Notification.Name("FPShowNowPlaying")
}

enum WatchAudio {
    /// Runs `play` on the main thread once the session is active; says so if it
    /// could not be.
    static func play(_ play: @escaping () -> Void) {
        let session = AVAudioSession.sharedInstance()
        NSLog("FastPlay: activating the audio session (category %@, policy %d)", session.category.rawValue,
              session.routeSharingPolicy.rawValue)
        session.activate(options: []) { activated, error in
            NSLog("FastPlay: activation answered: %d %@", activated, error.map { String(describing: $0) } ?? "")
            DispatchQueue.main.async {
                if activated {
                    NSLog("FastPlay: opening")
                    play()
                    NSLog("FastPlay: opened; loaded %d, playing %d", FPEngine.shared.loaded, FPEngine.shared.playing)
                    // What was chosen is playing: to the player
                    if FPEngine.shared.loaded {
                        NotificationCenter.default.post(name: .showNowPlaying, object: nil)
                    }
                } else {
                    NSLog("FastPlay: the audio session was not activated: %@",
                          error.map { String(describing: $0) } ?? "no error")
                    AccessibilityNotification.Announcement("FastPlay could not get the sound. "
                        + "Choose the watch's speaker or headphones to play through.").post()
                }
            }
        }
    }
}

/// Something said to VoiceOver, from anywhere
enum AccessibilityAnnouncer {
    static func say(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
