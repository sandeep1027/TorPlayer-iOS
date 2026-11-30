import AVKit
import MobileVLCKit
import SwiftUI
import UIKit

/// While a film plays, the screen must not switch itself off.
@MainActor
enum ScreenAwake {
    static var watching = false {
        didSet { UIApplication.shared.isIdleTimerDisabled = watching }
    }
}

enum VideoFile {
    /// Files that Apple's player opens. It brings AirPlay and picture in picture.
    private static let apple: Set<String> = ["mp4", "mov", "m4v"]
    /// Files that need VLC's player.
    private static let other: Set<String> = [
        "mkv", "avi", "webm", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg", "ogv", "ogm", "3gp", "vob",
    ]

    static func isVideo(_ url: URL) -> Bool {
        let type = url.pathExtension.lowercased()
        return apple.contains(type) || other.contains(type)
    }

    static func opensInApplePlayer(_ url: URL) -> Bool {
        apple.contains(url.pathExtension.lowercased())
    }
}

/// A video over the whole screen, in whichever player can open it.
struct PlayerScreen: View {
    let url: URL
    /// Set when Apple's player has already turned the file down.
    var useVLC = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if !useVLC && VideoFile.opensInApplePlayer(url) {
                ApplePlayerView(url: url, close: { dismiss() })
            } else {
                VLCPlayerView(url: url, close: { dismiss() })
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            // Films have sound even when the ringer switch is off.
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            ScreenAwake.watching = true
        }
        .onDisappear {
            ScreenAwake.watching = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

private struct CloseButton: View {
    let close: () -> Void

    var body: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.headline)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.6), in: Circle())
        }
        .accessibilityLabel("Close player")
    }
}

private struct ApplePlayerView: View {
    let url: URL
    let close: () -> Void
    @State private var player: AVPlayer?

    var body: some View {
        // The button sits above the player so that it does not cover its controls.
        VStack(alignment: .leading, spacing: 0) {
            CloseButton(close: close)
                .padding(.horizontal, 12)
            VideoPlayer(player: player)
        }
        .foregroundStyle(.white)
        .onAppear {
            player = AVPlayer(url: url)
            player?.play()
        }
        .onDisappear { player?.pause() }
    }
}

/// A subtitle or audio track.
struct Track: Identifiable, Equatable {
    let id: Int32
    let name: String
}

@MainActor
final class VLCModel: ObservableObject {
    let player = VLCMediaPlayer()
    @Published private(set) var playing = false
    @Published private(set) var failed = false
    @Published private(set) var seconds = 0.0
    @Published private(set) var length = 0.0
    @Published private(set) var audio: [Track] = []
    @Published private(set) var subtitles: [Track] = []
    @Published private(set) var chosenAudio: Int32 = -1
    @Published private(set) var chosenSubtitle: Int32 = -1
    private var watching: Task<Void, Never>?

