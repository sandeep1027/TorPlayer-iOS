import SwiftUI
import TorPlayerCore
import UIKit

struct DownloadsView: View {
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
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
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Nothing downloading yet. Choose Download on a search result, or add a magnet link.")
                            .foregroundStyle(.secondary)
                        Button("Add the free test film") {
                            downloads.notice = downloads.add(sample, name: "Big Buck Bunny")
                        }
                    }
                    .listRowBackground(Brand.card)
                }
                ForEach(downloads.items.filter { !downloads.leaving.contains($0.id) }) { item in
                    row(item)
                        .listRowBackground(Brand.card)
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
                .onMove { if downloads.leaving.isEmpty { downloads.move(from: $0, to: $1) } }
                DirectSection()
                Section {
                    Text("Keep TorPlayer open while downloading: iOS pauses apps in the background. Others in a swarm can see your IP address.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    if !downloads.notice.isEmpty {
                        Text(downloads.notice).font(.footnote)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Downloads")
            .safeAreaInset(edge: .bottom) {
                if !downloads.leaving.isEmpty {
                    HStack {
                        Text("Download removed")
                        Spacer()
                        Button("Undo") { downloads.undoRemoval() }
                            .font(.headline)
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

    @ViewBuilder
    private func row(_ item: DownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(item.name)
                    .font(.headline)
                    .lineLimit(2)
                Spacer()
                Button {
                    choosing = Watching(id: item.id)
                } label: {
                    Image(systemName: "checklist")
                        .accessibilityLabel("Choose files")
                }
                .buttonStyle(.borderless)
            }
            if item.finished {
                Text("Finished · \(formatBytes(item.total))")
                    .font(.footnote)
                    .foregroundStyle(Brand.teal)
                let videos = downloads.videos(of: item)
                HStack(spacing: 16) {
                    if !videos.isEmpty {
                        Button {
                            watching = Watching(id: item.id)
                        } label: {
                            Label("Play", systemImage: "play.fill")
                        }
                    }
                    // Other apps can take the file from here.
                    if videos.count == 1, let url = downloads.location(of: videos[0]) {
                        ShareLink(item: url) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                .buttonStyle(.bordered)
            } else {
                let now = downloads.status[item.id]
                ProgressView(value: now?.progress ?? 0)
                    .tint(Brand.teal)
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(now?.state ?? "Starting") · \(Int((now?.progress ?? 0) * 100))%")
                        Text(
                            "\(formatBytes(now?.downloaded)) of \(formatBytes(item.total)) · "
                                + "\(formatBytes(now?.rate))/s · \(now?.peers ?? 0) peers"
                        )
                        .foregroundStyle(.secondary)
                        if let error = now?.error, !error.isEmpty {
                            Text(error).foregroundStyle(.red)
                        }
                    }
                    .font(.footnote)
                    Spacer()
                    if !downloads.videos(of: item).isEmpty {
                        Button {
                            watching = Watching(id: item.id)
                        } label: {
                            Image(systemName: "play.tv")
                                .accessibilityLabel("Watch while downloading")
                        }
                        .buttonStyle(.bordered)
                        .tint(Brand.teal)
                    }
                    Button {
                        downloads.setPaused(item, !item.paused)
                    } label: {
                        Image(systemName: item.paused ? "play.fill" : "pause.fill")
                            .accessibilityLabel(item.paused ? "Resume" : "Pause")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// A video chosen for another device.
private struct SharedVideo: Identifiable {
    let id: String
    let video: VideoEntry
}
