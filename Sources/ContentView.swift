import AVKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A first test on a real iPhone: does the app install and run, and which of
/// your own video files can Apple's player open?
struct ContentView: View {
    @State private var picking = false
    @State private var player: AVPlayer?
    @State private var copy: URL?
    @State private var message = "No video chosen yet."

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    LogoMark()
                    (Text("Tor") + Text("Player").foregroundColor(Brand.violet))
                        .font(.title.bold())
                }

                card {
                    SectionHeading(title: "This device")
                    Text("\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                    Text("If you can read this, the app was built, signed and installed.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                card {
                    SectionHeading(title: "Playback test")
                    Button {
                        picking = true
                    } label: {
                        Label("Choose a video", systemImage: "play.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.violet)

                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if let player {
                        VideoPlayer(player: player)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .padding(20)
        }
        .background(Brand.background.ignoresSafeArea())
        // Any file may be picked, so that formats like MKV can be tried too.
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                Task { await open(url) }
            case .failure(let error):
                message = "Could not pick a file: \(error.localizedDescription)"
            }
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Brand.card, in: RoundedRectangle(cornerRadius: 16))
    }

    @MainActor
    private func open(_ url: URL) async {
        player?.pause()
        player = nil
        message = "Opening \(url.lastPathComponent)…"
        do {
            let local = try copyIntoApp(url)
            let asset = AVURLAsset(url: local)
            guard try await asset.load(.isPlayable) else {
                message = "Apple's player cannot play \(url.lastPathComponent)."
                return
            }
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            player?.play()
            message = "Playing \(url.lastPathComponent)."
        } catch {
            message = "Apple's player cannot open \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// Files picked elsewhere can only be read for a moment, so keep one copy.
    private func copyIntoApp(_ url: URL) throws -> URL {
        let allowed = url.startAccessingSecurityScopedResource()
        defer {
            if allowed { url.stopAccessingSecurityScopedResource() }
        }
        if let copy {
            try? FileManager.default.removeItem(at: copy)
        }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: url, to: target)
        copy = target
        return target
    }
}
