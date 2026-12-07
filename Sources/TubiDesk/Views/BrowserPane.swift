import SwiftUI

struct BrowserPane: View {
    let browser: TubiBrowser
    let openInBrowser: (URL) -> Void

    var body: some View {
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
