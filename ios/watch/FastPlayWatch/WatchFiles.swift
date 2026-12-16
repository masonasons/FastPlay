import Foundation
import WatchConnectivity

extension Notification.Name {
    /// Files came from the phone, or were deleted
    static let watchFilesChanged = Notification.Name("FPWatchFilesChanged")
}

/// The files the iPhone app sends (its WatchSync), put in FastPlay's folder on the
/// watch: each in a folder of the name the phone gives, as it was there.
final class WatchFiles: NSObject, WCSessionDelegate {
    static let shared = WatchFiles()

    /// The metadata key for the folder a file goes in (the phone's WatchSync.folderKey)
    static let folderKey = "folder"

    /// FastPlay's folder on the watch: the engine's music folder
    var root: URL { URL(fileURLWithPath: FPEngine.shared.documentsPath, isDirectory: true) }

    /// Called once, at launch: files sent while the app was closed arrive then.
    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}

    // The file is gone when this returns, so it is moved here, on the session's queue.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let folder = Self.safeFolder(file.metadata?[Self.folderKey] as? String ?? "")
        let destinationFolder = folder.isEmpty ? root : root.appendingPathComponent(folder, isDirectory: true)
        let destination = destinationFolder.appendingPathComponent(file.fileURL.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)  // sent again: the newer copy
            }
            try FileManager.default.moveItem(at: file.fileURL, to: destination)
            NSLog("FastPlay: received %@", destination.path)
        } catch {
            NSLog("FastPlay: could not keep %@: %@", file.fileURL.lastPathComponent, error.localizedDescription)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .watchFilesChanged, object: nil)
        }
    }

    /// A folder path from the phone, kept inside FastPlay's folder: no "..", no
    /// leading slash, nothing empty.
    static func safeFolder(_ path: String) -> String {
        path.split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
            .joined(separator: "/")
    }

    /// What is in a folder, folders first, then the files FastPlay plays, each by name
    func contents(of folder: URL) -> (folders: [URL], files: [URL]) {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let byName: (URL, URL) -> Bool = {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        let folders = items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        let files = items.filter { !folders.contains($0) && FPEngine.shared.isPlayableFile($0.path) }
        return (folders.sorted(by: byName), files.sorted(by: byName))
    }

    /// The space the files in a folder take, as "12.3 MB"
    func size(of url: URL) -> String {
        var total: Int64 = 0
        if let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let file as URL in walker {
                total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        } else {
            total = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        NotificationCenter.default.post(name: .watchFilesChanged, object: nil)
    }
}
