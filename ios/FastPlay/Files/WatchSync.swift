import Foundation
import WatchConnectivity

/// Sending files to FastPlay on the Apple Watch. The watch's own copy of a file goes
/// in its FastPlay folder, in a folder of the same name as the one it was sent
/// from, so an album sent stays an album. WatchConnectivity carries them in the
/// background, a file at a time, while the watch is near; the watch app need not
/// be open.
final class WatchSync: NSObject, WCSessionDelegate {
    static let shared = WatchSync()

    /// The metadata key for the folder on the watch a file goes in
    static let folderKey = "folder"

    /// Told of a transfer that failed, on the main thread
    var onError: ((String) -> Void)?

    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    /// Called once, at launch
    func start() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    /// Whether there is a watch with FastPlay on it to send to
    var canSend: Bool {
        guard let session, session.activationState == .activated else { return false }
        return session.isPaired && session.isWatchAppInstalled
    }

    /// The session's state, for a log
    var stateDescription: String {
        guard let session else { return "not supported" }
        return "activation \(session.activationState.rawValue), paired \(session.isPaired), "
            + "app installed \(session.isWatchAppInstalled)"
    }

    /// Files waiting to go, or on their way
    var pendingCount: Int {
        session?.outstandingFileTransfers.filter(\.isTransferring).count ?? 0
    }

    /// Sends files, and the playable files in folders (and their folders), to the
    /// watch. Returns how many files are going. (`ignoringInstalled`: for a test
    /// in the simulator, which only knows the watch app is installed when Xcode ran it.)
    @discardableResult
    func send(_ urls: [URL], ignoringInstalled: Bool = false) -> Int {
        guard let session, canSend || (ignoringInstalled && session.activationState == .activated) else { return 0 }
        var count = 0
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue {
                for file in playableFiles(in: url) {
                    // The folder's own name, then any folders within it
                    let relative = file.deletingLastPathComponent().path
                        .dropFirst(url.deletingLastPathComponent().path.count)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    session.transferFile(file, metadata: [Self.folderKey: relative])
                    count += 1
                }
            } else if FPEngine.shared.isPlayableFile(url.path) {
                session.transferFile(url, metadata: [Self.folderKey: url.deletingLastPathComponent().lastPathComponent])
                count += 1
            }
        }
        return count
    }

    private func playableFiles(in folder: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                          options: [.skipsHiddenFiles]) else { return [] }
        return walker.compactMap { $0 as? URL }
            .filter { FPEngine.shared.isPlayableFile($0.path) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()  // a different watch was chosen
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard let error else { return }
        let name = fileTransfer.file.fileURL.lastPathComponent
        DispatchQueue.main.async {
            self.onError?("\(name) did not reach the watch: \(error.localizedDescription)")
        }
    }
}
