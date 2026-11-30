import AVKit
import MobileVLCKit
import SwiftUI
import TorPlayerCore
import UIKit

/// While a film plays, the screen must not switch itself off.
@MainActor
enum ScreenAwake {
    static var watching = false {
        didSet { UIApplication.shared.isIdleTimerDisabled = watching }
    }
}

/// A video to play, and what to do while playing it.
struct PlayingVideo: Identifiable {
    let id = UUID()
    let url: URL
    var title: String
    var useVLC: Bool
    /// The download it comes from, while that is still arriving.
    var streaming: String?
    var resumeAt = 0.0
    /// Told the position and length in seconds; the last call is marked final.
    var record: (Double, Double, Bool) -> Void = { _, _, _ in }
}

/// A video over the whole screen, in whichever player can open it.
struct PlayerScreen: View {
    let video: PlayingVideo
    let close: () -> Void

    var body: some View {
        Group {
            if video.useVLC {
                VLCPlayerView(video: video, close: close)
            } else {
                ApplePlayerView(video: video, close: close)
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
    let video: PlayingVideo
    let close: () -> Void
    @State private var player: AVPlayer?
    @State private var observer: Any?

    var body: some View {
        // The button sits above the player so that it does not cover its controls.
        VStack(alignment: .leading, spacing: 0) {
            CloseButton(close: close)
                .padding(.horizontal, 12)
            VideoPlayer(player: player)
        }
        .foregroundStyle(.white)
        .onAppear { start() }
        .onDisappear { stop() }
    }

    private func start() {
        let made = AVPlayer(url: video.url)
        if video.resumeAt > 0 {
            made.seek(to: CMTime(seconds: video.resumeAt, preferredTimescale: 600))
        }
        let record = video.record
        observer = made.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1, preferredTimescale: 1), queue: .main
        ) { [weak made] time in
            guard let length = made?.currentItem?.duration.seconds, length.isFinite else { return }
            record(time.seconds, length, false)
        }
        player = made
        made.play()
    }

    private func stop() {
        guard let player else { return }
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        if let length = player.currentItem?.duration.seconds, length.isFinite {
            video.record(player.currentTime().seconds, length, true)
        }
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
    /// The picture has stood still although nobody paused it.
    @Published private(set) var waiting = true
    @Published private(set) var seconds = 0.0
    @Published private(set) var length = 0.0
    @Published private(set) var audio: [Track] = []
    @Published private(set) var subtitles: [Track] = []
    @Published private(set) var chosenAudio: Int32 = -1
    @Published private(set) var chosenSubtitle: Int32 = -1
    @Published private(set) var rate: Float = 1
    private var watching: Task<Void, Never>?
    private var record: (Double, Double, Bool) -> Void = { _, _, _ in }
    private var moved = Date()
    private var pausedByHand = false

    func start(_ video: PlayingVideo, in view: UIView) {
        guard watching == nil else { return }
        record = video.record
        player.drawable = view
        let media = VLCMedia(url: video.url)
        if video.resumeAt > 0 { media.addOption(":start-time=\(Int(video.resumeAt))") }
        if video.streaming != nil {
            media.addOption(":network-caching=3000")
            media.addOption(":http-reconnect")
        }
        player.media = media
        player.play()
        watching = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    func stop() {
        guard watching != nil else { return }
        record(seconds, length, true)
        watching?.cancel()
        watching = nil
        player.stop()
        player.drawable = nil
    }

    func toggle() {
        if player.isPlaying {
            pausedByHand = true
            player.pause()
        } else {
            pausedByHand = false
            moved = Date()
            // A film that reached its end has to start over.
            if player.state == .ended { player.stop() }
            player.play()
        }
    }

    func pause() {
        if player.isPlaying {
            pausedByHand = true
            player.pause()
        }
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

    func addSubtitle(_ file: URL) {
        _ = player.addPlaybackSlave(file, type: .subtitle, enforce: true)
    }

    func setRate(_ value: Float) {
        player.rate = value
        rate = value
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
        length = max(Double(total?.intValue ?? 0) / 1000, length)
        let position = Double(now?.intValue ?? 0) / 1000
        // The time goes back to zero at the end.
        if player.state == .ended {
            record(length, length, false)
        } else if position > 0 {
            if position != seconds { moved = Date() }
            seconds = position
            record(position, length, false)
        }
        waiting = !pausedByHand && player.state != .ended && player.state != .error
            && Date().timeIntervalSince(moved) > 1.5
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
    let video: PlayingVideo

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        model.start(video, in: view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// How the download behind a stream is getting on.
private struct StreamNote: View {
    @EnvironmentObject private var downloads: Downloads
    let id: String

    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
                .tint(.white)
            if let now = downloads.status[id] {
                Text("\(now.state) · \(Int(now.progress * 100))%")
                Text("\(formatBytes(now.rate))/s · \(now.peers) peers")
                    .font(.footnote)
            } else {
                Text("Loading…")
            }
        }
        .padding(16)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
        .allowsHitTesting(false)
    }
}

private struct VLCPlayerView: View {
    let video: PlayingVideo
    let close: () -> Void
    @StateObject private var model = VLCModel()
    @Environment(\.scenePhase) private var phase
    @State private var controls = true
    /// Where the finger is while the slider is being dragged.
    @State private var dragging: Double?
    @State private var searchingSubtitles = false
    @State private var pickingSubtitle = false

    var body: some View {
        ZStack {
            VLCSurface(model: model, video: video)
                .ignoresSafeArea()
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { controls.toggle() }
            if model.failed {
                Text("This file cannot be played.")
                    .padding()
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            } else if let id = video.streaming, model.waiting {
                StreamNote(id: id)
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
        .sheet(isPresented: $searchingSubtitles) {
            SubtitleSearchView(title: video.title) { model.addSubtitle($0) }
        }
        .sheet(isPresented: $pickingSubtitle) {
            DocumentPicker(
                onPick: { url in
                    pickingSubtitle = false
                    model.addSubtitle(url)
                },
                onCancel: { pickingSubtitle = false }
            )
            .ignoresSafeArea()
        }
    }

    private var top: some View {
        HStack(spacing: 12) {
            CloseButton(close: close)
            Text(video.title)
                .font(.footnote)
                .lineLimit(1)
                .shadow(color: .black, radius: 2)
            Spacer()
            if model.audio.count > 2 {
                trackMenu("Audio", "waveform", model.audio, model.chosenAudio, model.chooseAudio)
            }
            speedMenu
            subtitleMenu
        }
    }

    private var speedMenu: some View {
        Menu {
            ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { speed in
                Button {
                    model.setRate(speed)
                } label: {
                    if speed == model.rate {
                        Label("\(speed.formatted())x", systemImage: "checkmark")
                    } else {
                        Text("\(speed.formatted())x")
                    }
                }
            }
        } label: {
            menuIcon("speedometer")
        }
        .accessibilityLabel("Speed")
    }

    private var subtitleMenu: some View {
        Menu {
            ForEach(model.subtitles) { track in
                Button {
                    model.chooseSubtitle(track.id)
                } label: {
                    if track.id == model.chosenSubtitle {
                        Label(track.name, systemImage: "checkmark")
                    } else {
                        Text(track.name)
                    }
                }
            }
            Button {
                model.pause()
                searchingSubtitles = true
            } label: {
                Label("Search online", systemImage: "magnifyingglass")
            }
            Button {
                model.pause()
                pickingSubtitle = true
            } label: {
                Label("Open subtitle file", systemImage: "folder")
            }
        } label: {
            menuIcon("captions.bubble")
        }
        .accessibilityLabel("Subtitles")
    }

    private func menuIcon(_ name: String) -> some View {
        Image(systemName: name)
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.6), in: Circle())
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
