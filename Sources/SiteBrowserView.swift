import SwiftUI
import TorPlayerCore
import WebKit

/// Something the person picked on a site.
private struct Pick: Identifiable {
    let id = UUID()
    let name: String
    var magnet: String?
    var file: URL?
    /// A name that is only a hash says nothing, so watching is offered too.
    let watchable: Bool
}

@MainActor
private final class Browser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    @Published var host: String
    @Published var loading = true
    @Published var canGoBack = false
    /// A page elsewhere that was held back.
    @Published var blocked: URL?
    @Published var pick: Pick?
    @Published var notice = ""

    let view: WKWebView
    private var allowed: Set<String>
    private var saving: URL?

    init(site: BrowseSite, query: String) {
        host = site.host
        allowed = [site.host]
        view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        if let url = URL(string: site.searchAddress(query)) { view.load(URLRequest(url: url)) }
    }

    func openBlocked() {
        guard let url = blocked, let host = url.host?.lowercased() else { return }
        allowed.insert(host)
        blocked = nil
        view.load(URLRequest(url: url))
    }

    // MARK: Where pages may go

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        let address = url.absoluteString
        if url.scheme?.lowercased() == "magnet" {
            if let magnet = parseMagnet(address) {
                let untitled = magnet.name == magnet.infoHash
                pick = Pick(
                    name: cleanText(magnet.name), magnet: magnet.magnet,
                    watchable: untitled || looksLikeVideo(magnet.name)
                )
            } else {
                notice = "That magnet link could not be read."
            }
            return .cancel
        }
        // Frames inside a page are the page's own business.
        if let frame = action.targetFrame, !frame.isMainFrame { return .allow }
        // Other apps are never opened from here.
        guard webHost(address) != nil else { return .cancel }
        if isOnHosts(address, allowed) || isTorrentFile(address) {
            blocked = nil
            return .allow
        }
        // On such sites other addresses are mostly advertising.
        blocked = url
        return .cancel
    }

    /// Links that ask for a new window open here or not at all.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // The request has already passed the check above.
        if let url = action.request.url, isOnHosts(url.absoluteString, allowed) {
            webView.load(action.request)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        let http = response.response as? HTTPURLResponse
        let disposition = http?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let address = response.response.url?.absoluteString ?? ""
        if isTorrentFile(address, mimeType: response.response.mimeType ?? "", disposition: disposition) {
            return .download
        }
        // Only torrent files are accepted; nothing else is saved.
        if !response.canShowMIMEType || disposition.lowercased().hasPrefix("attachment") {
            notice = "Only torrent files can be downloaded here."
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // MARK: Torrent files

    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String
    ) async -> URL? {
        // A torrent file is small; anything large is something else.
        guard response.expectedContentLength < 20_000_000 else {
            notice = "That file is too large to be a torrent file."
            return nil
        }
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".torrent")
        saving = target
        pendingName = suggestedFilename.replacingOccurrences(of: ".torrent", with: "")
        return target
    }

    private var pendingName = ""

    func downloadDidFinish(_ download: WKDownload) {
        guard let saving else { return }
        pick = Pick(name: cleanText(pendingName), file: saving, watchable: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        notice = "The torrent file could not be downloaded."
    }

    // MARK: Progress

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let found = webView.url?.host { host = found }
        canGoBack = webView.canGoBack
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        canGoBack = webView.canGoBack
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loading = false
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        loading = false
        // Pages held back by this browser also end up here; those are not failures.
        let code = (error as NSError).code
        if (error as NSError).domain == NSURLErrorDomain, code != NSURLErrorCancelled {
            notice = error.localizedDescription
        }
    }
}

private struct WebPage: UIViewRepresentable {
    let view: WKWebView

    func makeUIView(context: Context) -> WKWebView { view }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// A small browser for a site the app cannot search itself. The person does the
/// browsing; a magnet link or torrent file they tap comes back to the app.
struct SiteBrowserView: View {
    let site: BrowseSite
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser: Browser
    @State private var watching: Watching?

    init(site: BrowseSite, query: String) {
        self.site = site
        _browser = StateObject(wrappedValue: Browser(site: site, query: query))
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").accessibilityLabel("Close")
                }
                Button { browser.view.goBack() } label: {
                    Image(systemName: "chevron.backward").accessibilityLabel("Back")
                }
                .disabled(!browser.canGoBack)
                VStack(alignment: .leading) {
                    Text(site.label).font(.headline)
                    Text(browser.host)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button { browser.view.reload() } label: {
                    Image(systemName: "arrow.clockwise").accessibilityLabel("Reload")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            Text(browser.notice.isEmpty ? "Tap a magnet link or a torrent file to add it." : browser.notice)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let blocked = browser.blocked {
                HStack {
                    Text("Blocked a page from \(blocked.host ?? "another site").")
                        .font(.footnote)
                    Spacer()
                    Button("Open anyway") { browser.openBlocked() }
                        .font(.footnote.bold())
                }
                .padding(.horizontal, 16)
            }
            if browser.loading { ProgressView() }
            WebPage(view: browser.view)
        }
        .background(Brand.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .confirmationDialog(
            browser.pick?.name ?? "",
            isPresented: Binding(get: { browser.pick != nil }, set: { if !$0 { browser.pick = nil } }),
            titleVisibility: .visible,
            presenting: browser.pick
        ) { pick in
            if pick.watchable {
                Button("Watch now") { add(pick, watch: true) }
            }
            Button("Download") { add(pick, watch: false) }
            Button("Cancel", role: .cancel) {}
        }
        .fullScreenCover(item: $watching) { target in
            WatchView(id: target.id)
                .environmentObject(downloads)
                .environmentObject(saved)
        }
    }

    private func add(_ pick: Pick, watch: Bool) {
        var id: String?
        if let magnet = pick.magnet {
            browser.notice = downloads.add(magnet)
            id = parseInput(magnet)?.infoHash
        } else if let file = pick.file {
            let added = downloads.addFile(file)
            browser.notice = added.message
            id = added.id
            try? FileManager.default.removeItem(at: file)
        }
        if watch, let id, downloads.contains(id) { watching = Watching(id: id) }
    }
}
