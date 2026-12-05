import SwiftUI
import TorPlayerCore
import UIKit

private enum Showing: CaseIterable {
    case all, active, finished

    var label: String {
        switch self {
        case .all: return "All"
        case .active: return "Active"
        case .finished: return "Finished"
        }
    }
}

struct DownloadsView: View {
    let goSearch: () -> Void
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
    @State private var showing = Showing.all
    @State private var adding = false
    @State private var link = ""
    @State private var removing: DownloadItem?
    @State private var watching: Watching?
    @State private var pickingFile = false
    @State private var selection: Set<String> = []
    @State private var removingSelected = false
    @State private var inspecting: Watching?
    @State private var offering: SharedVideo?
    /// The download whose files are being chosen.
    @State private var choosing: Watching?

    /// A film made to be shared, for trying the app out.
    private let sample = "dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c"

    var body: some View {
        NavigationStack {
            List(selection: $selection) {
                if downloads.items.isEmpty {
                    EmptyState(
                        title: "No downloads yet",
                        message: "Search for a film or show, or paste a magnet link to start."
                    ) {
                        Button { goSearch() } label: {
                            Chip(text: "Search", icon: "magnifyingglass", filled: true, large: true)
                        }
                        Button {
                            downloads.notice = downloads.add(sample, name: "Big Buck Bunny")
                        } label: {
                            Chip(text: "Try the free test film", icon: "film", large: true)
                        }
                    }
                    .buttonStyle(.plain)
                    .plainRow()
                } else {
                    HStack(spacing: Space.s) {
                        ForEach(Showing.allCases, id: \.self) { choice in
                            Button { showing = choice } label: {
                                Chip(
                                    text: LocalizedStringKey(choice.label),
                                    filled: showing == choice
                                )
                            }
                            .buttonStyle(.borderless)
                            .accessibilityAddTraits(showing == choice ? [.isSelected] : [])
                        }
                    }
                    .plainRow()
                }
                ForEach(shown) { item in
                    row(item)
                        .cardRow()
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Delete files", role: .destructive) {
                                downloads.removeSoon(item, deleteFiles: true, saved: saved)
                            }
                            Button("Remove") {
                                downloads.removeSoon(item, deleteFiles: false, saved: saved)
                            }
                            .tint(.orange)
                        }
                        .swipeActions(edge: .leading) {
                            if !item.finished {
                                Button(item.paused ? "Resume" : "Pause") {
                                    downloads.setPaused(item, !item.paused)
                                }
                                .tint(Brand.violet)
                            }
                        }
                        .contextMenu {
                            Button { choosing = Watching(id: item.id) } label: {
                                Label("Choose files", systemImage: "checklist")
                            }
                            Button { inspecting = Watching(id: item.id) } label: {
                                Label("Details", systemImage: "info.circle")
                            }
                            if let video = downloads.videos(of: item).first, downloads.videos(of: item).count == 1 {
                                Button { offering = SharedVideo(id: item.id, video: video) } label: {
                                    Label("Play on another device", systemImage: "wifi")
                                }
                            }
                            if item.finished {
                                Button { downloads.export(item) } label: {
                                    Label("Export to folder", systemImage: "folder.badge.plus")
                                }
                            }
                            Button(role: .destructive) { removing = item } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                }
                // The queue can only be reordered when all of it is on screen.
                .onMove { from, to in
                    if downloads.leaving.isEmpty && showing == .all { downloads.move(from: from, to: to) }
                }
                DirectSection()
                Section {
                    Text("Keep TorPlayer open while downloading: iOS pauses apps in the background. Others in a swarm can see your IP address.")
                    .font(.meta)
                    .foregroundStyle(.secondary)
                    if !downloads.notice.isEmpty {
                        Text(downloads.notice).font(.meta)
                    }
                }
                .plainRow()
            }
            .cardList()
            .navigationTitle("Downloads")
            .safeAreaInset(edge: .bottom) {
                if !downloads.leaving.isEmpty {
                    HStack {
                        Text("Download removed")
                        Spacer()
                        Button("Undo") { downloads.undoRemoval() }
                            .font(.cardTitle)
                    }
                    .padding(14)
                    .background(Brand.card, in: RoundedRectangle(cornerRadius: 14))
                    .shadow(radius: 6)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if downloads.items.count > 1 { EditButton() }
                }
                ToolbarItem(placement: .navigationBarTrailing) { addMenu }
                ToolbarItemGroup(placement: .bottomBar) {
                    if !selection.isEmpty {
                        Button("Pause") { setPaused(true) }
                        Button("Resume") { setPaused(false) }
                        Spacer()
                        Button("Remove", role: .destructive) { removingSelected = true }
                    }
                }
            }
            .confirmationDialog(
                "Remove the selected downloads?", isPresented: $removingSelected, titleVisibility: .visible
            ) {
                Button("Remove and delete files", role: .destructive) { removeSelected(deleteFiles: true) }
                Button("Remove, keep files") { removeSelected(deleteFiles: false) }
            }
            .sheet(item: $inspecting) { target in
                DetailsView(id: target.id).environmentObject(downloads)
            }
            .sheet(item: $offering) { target in
                ShareView(id: target.id, video: target.video).environmentObject(downloads)
            }
            .sheet(item: $choosing) { target in
                FilesView(id: target.id).environmentObject(downloads)
            }
            .sheet(isPresented: $pickingFile) {
                DocumentPicker(
                    onPick: { url in
                        pickingFile = false
                        downloads.notice = downloads.addFile(url).message
                        // The picker handed over a copy, which has served its purpose.
                        try? FileManager.default.removeItem(at: url)
                    },
                    onCancel: { pickingFile = false }
                )
                .ignoresSafeArea()
            }
            .alert("Add magnet link", isPresented: $adding) {
                TextField("magnet:?xt=…", text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Add") { downloads.notice = downloads.add(link) }
                Button("Cancel", role: .cancel) {}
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
                Button("Remove, keep files") {
                    downloads.remove(item, deleteFiles: false)
                    saved.forget(item.id)
                }
            }
            .fullScreenCover(item: $watching) { target in
                WatchView(id: target.id)
                    .environmentObject(downloads)
                    .environmentObject(saved)
            }
        }
    }

