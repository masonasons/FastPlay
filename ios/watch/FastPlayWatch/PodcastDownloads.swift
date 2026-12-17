import Foundation
import WatchKit

/// Podcast episodes downloaded to the watch, to play without the phone or the
/// network. Each goes in Podcasts/<podcast>/ in FastPlay's files on the watch (so
/// Files shows them too, and deletes them), under the episode's title. They download
/// in a background session: on with the app closed, the system waking it to finish.
@MainActor
final class PodcastDownloads: NSObject, ObservableObject {
    static let shared = PodcastDownloads()
    static let sessionIdentifier = "me.masonasons.fastplay.watch.downloads"

    /// How far each download in progress has got (0 to 1, or -1 not yet known), by
    /// the episode's address
    @Published private(set) var progress: [String: Double] = [:]
    /// Bumped when one finishes or fails, for the lists to look again
    @Published private(set) var version = 0

    // Where each finished one is, by its address, relative to FastPlay's folder
    private static let indexKey = "EpisodeDownloads"
    // Where each in progress is to go, by its address
    private static let pendingKey = "EpisodeDownloadsPending"

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()
    private var backgroundTasks: [WKURLSessionRefreshBackgroundTask] = []

    /// Called at launch: downloads under way come back with their progress
    func start() {
        session.getAllTasks { tasks in
            Task { @MainActor in
                for task in tasks {
                    if let url = task.originalRequest?.url?.absoluteString { self.progress[url] = -1 }
                }
            }
        }
    }

    /// The system woke the app for the session's events (a download finished)
    func handle(_ task: WKURLSessionRefreshBackgroundTask) {
        backgroundTasks.append(task)
        _ = session
    }

    func localPath(for episode: FPEpisode) -> String? {
        guard let relative = (UserDefaults.standard.dictionary(forKey: Self.indexKey) as? [String: String])?[episode.audioURL]
        else { return nil }
        let path = (FPEngine.shared.documentsPath as NSString).appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    func isDownloading(_ episode: FPEpisode) -> Bool { progress[episode.audioURL] != nil }

    func download(_ episode: FPEpisode, podcast: String) {
        guard let url = URL(string: episode.audioURL), !isDownloading(episode), localPath(for: episode) == nil
        else { return }
        var ext = url.pathExtension.lowercased()
        if ext.isEmpty || ext.count > 4 { ext = "mp3" }
        let relative = "Podcasts/\(Self.safeName(podcast))/\(Self.safeName(episode.title)).\(ext)"
        var pending = UserDefaults.standard.dictionary(forKey: Self.pendingKey) as? [String: String] ?? [:]
        pending[episode.audioURL] = relative
        UserDefaults.standard.set(pending, forKey: Self.pendingKey)
        progress[episode.audioURL] = -1
        session.downloadTask(with: url).resume()
    }

    func cancel(_ episode: FPEpisode) {
        session.getAllTasks { tasks in
            tasks.filter { $0.originalRequest?.url?.absoluteString == episode.audioURL }.forEach { $0.cancel() }
        }
        progress[episode.audioURL] = nil
    }

    func delete(_ episode: FPEpisode) {
        if let path = localPath(for: episode) { try? FileManager.default.removeItem(atPath: path) }
        var index = UserDefaults.standard.dictionary(forKey: Self.indexKey) as? [String: String] ?? [:]
        index[episode.audioURL] = nil
        UserDefaults.standard.set(index, forKey: Self.indexKey)
        version += 1
        NotificationCenter.default.post(name: .watchFilesChanged, object: nil)
    }

    /// A name a file can have: no slashes or colons, not too long
    static func safeName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String((cleaned.isEmpty ? "Episode" : cleaned).prefix(80))
    }

    // Moved into place here, as the file is gone once this returns
    nonisolated private static func keep(_ location: URL, for address: String) -> Bool {
        let defaults = UserDefaults.standard
        guard var pending = defaults.dictionary(forKey: pendingKey) as? [String: String],
              let relative = pending[address] else { return false }
        let documents = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true)[0]
        let destination = URL(fileURLWithPath: documents).appendingPathComponent(relative)
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            NSLog("FastPlay: could not keep the download of %@: %@", address, error.localizedDescription)
            return false
        }
        pending[address] = nil
        defaults.set(pending, forKey: pendingKey)
        var index = defaults.dictionary(forKey: indexKey) as? [String: String] ?? [:]
        index[address] = relative
        defaults.set(index, forKey: indexKey)
        return true
    }
}

extension PodcastDownloads: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        guard let address = downloadTask.originalRequest?.url?.absoluteString else { return }
        let ok = Self.keep(location, for: address)
        Task { @MainActor in
            self.progress[address] = nil
            self.version += 1
            NotificationCenter.default.post(name: .watchFilesChanged, object: nil)
            if !ok { AccessibilityAnnouncer.say("The episode could not be saved.") }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let address = downloadTask.originalRequest?.url?.absoluteString else { return }
        let fraction = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : -1
        Task { @MainActor in self.progress[address] = fraction }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let address = task.originalRequest?.url?.absoluteString else { return }
        let cancelled = (error as? URLError)?.code == .cancelled
        Task { @MainActor in
            self.progress[address] = nil
            self.version += 1
            if !cancelled { AccessibilityAnnouncer.say("A download failed: \(error.localizedDescription)") }
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            self.backgroundTasks.forEach { $0.setTaskCompletedWithSnapshot(false) }
            self.backgroundTasks.removeAll()
        }
    }
}
