import SwiftUI
import TorPlayerCore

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
    /// A magnet link handed over by another app, waiting to be confirmed.
    @State private var offered: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView(selection: $tab) {
            HomeView(search: search) { query in
                search.query = query
                search.search()
                tab = .search
            }
            .tabItem { Label("Home", systemImage: "house") }
            .tag(AppTab.home)
            SearchView(model: search)
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag(AppTab.search)
            DownloadsView()
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle") }
                .tag(AppTab.downloads)
            LibraryView()
                .tabItem { Label("Library", systemImage: "square.stack") }
                .tag(AppTab.library)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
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
}
