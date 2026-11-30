import AVKit
import PhotosUI
import SwiftUI
import UIKit

/// A first test on a real iPhone: does the app install and run, and which of
/// your own video files can Apple's player open?
struct ContentView: View {
    @State private var pickingFile = false
    @State private var photo: PhotosPickerItem?
    @State private var player: AVPlayer?
    @State private var copy: URL?
    @State private var message = "No video chosen yet."

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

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
                    Text("Test app \(version). If you can read this, it was built, signed and installed.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                card {
                    SectionHeading(title: "Playback test")
                    Button {
                        message = "Opening Files…"
                        pickingFile = true
                    } label: {
                        Label("Choose from Files", systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.violet)

                    PhotosPicker(selection: $photo, matching: .videos) {
                        Label("Choose from Photos", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(Brand.teal)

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
        .sheet(isPresented: $pickingFile) {
            DocumentPicker(
                onPick: { url in
                    pickingFile = false
                    Task { await open(url) }
                },
                onCancel: {
                    pickingFile = false
                    message = "No file was chosen."
                }
            )
            .ignoresSafeArea()
        }
        .onChange(of: photo) { item in
            guard let item else { return }
            Task { await open(item) }
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Brand.card, in: RoundedRectangle(cornerRadius: 16))
    }

    @MainActor
    private func open(_ item: PhotosPickerItem) async {
        message = "Copying the video from Photos…"
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                message = "Photos did not hand over a video."
                return
            }
            await open(movie.url)
        } catch {
            message = "Could not read the video from Photos: \(error.localizedDescription)"
        }
        // So that choosing the same video again is noticed.
        photo = nil
    }

    /// [url] is a copy inside the app.
    @MainActor
    private func open(_ url: URL) async {
        player?.pause()
        player = nil
        // Keep only one copy, so that tests do not fill the phone.
        if let copy, copy != url {
            try? FileManager.default.removeItem(at: copy)
        }
        copy = url
        let name = url.lastPathComponent
        message = "Opening \(name)…"
        do {
            let asset = AVURLAsset(url: url)
            guard try await asset.load(.isPlayable) else {
                message = "Apple's player cannot play \(name)."
                return
            }
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            player?.play()
            message = "Playing \(name)."
        } catch {
            message = "Apple's player cannot open \(name): \(error.localizedDescription)"
        }
    }
}
