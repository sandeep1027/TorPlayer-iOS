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
        return Array(found.sorted { $0.progress.updated > $1.progress.updated }.prefix(10))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        LogoMark()
                        (Text("Tor") + Text("Player").foregroundColor(Brand.violet))
                            .font(.title.bold())
                    }
                }
                .listRowBackground(Color.clear)

                let resume = resumable
                if !resume.isEmpty {
                    Section {
                        ForEach(resume) { entry in
                            Button {
                                watching = Watching(id: entry.item.id, video: entry.video.index)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(entry.video.name).lineLimit(2)
                                    ProgressView(value: entry.progress.fraction).tint(Brand.teal)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                        }
                    } header: {
                        SectionHeading(title: "Continue watching")
                    }
                    .listRowBackground(Brand.card)
                }

                if !saved.searches.isEmpty {
                    Section {
                        ForEach(saved.searches, id: \.self) { query in
                            Button { runSearch(query) } label: {
                                Label(query, systemImage: "magnifyingglass")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .swipeActions {
                                Button("Remove", role: .destructive) { saved.toggleSearch(query) }
                            }
                        }
                    } header: {
                        SectionHeading(title: "Saved searches")
                    }
                    .listRowBackground(Brand.card)
                }

                shelf("Favourites", downloads.recent.filter { saved.isFavourite($0.id) })
                shelf("Recently added", Array(downloads.recent.prefix(5)))

                if downloads.items.isEmpty && saved.searches.isEmpty {
                    Text("Search for something to watch. Saved searches and your downloads appear here.")
                        .foregroundStyle(.secondary)
                        .listRowBackground(Brand.card)
                }
            }
            .buttonStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(item: $watching) { target in
                WatchView(id: target.id, start: target.video)
                    .environmentObject(downloads)
                    .environmentObject(saved)
            }
        }
    }

    @ViewBuilder
    private func shelf(_ title: String, _ items: [DownloadItem]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    Button { watching = Watching(id: item.id) } label: {
                        HStack(spacing: 12) {
                            Poster(title: item.name)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.name).lineLimit(2)
                                Text(item.finished ? formatBytes(item.total) : "Downloading")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                }
            } header: {
                SectionHeading(title: title)
            }
            .listRowBackground(Brand.card)
        }
    }
}

/// A download chosen for watching.
struct Watching: Identifiable {
    let id: String
    var video: Int?
}

/// A tile with the first letter of the title, standing in for artwork.
struct Poster: View {
    let title: String

    var body: some View {
        Text(parseReleaseName(title).title.prefix(1).uppercased())
            .font(.title2.bold())
            .foregroundStyle(Brand.teal)
            .frame(width: 44, height: 60)
            .background(Brand.background, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}
