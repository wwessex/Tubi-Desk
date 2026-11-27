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
                        Button("Try Again", action: browser.reload)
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
        .onAppear { browser.setMediaPlaybackSuspended(false) }
        .onDisappear {
            browser.pauseMediaPlayback()
            browser.setMediaPlaybackSuspended(true)
        }
    }
}
