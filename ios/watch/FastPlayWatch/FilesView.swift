import SwiftUI

/// The files on the watch, sent from the iPhone app (Send to Apple Watch, in its
/// file browser). A file plays with the rest of its folder after it; a folder can
/// be played whole, or deleted to make room.
struct FilesView: View {
    var folder: URL = WatchFiles.shared.root
    var title = "Files"
    @State private var folders: [URL] = []
    @State private var files: [URL] = []
    @State private var toDelete: URL?

    var body: some View {
        List {
            if folders.isEmpty && files.isEmpty {
                Text(folder == WatchFiles.shared.root
                     ? "No files yet. On your iPhone, choose Send to Apple Watch on a file or folder in FastPlay."
                     : "This folder is empty.")
                    .foregroundStyle(.secondary)
            }
            if !files.isEmpty && folder != WatchFiles.shared.root {
                Button {
                    FPEngine.shared.playFolder(folder.path)
                } label: {
                    Label("Play All", systemImage: "play.fill")
                }
            }
            ForEach(folders, id: \.self) { item in
                NavigationLink {
                    FilesView(folder: item, title: item.lastPathComponent)
                } label: {
                    Label(item.lastPathComponent, systemImage: "folder")
                }
                .swipeActions { Button("Delete", role: .destructive) { toDelete = item } }
                .accessibilityAction(named: "Delete") { toDelete = item }
            }
            ForEach(files, id: \.self) { item in
                Button {
                    FPEngine.shared.playFile(item.path)
                } label: {
                    Text(item.deletingPathExtension().lastPathComponent)
                }
                .swipeActions { Button("Delete", role: .destructive) { toDelete = item } }
                .accessibilityAction(named: "Delete") { toDelete = item }
            }
        }
        .navigationTitle(title)
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: .watchFilesChanged)) { _ in reload() }
        .confirmationDialog(deleteQuestion, isPresented: Binding(get: { toDelete != nil },
                                                                 set: { if !$0 { toDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let toDelete { WatchFiles.shared.delete(toDelete) }
                toDelete = nil
            }
        }
    }

    private var deleteQuestion: String {
        guard let toDelete else { return "" }
        return "Delete \(toDelete.lastPathComponent) (\(WatchFiles.shared.size(of: toDelete))) from the watch?"
    }

    private func reload() {
        (folders, files) = WatchFiles.shared.contents(of: folder)
        // FastPlay's own folders that are not music
        if folder == WatchFiles.shared.root {
            folders.removeAll { $0.lastPathComponent == "Recordings" && WatchFiles.shared.contents(of: $0).files.isEmpty }
        }
    }
}
