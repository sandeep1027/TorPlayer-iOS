import AVKit
import SwiftUI
import TorPlayerCore
import UIKit

struct DownloadsView: View {
    @EnvironmentObject private var downloads: Downloads
    @State private var adding = false
    @State private var link = ""
    @State private var removing: DownloadItem?
    @State private var playing: DownloadItem?

    /// A film made to be shared, for trying the app out.
    private let sample = "dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c"

    var body: some View {
        NavigationStack {
            List {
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
                ForEach(downloads.items) { item in
                    row(item)
                        .listRowBackground(Brand.card)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Remove", role: .destructive) { removing = item }
                        }
                }
                Section {
                    Text(
                        "Keep TorPlayer open while downloading: iOS pauses apps in the background. "
                            + "Others in a swarm can see your IP address."
                    )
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
            .toolbar {
                Button {
                    let copied = UIPasteboard.general.string ?? ""
                    link = copied.lowercased().hasPrefix("magnet:") ? copied : ""
                    adding = true
                } label: {
                    Label("Add magnet link", systemImage: "plus")
                }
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
                }
                Button("Remove, keep files") { downloads.remove(item, deleteFiles: false) }
            }
            .sheet(item: $playing) { item in
                if let url = downloads.location(of: item) {
                    VideoSheet(url: url)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: DownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.name)
                .font(.headline)
                .lineLimit(2)
            if item.finished {
                Text("Finished · \(formatBytes(item.total))")
                    .font(.footnote)
                    .foregroundStyle(Brand.teal)
                if let url = downloads.location(of: item) {
                    HStack(spacing: 16) {
                        if ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) {
                            Button {
                                playing = item
                            } label: {
                                Label("Play", systemImage: "play.fill")
                            }
                        }
                        // Other players, such as for MKV, can take the file from here.
                        ShareLink(item: url) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                    .buttonStyle(.bordered)
                } else {
                    Text("The file is no longer there.").font(.footnote)
                }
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

private struct VideoSheet: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .ignoresSafeArea()
            .background(Color.black)
            .onAppear {
                player = AVPlayer(url: url)
                player?.play()
            }
            .onDisappear { player?.pause() }
    }
}
