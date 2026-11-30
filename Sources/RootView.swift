import SwiftUI

struct RootView: View {
    @AppStorage("acceptedNotice") private var accepted = false

    @StateObject private var downloads = Downloads()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView {
            SearchView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
            DownloadsView()
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle") }
            PlayerTestView()
                .tabItem { Label("Play", systemImage: "play.rectangle") }
        }
        .environmentObject(downloads)
        .onAppear { downloads.start() }
        .onChange(of: phase) { now in
            if now == .background { downloads.saveForLater() }
        }
        .alert("Before you start", isPresented: .constant(!accepted)) {
            Button("I understand") { accepted = true }
        } message: {
            Text(
                "TorPlayer searches public torrent indexes. It does not host or index content. "
                    + "Downloading copyrighted material may be illegal where you live; you are "
                    + "responsible for what you download and share."
            )
        }
    }
}
