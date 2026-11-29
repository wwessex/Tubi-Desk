import SwiftUI

struct RatingsSettings: View {
    let ratings: FilmRatings
    @State private var token = ""
    @State private var connectingTMDB = false
    @State private var error: String?

    var body: some View {
        Form {
            Section("IMDb") {
                Text("Use IMDb’s title ratings dataset for personal, non-commercial viewing on this Mac.")
                Toggle("Automatically update IMDb ratings", isOn: Bindable(ratings).automaticallyUpdatesIMDb)
                    .onChange(of: ratings.automaticallyUpdatesIMDb) { _, enabled in
                        if enabled { Task { await ratings.refreshIMDb() } }
                    }
                HStack {
                    Button(ratings.hasIMDbSource ? String(localized: "Refresh IMDb Ratings") : String(localized: "Download IMDb Ratings")) {
                        Task { await ratings.refreshIMDb(force: true) }
                    }
                    .disabled(ratings.isUpdatingIMDb)
                    if ratings.isUpdatingIMDb { ProgressView().controlSize(.small).accessibilityLabel("Updating IMDb ratings") }
                }
                if let updated = ratings.imdbUpdatedAt {
                    LabeledContent("Last updated") { Text(updated, format: .dateTime.day().month().year()) }
                }
                if let message = ratings.imdbUpdateError { Text(message).foregroundStyle(.secondary) }
                Link("IMDb dataset and terms", destination: URL(string: "https://data.imdb.com/non-commercial-datasets/")!)
            }

            Section("TMDB") {
                if ratings.isTMDBConnected {
                    LabeledContent("API access") { Text("Connected") }
                    Button("Disconnect TMDB") {
                        do { try ratings.disconnectTMDB() } catch { self.error = error.localizedDescription }
                    }
                } else {
                    SecureField("API Read Access Token", text: $token)
                        .disabled(connectingTMDB)
                        .onSubmit(connectTMDB)
                    HStack {
                        Button("Connect TMDB", action: connectTMDB)
                            .disabled(connectingTMDB || token.isEmpty)
                        if connectingTMDB { ProgressView().controlSize(.small).accessibilityLabel("Connecting to TMDB") }
                    }
                    if let message = ratings.tmdbKeychainError { Text(message).foregroundStyle(.secondary) }
                    Link("Get TMDB API access", destination: URL(string: "https://developer.themoviedb.org/docs/authentication-application")!)
                }
            }

            if ratings.hasIMDbSource || ratings.isTMDBConnected {
                Section("Credits") {
                    if ratings.hasIMDbSource {
                        Link("Information courtesy of IMDb (https://www.imdb.com). Used with permission.", destination: URL(string: "https://www.imdb.com")!)
                    }
                    if ratings.isTMDBConnected {
                        Link(destination: URL(string: "https://www.themoviedb.org")!) {
                            Image("tmdb-logo", bundle: TubiResources.bundle)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 140)
                                .accessibilityLabel("The Movie Database")
                        }
                        Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            ratings.loadTMDB()
            await ratings.refreshIMDb()
        }
        .alert("Ratings", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func connectTMDB() {
        guard !connectingTMDB, !token.isEmpty else { return }
        connectingTMDB = true
        Task {
            defer { connectingTMDB = false }
            do {
                try await ratings.connectTMDB(token: token)
                token = ""
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
