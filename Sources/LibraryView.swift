import SwiftUI
import TorPlayerCore

private enum LibrarySort: String, CaseIterable {
    case recent = "Recently added"
    case name = "Name"
    case size = "Size"
}

/// Finished downloads that hold a video, grouped by show.
struct LibraryView: View {
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
    @State private var query = ""
    @State private var sort = LibrarySort.recent
    @State private var favouritesOnly = false
    @State private var watching: Watching?
    @State private var removing: DownloadItem?
    @State private var openingFile = false
    @AppStorage(SettingKey.libraryGrid) private var grid = false
    @Environment(\.horizontalSizeClass) private var width

    private var entries: [DownloadItem] {
        var found = downloads.recent.filter { $0.finished && !downloads.videos(of: $0).isEmpty }
        let wanted = query.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty { found = found.filter { $0.name.localizedCaseInsensitiveContains(wanted) } }
        if favouritesOnly { found = found.filter { saved.isFavourite($0.id) } }
        switch sort {
        case .recent: return found
        case .name: return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: return found.sorted { $0.total > $1.total }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                let found = entries
                if found.isEmpty {
                    Text(
                        query.isEmpty && !favouritesOnly
                            ? "Finished videos appear here." : "Nothing matches."
                    )
                    .foregroundStyle(.secondary)
                    .listRowBackground(Brand.card)
                }
                if grid && !found.isEmpty {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: width == .regular ? 140 : 100), spacing: 12)],
                        spacing: 16
                    ) {
                        ForEach(found) { tile($0) }
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(grid ? [] : shelves(found) { $0.name }) { shelf in
                    if shelf.series && shelf.items.count > 1 {
                        DisclosureGroup {
                            ForEach(shelf.items) { row($0) }
                        } label: {
                            HStack(spacing: 12) {
                                Poster(title: shelf.title)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(shelf.title)
                                    Text("\(shelf.items.count) downloads")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .listRowBackground(Brand.card)
                    } else {
                        ForEach(shelf.items) { row($0) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Library")
            .searchable(text: $query, prompt: "Search the library")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { openingFile = true } label: {
                        Label("Open a video file", systemImage: "folder")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Toggle("Poster grid", isOn: $grid)
                        Toggle("Favourites only", isOn: $favouritesOnly)
                        Picker("Sort by", selection: $sort) {
                            ForEach(LibrarySort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Label("Sort and filter", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .sheet(isPresented: $openingFile) { OpenFileView() }
            .fullScreenCover(item: $watching) { target in
                WatchView(id: target.id, start: target.video)
                    .environmentObject(downloads)
                    .environmentObject(saved)
            }
            .confirmationDialog(
                removing?.name ?? "",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible,
                presenting: removing
            ) { item in
                Button("Remove and delete files", role: .destructive) {
                    downloads.remove(item, deleteFiles: true)
                    saved.forget(item.id)
                }
            }
        }
    }

    private func tile(_ item: DownloadItem) -> some View {
        let videos = downloads.videos(of: item)
        return Button {
            watching = Watching(id: item.id)
        } label: {
            VStack(spacing: 6) {
                Poster(title: item.name, width: width == .regular ? 130 : 100)
                Text(item.name)
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if videos.count == 1, let progress = saved.progress(item.id, videos[0].index) {
                    ProgressView(value: progress.fraction).tint(Brand.teal)
                }
            }
        }
        // Each tile is its own button, although they share a row.
        .buttonStyle(.borderless)
        .tint(.primary)
        .contextMenu {
            Button { saved.toggleFavourite(item.id) } label: {
                Label(saved.isFavourite(item.id) ? "Remove favourite" : "Favourite", systemImage: "star")
            }
            Button { downloads.export(item) } label: {
                Label("Export to folder", systemImage: "folder.badge.plus")
            }
            Button(role: .destructive) { removing = item } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    private func row(_ item: DownloadItem) -> some View {
        let videos = downloads.videos(of: item)
        let seen = videos.filter { saved.progress(item.id, $0.index)?.watched == true }.count
        let allSeen = !videos.isEmpty && seen == videos.count
        return Button {
            watching = Watching(id: item.id)
        } label: {
            HStack(spacing: 12) {
                Poster(title: item.name)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).lineLimit(2)
                    HStack(spacing: 6) {
                        if saved.isFavourite(item.id) {
                            Image(systemName: "star.fill")
                                .foregroundStyle(Brand.violet)
                                .accessibilityLabel("Favourite")
                        }
                        Text(formatBytes(item.total))
                        if videos.count > 1 {
                            Text("· \(seen) of \(videos.count) watched")
                        } else if allSeen {
                            Text("· Watched").foregroundStyle(Brand.teal)
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    if videos.count == 1, let progress = saved.progress(item.id, videos[0].index),
                       !progress.watched {
                        ProgressView(value: progress.fraction).tint(Brand.teal)
                    }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Brand.card)
        .contextMenu {
            Button {
                saved.toggleFavourite(item.id)
            } label: {
                Label(saved.isFavourite(item.id) ? "Remove favourite" : "Favourite", systemImage: "star")
            }
            Button {
                saved.mark(item.id, videos: videos, watched: !allSeen)
            } label: {
                Label(allSeen ? "Mark unwatched" : "Mark watched", systemImage: "checkmark")
            }
            if videos.count == 1, let url = downloads.location(of: videos[0]) {
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            }
            Button(role: .destructive) {
                removing = item
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                saved.toggleFavourite(item.id)
            } label: {
                Label("Favourite", systemImage: "star")
            }
            .tint(Brand.violet)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Remove", role: .destructive) { removing = item }
        }
    }
}
