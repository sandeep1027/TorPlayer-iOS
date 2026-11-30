import AVKit
import SwiftUI
import TorPlayerCore

struct TorrentView: View {
    @StateObject private var test = TorrentTest()
    @State private var player: AVPlayer?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeading(title: "Torrent engine test")
                Text(
                    "Downloads Big Buck Bunny, a free film by the Blender Foundation, about 276 MB. "
                        + "Use Wi-Fi and keep TorPlayer open. Others in the swarm can see your IP address."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                Text("libtorrent \(test.version)")
                    .font(.footnote.monospaced())

                if let now = test.snapshot {
                    Text(now.name.isEmpty ? "Waiting for the name…" : now.name)
                        .font(.headline)
                    ProgressView(value: now.progress)
                        .tint(Brand.teal)
                    Text("\(now.state) · \(Int(now.progress * 100))%")
                    Text("\(formatBytes(now.downloaded)) of \(formatBytes(now.total))")
                    Text("\(formatBytes(now.rate))/s · \(now.peers) peers · \(now.seeds) seeds")
                        .foregroundStyle(.secondary)
                    if !now.error.isEmpty {
                        Text(now.error).foregroundStyle(.red)
                    }
                }

                if !test.running {
                    Button("Download test video") { test.start() }
                        .buttonStyle(.borderedProminent)
                }
                if let video = test.video {
                    Button("Play it") {
                        player = AVPlayer(url: video)
                        player?.play()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.teal)
                }
                if let player {
                    VideoPlayer(player: player)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if test.running {
                    Button("Remove and delete files", role: .destructive) {
                        player?.pause()
                        player = nil
                        test.remove()
                    }
                }
                if !test.message.isEmpty {
                    Text(test.message).font(.footnote)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Brand.background.ignoresSafeArea())
        .onAppear { test.resumeIfStarted() }
    }
}