    func start(_ url: URL, in view: UIView) {
        guard watching == nil else { return }
        player.drawable = view
        player.media = VLCMedia(url: url)
        player.play()
        watching = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    func stop() {
        watching?.cancel()
        watching = nil
        player.stop()
        player.drawable = nil
    }

    func toggle() {
        if player.isPlaying {
            player.pause()
        } else {
            // A film that reached its end has to start over.
            if player.state == .ended { player.stop() }
            player.play()
        }
    }

    func pause() {
        if player.isPlaying { player.pause() }
    }

    func skip(_ by: Int32) {
        if by < 0 {
            player.jumpBackward(-by)
        } else {
            player.jumpForward(by)
        }
    }

    func seek(to time: Double) {
        guard length > 0 else { return }
        player.position = Float(min(max(time / length, 0), 0.999))
        seconds = time
    }

    func chooseAudio(_ id: Int32) {
        player.currentAudioTrackIndex = id
        chosenAudio = id
    }

    func chooseSubtitle(_ id: Int32) {
        player.currentVideoSubTitleIndex = id
        chosenSubtitle = id
    }

    private func refresh() {
        playing = player.isPlaying
        failed = player.state == .error
        let now: VLCTime? = player.time
        let total: VLCTime? = player.media?.length
        seconds = Double(now?.intValue ?? 0) / 1000
        length = Double(total?.intValue ?? 0) / 1000
        audio = tracks(player.audioTrackIndexes, player.audioTrackNames)
        subtitles = tracks(player.videoSubTitlesIndexes, player.videoSubTitlesNames)
        chosenAudio = player.currentAudioTrackIndex
        chosenSubtitle = player.currentVideoSubTitleIndex
    }

    private func tracks(_ ids: [Any], _ names: [Any]) -> [Track] {
        zip(ids, names).compactMap { id, name in
            guard let id = id as? NSNumber, let name = name as? String else { return nil }
            return Track(id: id.int32Value, name: name)
        }
    }
}

/// The view VLC draws the picture into.
private struct VLCSurface: UIViewRepresentable {
    let model: VLCModel
    let url: URL

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        model.start(url, in: view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

private struct VLCPlayerView: View {
    let url: URL
    let close: () -> Void
    @StateObject private var model = VLCModel()
    @Environment(\.scenePhase) private var phase
    @State private var controls = true
    /// Where the finger is while the slider is being dragged.
    @State private var dragging: Double?

    var body: some View {
        ZStack {
            VLCSurface(model: model, url: url)
                .ignoresSafeArea()
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { controls.toggle() }
            if model.failed {
                Text("This file cannot be played.")
                    .padding()
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            }
            if controls || model.failed {
                VStack {
                    top
                    Spacer()
                    bottom
                }
                .padding(12)
            }
        }
        .foregroundStyle(.white)
        .onChange(of: phase) { now in
            if now != .active { model.pause() }
        }
        .onDisappear { model.stop() }
    }

    private var top: some View {
        HStack(spacing: 12) {
            CloseButton(close: close)
            Text(url.lastPathComponent)
                .font(.footnote)
                .lineLimit(1)
                .shadow(color: .black, radius: 2)
            Spacer()
            if model.audio.count > 2 {
                trackMenu("Audio", "waveform", model.audio, model.chosenAudio, model.chooseAudio)
            }
            if !model.subtitles.isEmpty {
                trackMenu("Subtitles", "captions.bubble", model.subtitles, model.chosenSubtitle, model.chooseSubtitle)
            }
        }
    }

    private var bottom: some View {
        VStack(spacing: 8) {
            HStack(spacing: 40) {
                control("gobackward.10", "Back 10 seconds") { model.skip(-10) }
                control(model.playing ? "pause.fill" : "play.fill", model.playing ? "Pause" : "Play") {
                    model.toggle()
                }
                control("goforward.10", "Forward 10 seconds") { model.skip(10) }
            }
            HStack(spacing: 8) {
                Text(clock(dragging ?? model.seconds))
                Slider(
                    value: Binding(
                        get: { min(dragging ?? model.seconds, max(model.length, 1)) },
                        set: { dragging = $0 }
                    ),
                    in: 0...max(model.length, 1),
                    onEditingChanged: { editing in
                        if !editing, let target = dragging {
                            model.seek(to: target)
                            dragging = nil
                        }
                    }
                )
                .tint(Brand.violet)
                .disabled(model.length <= 0)
                Text(clock(model.length))
            }
            .font(.footnote.monospacedDigit())
        }
        .padding(12)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title)
                .frame(width: 52, height: 44)
        }
        .accessibilityLabel(label)
    }

    private func trackMenu(
        _ title: String, _ icon: String, _ tracks: [Track], _ chosen: Int32, _ choose: @escaping (Int32) -> Void
    ) -> some View {
        Menu {
            ForEach(tracks) { track in
                Button {
                    choose(track.id)
                } label: {
                    if track.id == chosen {
                        Label(track.name, systemImage: "checkmark")
                    } else {
                        Text(track.name)
                    }
                }
            }
        } label: {
            Image(systemName: icon)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.6), in: Circle())
        }
        .accessibilityLabel(title)
    }

    private func clock(_ time: Double) -> String {
        let whole = Int(max(time, 0))
        let minutes = String(format: "%02d:%02d", whole / 60 % 60, whole % 60)
        return whole >= 3600 ? "\(whole / 3600):\(minutes)" : minutes
    }
}
