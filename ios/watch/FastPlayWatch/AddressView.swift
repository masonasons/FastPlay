import SwiftUI

/// Playing an address: a stream, a file on a server, or a playlist (M3U, PLS), whose
/// entries then play as the playlist. Typed, dictated or scribbled.
struct AddressView: View {
    @AppStorage("LastAddress") private var address = ""
    @State private var playing = false

    var body: some View {
        List {
            TextField("Address", text: $address)
                .textContentType(.URL)
                .onSubmit(play)
            Button("Play", action: play)
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || playing)
            if playing { ProgressView() }
        }
        .navigationTitle("Play an Address")
    }

    private func play() {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // Dictation says "example dot com": an address without a scheme is taken as http
        if !text.contains("://") { text = "http://" + text.replacingOccurrences(of: " ", with: "") }
        address = text
        playing = true
        WatchAudio.play {
            Task { @MainActor in
                await PlaylistText.play(address: text)
                playing = false
                if FPEngine.shared.loaded {
                    NotificationCenter.default.post(name: .showNowPlaying, object: nil)
                }
            }
        }
    }
}