    private var shown: [DownloadItem] {
        downloads.items.filter { item in
            !downloads.leaving.contains(item.id)
                && (showing == .all || item.finished == (showing == .finished))
        }
    }

    private func setPaused(_ paused: Bool) {
        for item in downloads.items where selection.contains(item.id) {
            downloads.setPaused(item, paused)
        }
    }

    private func removeSelected(deleteFiles: Bool) {
        for item in downloads.items where selection.contains(item.id) {
            downloads.remove(item, deleteFiles: deleteFiles)
            saved.forget(item.id)
        }
        selection = []
    }

    private var addMenu: some View {
        Menu {
            Button {
                let copied = UIPasteboard.general.string ?? ""
                link = copied.lowercased().hasPrefix("magnet:") ? copied : ""
                adding = true
            } label: {
                Label("Add magnet link", systemImage: "link")
            }
            Button {
                pickingFile = true
            } label: {
                Label("Open torrent file", systemImage: "doc")
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
    }

    private func row(_ item: DownloadItem) -> some View {
        let now = downloads.status[item.id]
        let videos = downloads.videos(of: item)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ProgressRing(value: now?.progress ?? 0, done: item.finished)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.cardTitle)
                        .lineLimit(2)
                    if item.finished {
                        Text("\(NSLocalizedString("Finished", comment: "")) · \(formatBytes(item.total))")
                            .font(.meta)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(now?.state ?? "Starting") · \(formatBytes(now?.rate))/s · \(now?.peers ?? 0) peers")
                            .font(.meta)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if item.finished {
                    if !videos.isEmpty {
                        RoundButton(icon: "play.fill", label: "Play", filled: true) {
                            watching = Watching(id: item.id)
                        }
                    }
                } else {
                    RoundButton(
                        icon: item.paused ? "play.fill" : "pause.fill",
                        label: item.paused ? "Resume" : "Pause"
                    ) {
                        downloads.setPaused(item, !item.paused)
                    }
                }
            }
            if let error = now?.error, !error.isEmpty, !item.finished {
                Text(error).font(.meta).foregroundStyle(.red)
            }
            HStack(spacing: 8) {
                if !item.finished && !videos.isEmpty {
                    Button { watching = Watching(id: item.id) } label: {
                        Chip(text: "Watch now", icon: "play.tv", filled: true)
                    }
                }
                Button { choosing = Watching(id: item.id) } label: {
                    Chip(text: "Files", icon: "checklist")
                }
                // Other apps can take the file from here.
                if item.finished, videos.count == 1, let url = downloads.location(of: videos[0]) {
                    ShareLink(item: url) {
                        Chip(text: "Share", icon: "square.and.arrow.up")
                    }
                }
                Spacer(minLength: 0)
                if !item.finished && item.total > 0 {
                    Text("\(formatBytes(now?.downloaded)) / \(formatBytes(item.total))")
                        .font(.meta.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.borderless)
        }
    }
}

/// A video chosen for another device.
private struct SharedVideo: Identifiable {
    let id: String
    let video: VideoEntry
}
