import SwiftUI

struct BrowserPane: View {
    private struct TrailerRequest: Equatable {
        let browser: ObjectIdentifier
        let page: TubiSite.TitlePage
        let revision: Int
    }

    let browser: TubiBrowser
    let openInBrowser: (URL) -> Void
    @State private var unavailableTrailer: TrailerRequest?

    private var trailerRequest: TrailerRequest? {
        browser.trailerPage.map { TrailerRequest(browser: ObjectIdentifier(browser), page: $0,
                                                  revision: browser.documentRevision) }
    }

    var body: some View {
        let request = trailerRequest
        ZStack(alignment: .top) {
            TubiWebView(browser: browser)
                .opacity(browser.failure == nil ? 1 : 0)
                .allowsHitTesting(browser.failure == nil)
                .accessibilityHidden(browser.failure != nil)

            if let error = browser.failure {
                ContentUnavailableView {
                    Label("Tubi Couldn’t Load", systemImage: "play.rectangle")
                } description: {
                    Text(error)
                } actions: {
                    HStack {
                        Button(action: browser.reload) {
                            if browser.failedFilmResume != nil {
                                Text("Retry Resume")
                            } else {
                                Text("Try Again")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Open in Browser") { openInBrowser(browser.fallbackURL) }
                            .buttonStyle(.bordered)
                    }
                }
            }

            if browser.isLoading {
                ProgressView(value: browser.progress)
                    .progressViewStyle(.linear)
                    .padding(.horizontal, 3)
                    .accessibilityLabel("Loading Tubi")
                    .allowsHitTesting(false)
            }
        }
        .background(DeskTheme.background)
        .safeAreaInset(edge: .top, spacing: 0) {
            if let request, unavailableTrailer == request {
                Label("This trailer is currently unavailable on Tubi.", systemImage: "exclamationmark.circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(DeskTheme.surface)
                    .onAppear {
                        AccessibilityNotification.Announcement(
                            String(localized: "This trailer is currently unavailable on Tubi.")
                        ).post()
                    }
            }
        }
        .task(id: request) {
            guard let request else { return }
            while !Task.isCancelled {
                if await browser.trailerIsUnavailable(request.page) {
                    unavailableTrailer = request
                    return
                }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        .overlay(alignment: .top) {
            if browser.playerLayout == .floating {
                Color.clear
                    .frame(height: 12)
                    .contentShape(Rectangle())
                    .gesture(WindowDragGesture())
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if browser.playerLayout == .floating {
                Button {
                    Task { await browser.exitPlayerPresentation() }
                } label: {
                    Label("Restore Window", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(8)
            }
        }
        .onAppear { browser.setMediaPlaybackSuspended(false) }
        .onDisappear {
            guard !browser.isPictureInPicture, !browser.isChangingFloatingWindowStyle else { return }
            browser.pauseMediaPlayback()
            browser.setMediaPlaybackSuspended(true)
        }
    }
}
