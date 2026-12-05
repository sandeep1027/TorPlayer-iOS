import SwiftUI
import TorPlayerCore

/// What to watch next, saved searches, favourites and recent additions.
struct HomeView: View {
    @ObservedObject var search: SearchModel
    let runSearch: (String) -> Void
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
    @State private var watching: Watching?

    private struct Resumable: Identifiable {
        let item: DownloadItem
        let video: VideoEntry
        let progress: WatchProgress
        var id: String { Saved.key(item.id, video.index) }
    }

    private var resumable: [Resumable] {
        var found: [Resumable] = []
        for item in downloads.items {
            for video in downloads.videos(of: item) {
                if let progress = saved.progress(item.id, video.index), progress.resumeAt > 0 {
                    found.append(Resumable(item: item, video: video, progress: progress))
                }
            }
        }
        return Array(found.sorted { $0.progress.updated > $1.progress.updated }.prefix(5))
    }

    private var greeting: LocalizedStringKey {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(greeting)
                            .font(.bodyText)
                            .foregroundStyle(.secondary)
                        (Text("Tor") + Text("Player").foregroundColor(Brand.violet))
                            .font(.screenTitle)
                    }
                    Spacer()
                    LogoMark(size: 48)
                }
                .plainRow()

                ForEach(resumable) { entry in
                    Button {
                        watching = Watching(id: entry.item.id, video: entry.video.index)
                    } label: {
                        HStack(spacing: Space.l) {
                            Poster(title: entry.item.name, width: 60)
                            VStack(alignment: .leading, spacing: Space.s) {
                                Text("Continue watching")
                                    .font(.meta)
                                    .foregroundStyle(.secondary)
                                Text(entry.video.name)
                                    .font(.cardTitle)
                                    .lineLimit(2)
                                ProgressView(value: entry.progress.fraction).tint(Brand.teal)
                            }
                            Image(systemName: "play.fill")
                                .font(.meta.weight(.semibold))
                                .foregroundStyle(Brand.onViolet)
                                .frame(width: 44, height: 44)
                                .background(Brand.violet, in: Circle())
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cardRow()
                }

                if !saved.searches.isEmpty {
                    SectionHeading(title: "Saved searches").plainRow()
                    Flow {
                        ForEach(saved.searches, id: \.self) { query in
                            Button { runSearch(query) } label: {
                                Chip(verbatim: query, icon: "magnifyingglass")
                            }
                            .buttonStyle(.borderless)
                            .contextMenu {
                                Button(role: .destructive) { saved.toggleSearch(query) } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .plainRow()
                }

                NavigationLink {
                    FollowingView()
                } label: {
                    Label("Following and calendar", systemImage: "bell")
                        .font(.cardTitle)
                }
                .cardRow()

                shelf("Favourites", downloads.recent.filter { saved.isFavourite($0.id) })
                shelf("Recently added", Array(downloads.recent.prefix(5)))

                if downloads.items.isEmpty && saved.searches.isEmpty {
                    EmptyState(
                        title: "Start with a search",
                        message: "Saved searches, favourites and what you're watching appear here."
                    ) {
                        Button { runSearch(search.query) } label: {
                            Chip(text: "Search", icon: "magnifyingglass", filled: true, large: true)
                        }
                        .buttonStyle(.plain)
                    }
                    .plainRow()
                }
            }
            .cardList()
            .toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(item: $watching) { target in
                WatchView(id: target.id, start: target.video)
                    .environmentObject(downloads)
                    .environmentObject(saved)
            }
        }
    }

    @ViewBuilder
    private func shelf(_ title: LocalizedStringKey, _ items: [DownloadItem]) -> some View {
        if !items.isEmpty {
            SectionHeading(title: title).plainRow()
            ForEach(items) { item in
                Button { watching = Watching(id: item.id) } label: {
                    HStack(spacing: 12) {
                        Poster(title: item.name)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                                .font(.cardTitle)
                                .lineLimit(2)
                            Text(item.finished ? formatBytes(item.total) : NSLocalizedString("Downloading", comment: ""))
                                .font(.meta)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.meta.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .cardRow()
            }
        }
    }
}

/// A download chosen for watching.
struct Watching: Identifiable {
    let id: String
    var video: Int?
}
