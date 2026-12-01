import SwiftUI
import TorPlayerCore

/// Watching one download: waits for the file list, offers the episodes if there
/// are several, and plays while downloading if need be.
struct WatchView: View {
    let id: String
    /// Goes straight to this video.
    var start: Int?
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
    @Environment(\.dismiss) private var dismiss
    @State private var playing: PlayingVideo?
    @State private var preparing = false
    @State private var started = false
    /// A file being handed to another app.
    @State private var handing: HandedFile?
    @AppStorage(SettingKey.player) private var player = ""
    /// The video being offered to another device.
    @State private var sharing: VideoEntry?

    private var item: DownloadItem? { downloads.item(id) }
    private var videos: [VideoEntry] { item.map { downloads.videos(of: $0) } ?? [] }

    var body: some View {
        Group {
            if let playing {
                PlayerScreen(video: playing) {
                    downloads.cleanUp(saved)
                    // Back to the list of episodes, if there is one.
                    if videos.count > 1 {
                        self.playing = nil
                    } else {
                        dismiss()
                    }
                }
                // A new player for each video.
                .id(playing.id)
            } else {
                NavigationStack {
                    chooser
                        .background(Brand.background.ignoresSafeArea())
                        .navigationTitle(item?.name ?? "Watch")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Close") { dismiss() } }
                }
            }
        }
        .themed()
        .onAppear {
            downloads.bringForward(id)
            startIfObvious()
        }
        .onChange(of: videos) { _ in startIfObvious() }
        .sheet(item: $handing) { file in
            ActivityView(url: file.url)
        }
        .sheet(item: $sharing) { video in
            ShareView(id: id, video: video).environmentObject(downloads)
        }
    }

    @ViewBuilder
    private var chooser: some View {
        if let item {
            if videos.count > 1, !preparing {
                List(videos) { video in
                    Button { play(video) } label: { row(video) }
                        .listRowBackground(Brand.card)
                        .contextMenu {
                            Button { sharing = video } label: {
                                Label("Play on another device", systemImage: "wifi")
                            }
                        }
                }
                .scrollContentBackground(.hidden)
            } else {
                VStack(spacing: 16) {
                    if item.videos != nil && videos.isEmpty || item.finished && videos.isEmpty {
                        Text("There is no video in this download.")
                    } else {
                        ProgressView()
                        Text(
                            LocalizedStringKey(
                                downloads.waitingFor
                                    ?? (videos.isEmpty ? "Finding the file list…" : "Getting ready…")
                            )
                        )
                        if let now = downloads.status[id] {
                            Text("\(now.state) · \(now.peers) peers · \(formatBytes(now.rate))/s")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !downloads.notice.isEmpty {
                        Text(downloads.notice)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            Text("This download has been removed.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ video: VideoEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(video.name)
                .lineLimit(2)
            HStack {
                Text(formatBytes(video.size))
                if let progress = saved.progress(id, video.index), progress.watched {
                    Label("Watched", systemImage: "checkmark")
                        .foregroundStyle(Brand.teal)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            if let progress = saved.progress(id, video.index), !progress.watched {
                ProgressView(value: progress.fraction)
                    .tint(Brand.teal)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func startIfObvious() {
        guard !started else { return }
        if let start, let video = videos.first(where: { $0.index == start }) {
            play(video)
        } else if videos.count == 1 {
            play(videos[0])
        }
    }

    /// The episode after [video] in this download.
    private func following(_ video: VideoEntry) -> VideoEntry? {
        guard let place = videos.firstIndex(of: video), place + 1 < videos.count else { return nil }
        return videos[place + 1]
    }

    private func play(_ video: VideoEntry) {
        guard !preparing else { return }
        started = true
        preparing = true
        downloads.notice = ""
        Task {
            if let address = await downloads.playbackAddress(id, video) {
                // Another app can only be given a file that is complete.
                if !player.isEmpty && !address.streaming {
                    handing = HandedFile(url: address.url)
                    preparing = false
                    return
                }
                let key = Saved.key(id, video.index)
                playing = PlayingVideo(
                    url: address.url,
                    title: video.name,
                    // VLC copes best with a file that is still arriving.
                    useVLC: address.streaming || !appleVideoTypes.contains(address.url.pathExtension.lowercased()),
                    streaming: address.streaming ? id : nil,
                    resumeAt: saved.progress[key]?.resumeAt ?? 0,
                    record: { seconds, length, final in
                        saved.record(key, seconds: seconds, length: length, final: final)
                    },
                    next: following(video).map { later -> () -> Void in { play(later) } }
                )
            }
            preparing = false
        }
    }
}

private struct HandedFile: Identifiable {
    let id = UUID()
    let url: URL
}
