import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

/// A first test on a real iPhone: does the app install and run, and which of
/// your own video files can Apple's player open?
struct PlayerTestView: View {
    @State private var pickingFile = false
    @State private var photo: PhotosPickerItem?
    @State private var chosen: ChosenVideo?
    @State private var playing: ChosenVideo?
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
                    Text("Version \(version). MP4 and MOV open in Apple's player, MKV and others in VLC's.")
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

                    if let chosen {
                        Button {
                            playing = chosen
                        } label: {
                            Label("Play again", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(Brand.violet)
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
        .fullScreenCover(item: $playing) { video in
            PlayerScreen(url: video.url, useVLC: video.useVLC)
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
        chosen = nil
        // Keep only one copy, so that tests do not fill the phone.
        if let copy, copy != url {
            try? FileManager.default.removeItem(at: copy)
        }
        copy = url
        let name = url.lastPathComponent
        message = "Opening \(name)…"
        // Ask Apple's player first; VLC takes whatever it turns down.
        var apple = false
        if VideoFile.opensInApplePlayer(url) {
            apple = (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false
        }
        let video = ChosenVideo(url: url, useVLC: !apple)
        chosen = video
        playing = video
        message = "\(name) in \(apple ? "Apple's" : "VLC's") player."
    }
}

private struct ChosenVideo: Identifiable {
    let id = UUID()
    let url: URL
    let useVLC: Bool
}
