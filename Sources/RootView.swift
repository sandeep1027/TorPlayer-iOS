import SwiftUI
import TorPlayerCore
import UIKit

enum AppTab: Hashable {
    case home, search, downloads, library, settings
}

struct RootView: View {
    @AppStorage("acceptedNotice") private var accepted = false
    /// Redraws every screen when the background colour changes.
    @AppStorage(SettingKey.pureBlack) private var pureBlack = false

    @StateObject private var downloads = Downloads()
    @StateObject private var saved = Saved()
    @StateObject private var search = SearchModel()
    @State private var tab = AppTab.home
    /// Screens made so far; they are kept, so that each stays where it was left.
    @State private var visited: Set<AppTab> = [.home]
    @State private var typing = false
    @Environment(\.accessibilityReduceMotion) private var calm
    /// A magnet link handed over by another app, waiting to be confirmed.
    @State private var offered: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                page(.home) {
                    HomeView(search: search) { query in
                        search.query = query
                        search.search()
                        tab = .search
                    }
                }
                page(.search) { SearchView(model: search) }
                page(.downloads) { DownloadsView(goSearch: { tab = .search }) }
                page(.library) { LibraryView(goSearch: { tab = .search }) }
                page(.settings) { SettingsView(shown: tab == .settings) }
            }
            // The keyboard needs the room.
            if !typing { PillTabBar(tab: $tab) }
        }
        .onChange(of: tab) { visited.insert($0) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            typing = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            typing = false
        }
        .id(pureBlack)
        .environmentObject(downloads)
        .environmentObject(saved)
        .onAppear { downloads.start() }
        .task {
            // Watch rules run while the app is open.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if accepted { await Watchlist.shared.checkDue(downloads) }
                downloads.cleanUp(saved)
                try? await Task.sleep(nanoseconds: 55_000_000_000)
            }
        }
        .onChange(of: phase) { now in
            if now == .background { downloads.saveForLater() }
        }
        .onOpenURL { url in
            if url.scheme?.lowercased() == "magnet" { offered = url.absoluteString }
        }
        .alert(
            "Add this download?",
            isPresented: Binding(get: { offered != nil && accepted }, set: { if !$0 { offered = nil } }),
            presenting: offered
        ) { link in
            Button("Download") {
                downloads.notice = downloads.add(link)
                tab = .downloads
            }
            Button("Cancel", role: .cancel) {}
        } message: { link in
            Text(parseMagnet(link)?.name ?? "A magnet link")
        }
        .alert("Before you start", isPresented: .constant(!accepted)) {
            Button("I understand") { accepted = true }
        } message: {
            Text("TorPlayer searches public torrent indexes. It does not host or index content. Downloading copyrighted material may be illegal where you live; you are responsible for what you download and share.")
        }
    }

    @ViewBuilder
    private func page<Content: View>(_ which: AppTab, @ViewBuilder content: () -> Content) -> some View {
        if visited.contains(which) || tab == which {
            content()
                .opacity(tab == which ? 1 : 0)
                .animation(calm ? nil : .easeOut(duration: 0.15), value: tab)
                .allowsHitTesting(tab == which)
                .accessibilityHidden(tab != which)
                .zIndex(tab == which ? 1 : 0)
        }
    }
}
