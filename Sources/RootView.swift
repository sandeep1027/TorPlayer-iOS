import SwiftUI

struct RootView: View {
    @AppStorage("acceptedNotice") private var accepted = false

    var body: some View {
        TabView {
            SearchView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
            TorrentView()
                .tabItem { Label("Torrent", systemImage: "arrow.down.circle") }
            PlayerTestView()
                .tabItem { Label("Play", systemImage: "play.rectangle") }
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
