import SwiftUI

/// Internet radio: the saved stations (the same as the iPhone app's and the
/// desktop's), and a search of the station directories.
struct RadioView: View {
    @State private var favorites: [FPRadioStation] = []

    var body: some View {
        List {
            NavigationLink {
                RadioSearchView(onSaved: reload)
            } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            Section("Saved stations") {
                if favorites.isEmpty {
                    Text("No saved stations").foregroundStyle(.secondary)
                }
                ForEach(favorites, id: \.identifier) { station in
                    PlayButton(title: station.name) {
                        FPEngine.shared.playURL(station.url, name: station.name)
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) {
                            FPEngine.shared.removeRadioFavorite(station.identifier)
                            reload()
                        }
                    }
                    .accessibilityAction(named: "Remove") {
                        FPEngine.shared.removeRadioFavorite(station.identifier)
                        reload()
                    }
                }
            }
        }
        .navigationTitle("Radio")
        .onAppear(perform: reload)
    }

    private func reload() {
        favorites = FPEngine.shared.radioFavorites
    }
}

/// A search of one of the station directories. A station found plays when chosen,
/// and can be saved.
struct RadioSearchView: View {
    var onSaved: () -> Void
    @State private var query = ""
    @State private var directory = FPRadioDirectory.radioBrowser
    @State private var results: [FPRadioResult] = []
    @State private var searching = false
    @State private var searched = false
    @State private var message: String?

    var body: some View {
        List {
            TextField("Station name", text: $query)
                .onSubmit(search)
            Picker("Directory", selection: $directory) {
                Text("Radio Browser").tag(FPRadioDirectory.radioBrowser)
                Text("TuneIn").tag(FPRadioDirectory.tuneIn)
                Text("iHeartRadio").tag(FPRadioDirectory.iHeartRadio)
            }
            .onChange(of: directory) { if !query.isEmpty { search() } }
            if searching {
                ProgressView("Searching")
            } else if searched && results.isEmpty {
                Text("No stations found").foregroundStyle(.secondary)
            }
            ForEach(Array(results.enumerated()), id: \.offset) { _, result in
                Button {
                    play(result)
                } label: {
                    VStack(alignment: .leading) {
                        Text(result.name)
                        if !result.detail.isEmpty {
                            Text(result.detail).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .swipeActions { Button("Save") { save(result) }.tint(.green) }
                .accessibilityAction(named: "Save") { save(result) }
            }
        }
        .navigationTitle("Search")
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        }
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searching = true
        FPEngine.shared.searchRadio(text, directory: directory) { found in
            results = found
            searching = false
            searched = true
        }
    }

    private func play(_ result: FPRadioResult) {
        FPEngine.shared.resolveRadioResult(result) { url in
            guard let url else {
                message = "This station's address could not be found."
                return
            }
            FPEngine.shared.playURL(url, name: result.name)
        }
    }

    private func save(_ result: FPRadioResult) {
        FPEngine.shared.resolveRadioResult(result) { url in
            guard let url else {
                message = "This station's address could not be found."
                return
            }
            message = FPEngine.shared.addRadioFavoriteNamed(result.name, url: url)
                ? "Saved \(result.name)." : "\(result.name) is already saved."
            onSaved()
        }
    }
}

/// A row that plays something when chosen.
struct PlayButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
        }
    }
}
