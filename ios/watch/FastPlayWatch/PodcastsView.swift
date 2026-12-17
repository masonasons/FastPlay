import SwiftUI

/// Podcasts: the subscriptions (shared with the iPhone app's and the desktop's
/// database), their episodes, and a search of the podcast directory.
struct PodcastsView: View {
    @State private var podcasts: [FPPodcast] = []

    var body: some View {
        List {
            NavigationLink {
                PodcastSearchView(onSubscribed: reload)
            } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            Section("Subscriptions") {
                if podcasts.isEmpty {
                    Text("No subscriptions").foregroundStyle(.secondary)
                }
                ForEach(podcasts, id: \.identifier) { podcast in
                    NavigationLink(podcast.name) {
                        EpisodesView(feedURL: podcast.feedURL, name: podcast.name)
                    }
                    .swipeActions {
                        Button("Unsubscribe", role: .destructive) { remove(podcast) }
                    }
                }
            }
        }
        .navigationTitle("Podcasts")
        .onAppear(perform: reload)
    }

    private func reload() {
        podcasts = FPEngine.shared.podcasts
    }

    private func remove(_ podcast: FPPodcast) {
        FPEngine.shared.removePodcast(podcast.identifier)
        reload()
    }
}

/// A feed's episodes, newest first. Choosing one plays it and the older ones after it.
struct EpisodesView: View {
    let feedURL: String
    let name: String
    @State private var episodes: [FPEpisode] = []
    @State private var loading = true
    @State private var error: String?
    @ObservedObject private var downloads = PodcastDownloads.shared

    var body: some View {
        List {
            if loading {
                ProgressView("Loading")
            } else if let error, episodes.isEmpty {
                Text(error).foregroundStyle(.secondary)
            } else if episodes.isEmpty {
                Text("No episodes").foregroundStyle(.secondary)
            }
            ForEach(Array(episodes.enumerated()), id: \.offset) { index, episode in
                Button {
                    play(from: index)
                } label: {
                    VStack(alignment: .leading) {
                        Text(episode.title).lineLimit(3)
                        Text(detail(episode)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .swipeActions {
                    if downloads.isDownloading(episode) {
                        Button("Cancel Download") { downloads.cancel(episode) }
                    } else if downloads.localPath(for: episode) != nil {
                        Button("Delete Download", role: .destructive) { downloads.delete(episode) }
                    } else {
                        Button("Download") { downloads.download(episode, podcast: name) }.tint(.blue)
                    }
                }
            }
        }
        .id(downloads.version)
        .navigationTitle(name)
        .task {
            FPEngine.shared.loadEpisodes(ofFeed: feedURL) { _, found, failure in
                episodes = found
                error = failure
                loading = false
            }
        }
    }

    /// The episodes from this one on, as the playlist: those downloaded from their
    /// files on the watch, the rest from the network
    private func play(from index: Int) {
        let urls = episodes.map { downloads.localPath(for: $0) ?? $0.audioURL }
        let names = episodes.map(\.title)
        WatchAudio.play { FPEngine.shared.playURLs(urls, names: names, startingAt: index) }
    }

    private func detail(_ episode: FPEpisode) -> String {
        var parts = [String]()
        if !episode.date.isEmpty { parts.append(episode.date) }
        if episode.duration > 0 { parts.append(FPEngine.formatTime(Double(episode.duration))) }
        if let fraction = downloads.progress[episode.audioURL] {
            parts.append(fraction < 0 ? "Downloading" : "Downloading \(Int(fraction * 100))%")
        } else if downloads.localPath(for: episode) != nil {
            parts.append("Downloaded")
        }
        return parts.joined(separator: ", ")
    }
}

/// A search of the podcast directory. A podcast found can be listened to, or
/// subscribed to.
struct PodcastSearchView: View {
    var onSubscribed: () -> Void
    @State private var query = ""
    @State private var results: [FPPodcastResult] = []
    @State private var searching = false
    @State private var searched = false

    var body: some View {
        List {
            TextField("Podcast name", text: $query)
                .onSubmit(search)
            if searching {
                ProgressView("Searching")
            } else if searched && results.isEmpty {
                Text("No podcasts found").foregroundStyle(.secondary)
            }
            ForEach(Array(results.enumerated()), id: \.offset) { _, result in
                NavigationLink {
                    EpisodesView(feedURL: result.feedURL, name: result.name)
                        .toolbar {
                            if !FPEngine.shared.isSubscribed(toFeed: result.feedURL) {
                                Button("Subscribe") { subscribe(result) }
                            }
                        }
                } label: {
                    VStack(alignment: .leading) {
                        Text(result.name)
                        if !result.author.isEmpty {
                            Text(result.author).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .swipeActions { Button("Subscribe") { subscribe(result) }.tint(.green) }
            }
        }
        .navigationTitle("Search")
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searching = true
        FPEngine.shared.searchPodcasts(text) { found in
            results = found
            searching = false
            searched = true
        }
    }

    private func subscribe(_ result: FPPodcastResult) {
        FPEngine.shared.subscribeToPodcast(named: result.name, feedURL: result.feedURL)
        onSubscribed()
        AccessibilityNotification.Announcement("Subscribed to \(result.name)").post()
    }
}
