import SwiftUI
import UniformTypeIdentifiers

struct RatingsSettings: View {
    let ratings: FilmRatings
    @State private var token = ""
    @State private var choosingIMDbFile = false
    @State private var updatingIMDb = false
    @State private var connectingTMDB = false
    @State private var error: String?

    var body: some View {
        Form {
            Section("IMDb") {
                Text("Use IMDb’s title ratings dataset for personal, non-commercial viewing on this Mac.")
                HStack {
                    Button(ratings.hasIMDbSource ? "Replace Ratings File…" : "Import Ratings File…") {
                        choosingIMDbFile = true
                    }
                    if ratings.hasIMDbSource {
                        Button("Remove Ratings File", role: .destructive) {
                            updateIMDb { try await ratings.removeIMDb() }
                        }
                    }
                    if updatingIMDb { ProgressView().controlSize(.small).accessibilityLabel("Updating IMDb ratings") }
                }
                .disabled(updatingIMDb)
                Link("Get the IMDb ratings dataset", destination: URL(string: "https://data.imdb.com/non-commercial-datasets/#imdb-dataset-details")!)
            }

            Section("TMDB") {
                if ratings.isTMDBConnected {
                    LabeledContent("API access", value: "Connected")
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

            Section("Rotten Tomatoes") {
                Text("Rotten Tomatoes scores require an approved data licence.")
                Link("Rotten Tomatoes licensing", destination: URL(string: "https://www.rottentomatoes.com/help_desk/licensing")!)
            }

            if ratings.hasIMDbSource || ratings.isTMDBConnected {
                Section("Credits") {
                    if ratings.hasIMDbSource {
                        Link("Information courtesy of IMDb (https://www.imdb.com). Used with permission.", destination: URL(string: "https://www.imdb.com")!)
                    }
                    if ratings.isTMDBConnected {
                        Link(destination: URL(string: "https://www.themoviedb.org")!) {
                            Image("tmdb-logo", bundle: .module)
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
        .task { ratings.loadTMDB() }
        .fileImporter(
            isPresented: $choosingIMDbFile,
            allowedContentTypes: [.tabSeparatedText, UTType(filenameExtension: "gz") ?? .archive]
        ) { selected in
            updateIMDb { try await ratings.importIMDb(from: selected.get()) }
        }
        .alert("Ratings", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func updateIMDb(_ work: @escaping () async throws -> Void) {
        updatingIMDb = true
        Task {
            defer { updatingIMDb = false }
            do { try await work() } catch { self.error = error.localizedDescription }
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
