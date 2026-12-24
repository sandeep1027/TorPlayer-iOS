import AVKit
import MediaPlayer
import MobileVLCKit
import SwiftUI
import TorPlayerCore
import UIKit

/// While a film plays or is shared, the screen must not switch itself off.
@MainActor
enum ScreenAwake {
    /// Players on screen. The next episode's can appear before the last one goes.
    static var players = 0 {
        didSet { apply() }
    }
    static var watching: Bool { players > 0 }
    static var sharing = false {
        didSet { apply() }
    }

    private static func apply() {
        UIApplication.shared.isIdleTimerDisabled = watching || sharing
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
    /// Goes on to the following episode, if there is one.
    var next: (() -> Void)?
}

private var playsInBackground: Bool {
    UserDefaults.standard.object(forKey: SettingKey.background) as? Bool ?? true
}

private var turnsSideways: Bool {
    UserDefaults.standard.object(forKey: SettingKey.turnPlayer) as? Bool ?? true
}

private let sleepChoices = [15, 30, 45, 60]

/// Turns the picture between sideways and upright.
private struct TurnButton: View {
    var body: some View {
        Button { Orientation.turn(sideways: !Orientation.sideways) } label: {
            MenuIcon(name: "rotate.right")
        }
        .accessibilityLabel("Turn the screen")
    }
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
            ScreenAwake.players += 1
            if turnsSideways && ScreenAwake.players == 1 { Orientation.turn(sideways: true) }
        }
        .onDisappear {
            ScreenAwake.players -= 1
            if !ScreenAwake.watching {
                if Orientation.sideways { Orientation.turn(sideways: false) }
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }
}

/// The phone's volume, set through the system's own slider kept off screen.
@MainActor
private final class Volume {
    let view = MPVolumeView(frame: CGRect(x: -3000, y: -3000, width: 100, height: 40))

    var level: Float { AVAudioSession.sharedInstance().outputVolume }

    func set(_ value: Float) {
        guard let slider = view.subviews.compactMap({ $0 as? UISlider }).first else { return }
        slider.value = min(max(value, 0), 1)
        slider.sendActions(for: .valueChanged)
    }
}

private struct VolumeHost: UIViewRepresentable {
    let volume: Volume

    func makeUIView(context: Context) -> MPVolumeView { volume.view }

    func updateUIView(_ view: MPVolumeView, context: Context) {}
}

private struct MenuIcon: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.headline)
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.6), in: Circle())
    }
}

private struct CloseButton: View {
    let close: () -> Void

    var body: some View {
        Button(action: close) { MenuIcon(name: "xmark") }
            .accessibilityLabel("Close player")
    }
}

/// Apple's own controls, with picture in picture and the lock screen.
private struct SystemPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    let gravity: AVLayerVideoGravity

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
        controller.videoGravity = gravity
    }
}

private struct ApplePlayerView: View {
    let video: PlayingVideo
    let close: () -> Void
    @State private var player: AVPlayer?
    @State private var observer: Any?
    @State private var sleeping: Task<Void, Never>?
    @State private var sleepMinutes = 0
    @State private var gravity = AVLayerVideoGravity.resizeAspect

    var body: some View {
        // The buttons sit above the player so that they do not cover its controls.
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                CloseButton(close: close)
                Spacer()
                if let next = video.next {
                    Button(action: next) { MenuIcon(name: "forward.end.fill") }
                        .accessibilityLabel("Next episode")
                }
                Menu {
                    Button("Fit") { gravity = .resizeAspect }
                    Button("Fill, cutting the edges") { gravity = .resizeAspectFill }
                    Button("Stretch") { gravity = .resize }
                } label: {
                    MenuIcon(name: "aspectratio")
                }
                .accessibilityLabel("Picture size")
                TurnButton()
                Menu {
                    ForEach(sleepChoices, id: \.self) { minutes in
                        Button("\(minutes) min") { sleep(after: minutes) }
                    }
                    Button("Off") { sleep(after: 0) }
                } label: {
                    MenuIcon(name: sleepMinutes > 0 ? "moon.fill" : "moon")
                }
                .accessibilityLabel("Sleep timer")
            }
            .padding(.horizontal, 12)
            if let player {
                SystemPlayer(player: player, gravity: gravity)
            } else {
                Spacer()
            }
        }
        .foregroundStyle(.white)
        .onAppear { start() }
        .onDisappear { stop() }
    }

    private func sleep(after minutes: Int) {
        sleeping?.cancel()
        sleepMinutes = minutes
        guard minutes > 0 else { return }
        sleeping = Task {
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60_000_000_000)
            guard !Task.isCancelled else { return }
            player?.pause()
            sleepMinutes = 0
        }
    }

    private func start() {
        guard player == nil else { return }
        let made = AVPlayer(url: video.url)
        made.audiovisualBackgroundPlaybackPolicy = playsInBackground ? .continuesIfPossible : .pauses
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
        sleeping?.cancel()
        guard let player else { return }
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        if let length = player.currentItem?.duration.seconds, length.isFinite {
            video.record(player.currentTime().seconds, length, true)
        }
        self.player = nil
    }
}

/// A subtitle or audio track.
struct Track: Identifiable, Equatable {
    let id: Int32
    let name: String
}

/// The lock screen, headphones and car controls for VLC's player.
@MainActor
private final class RemoteControls {
    private var targets: [(MPRemoteCommand, Any)] = []

    func start(_ model: VLCModel) {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping (MPRemoteCommandEvent) -> Void) {
            command.isEnabled = true
            let target = command.addTarget { event in
                action(event)
                return .success
            }
            targets.append((command, target))
        }
        on(center.playCommand) { [weak model] _ in model?.resume() }
        on(center.pauseCommand) { [weak model] _ in model?.pause() }
        on(center.togglePlayPauseCommand) { [weak model] _ in model?.toggle() }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        on(center.skipForwardCommand) { [weak model] _ in model?.skip(10) }
        on(center.skipBackwardCommand) { [weak model] _ in model?.skip(-10) }
        on(center.changePlaybackPositionCommand) { [weak model] event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { model?.seek(to: event.positionTime) }
        }
    }

    func show(_ title: String, position: Double, length: Double, rate: Float) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: length,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: Double(rate),
        ]
    }

    func stop() {
        for (command, target) in targets { command.removeTarget(target) }
        targets = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}

@MainActor
final class VLCModel: ObservableObject {
    let player = VLCMediaPlayer()
    @Published private(set) var playing = false
    @Published private(set) var failed = false
    @Published private(set) var ended = false
    /// The picture has stood still although nobody paused it.
    @Published private(set) var waiting = true
    @Published private(set) var seconds = 0.0
    @Published private(set) var length = 0.0
    @Published private(set) var audio: [Track] = []
    @Published private(set) var subtitles: [Track] = []
    @Published private(set) var chosenAudio: Int32 = -1
    @Published private(set) var chosenSubtitle: Int32 = -1
    @Published private(set) var rate: Float = 1
    /// Seconds; a positive delay shows subtitles or plays sound later.
    @Published private(set) var subtitleDelay = 0.0
    @Published private(set) var audioDelay = 0.0
    @Published private(set) var sleepMinutes = 0
    @Published private(set) var fit = PictureFit.fit
    private var screen = CGSize.zero

    private var watching: Task<Void, Never>?
    private var video: PlayingVideo?
    private var moved = Date()
    private var pausedByHand = false
    private var sleepAt: Date?
    /// The picture track switched off while the app is away.
    private var hiddenPicture: Int32?
    private var tracksChosen = false
    private var startedAt: Date?
    private let remote = RemoteControls()

    /// Where the choice of tracks for a show or film is remembered.
    private var memory: String { "tracks." + parseReleaseName(video?.title ?? "").key }

    func start(_ video: PlayingVideo, in view: UIView) {
        guard watching == nil else { return }
        self.video = video
        player.drawable = view
        let media = VLCMedia(url: video.url)
        if video.resumeAt > 0 { media.addOption(":start-time=\(Int(video.resumeAt))") }
        if video.streaming != nil {
            media.addOption(":network-caching=3000")
            media.addOption(":http-reconnect")
        }
        player.media = media
        player.play()
        remote.start(self)
        watching = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    func stop() {
        guard watching != nil else { return }
        video?.record(seconds, length, true)
        watching?.cancel()
        watching = nil
        remote.stop()
        player.stop()
        player.drawable = nil
    }

    func toggle() {
        if player.isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func resume() {
        pausedByHand = false
        moved = Date()
        // A film that reached its end has to start over.
        if player.state == .ended { player.stop() }
        player.play()
    }

    func pause() {
        if player.isPlaying {
            pausedByHand = true
            player.pause()
        }
    }

    /// Sound can go on without the picture, which cannot be drawn in the background.
    func enterBackground() {
        guard playsInBackground else {
            pause()
            return
        }
        hiddenPicture = player.currentVideoTrackIndex
        player.currentVideoTrackIndex = -1
    }

    func becomeActive() {
        if let track = hiddenPicture {
            player.currentVideoTrackIndex = track
            hiddenPicture = nil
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

    func sleep(after minutes: Int) {
        sleepMinutes = minutes
        sleepAt = minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil
    }

    func shape(_ wanted: PictureFit) {
        fit = wanted
        applyShape()
    }

    /// The room the picture has, which changes when the phone is turned.
    func resize(to size: CGSize) {
        screen = size
        applyShape()
    }

    private func applyShape() {
        let wanted = fit.geometry(width: Int(screen.width), height: Int(screen.height))
        // VLC copies the text, which can then be freed.
        let aspect = wanted.aspect.map { strdup($0) } ?? nil
        let crop = wanted.crop.map { strdup($0) } ?? nil
        player.videoAspectRatio = aspect
        player.videoCropGeometry = crop
        free(aspect)
        free(crop)
    }

    func delaySubtitles(by change: Double?) {
        subtitleDelay = change.map { subtitleDelay + $0 } ?? 0
        player.currentVideoSubTitleDelay = Int(subtitleDelay * 1_000_000)
    }

    func delayAudio(by change: Double?) {
        audioDelay = change.map { audioDelay + $0 } ?? 0
        player.currentAudioPlaybackDelay = Int(audioDelay * 1_000_000)
    }

    func chooseAudio(_ id: Int32) {
        player.currentAudioTrackIndex = id
        chosenAudio = id
        remember("audio", audio.first { $0.id == id }?.name)
    }

    func chooseSubtitle(_ id: Int32) {
        player.currentVideoSubTitleIndex = id
        chosenSubtitle = id
        remember("subtitle", subtitles.first { $0.id == id }?.name)
    }

    func addSubtitle(_ file: URL) {
        _ = player.addPlaybackSlave(file, type: .subtitle, enforce: true)
    }

    func setRate(_ value: Float) {
        player.rate = value
        rate = value
    }

    /// A speed for as long as a finger is held; nil goes back to the chosen one.
    func holdRate(_ value: Float?) {
        player.rate = value ?? rate
    }

    private func remember(_ kind: String, _ name: String?) {
        guard let name else { return }
        var kept = UserDefaults.standard.dictionary(forKey: memory) as? [String: String] ?? [:]
        kept[kind] = name
        UserDefaults.standard.set(kept, forKey: memory)
    }

    /// Once the tracks are known: the ones chosen last time for this show, or
    /// subtitles in the preferred language, fetched if there are none.
    private func chooseTracks() {
        guard !tracksChosen, let startedAt, Date().timeIntervalSince(startedAt) > 2 else { return }
        tracksChosen = true
        let kept = UserDefaults.standard.dictionary(forKey: memory) as? [String: String] ?? [:]
        if let track = audio.first(where: { $0.name == kept["audio"] }) {
            player.currentAudioTrackIndex = track.id
        }
        if let track = subtitles.first(where: { $0.name == kept["subtitle"] }) {
            player.currentVideoSubTitleIndex = track.id
            return
        }
        let code = UserDefaults.standard.string(forKey: SettingKey.subtitleLanguage) ?? ""
        guard !code.isEmpty else { return }
        let language = Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
        if let track = subtitles.first(where: { $0.name.localizedCaseInsensitiveContains(language) }) {
            player.currentVideoSubTitleIndex = track.id
        } else if UserDefaults.standard.bool(forKey: SettingKey.autoSubtitles) {
            fetchSubtitles(code)
        }
    }

    private func fetchSubtitles(_ language: String) {
        let key = Secret.openSubtitles.value
        guard !key.isEmpty, let title = video?.title else { return }
        let release = parseReleaseName(title)
        let query = release.title
            + (release.episode == nil ? "" : " " + episodeLabel(release.season, release.episode))
        Task { [weak self] in
            let client = SubtitleClient(web: URLSessionClient(), key: key)
            guard let best = try? await client.search(query, language: language).first,
                  let text = try? await client.download(best)
            else { return }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("subtitle-\(best.id).srt")
            guard (try? text.write(to: file, atomically: true, encoding: .utf8)) != nil,
                  let self, self.watching != nil
            else { return }
            self.addSubtitle(file)
        }
    }

    private func refresh() {
        playing = player.isPlaying
        failed = player.state == .error
        ended = player.state == .ended
        let now: VLCTime? = player.time
        let total: VLCTime? = player.media?.length
        length = max(Double(total?.intValue ?? 0) / 1000, length)
        let position = Double(now?.intValue ?? 0) / 1000
        // The time goes back to zero at the end.
        if player.state == .ended {
            video?.record(length, length, false)
        } else if position > 0 {
            if position != seconds { moved = Date() }
            seconds = position
            if startedAt == nil { startedAt = Date() }
            video?.record(position, length, false)
        }
        waiting = !pausedByHand && player.state != .ended && player.state != .error
            && Date().timeIntervalSince(moved) > 1.5
        audio = tracks(player.audioTrackIndexes, player.audioTrackNames)
        subtitles = tracks(player.videoSubTitlesIndexes, player.videoSubTitlesNames)
        chooseTracks()
        chosenAudio = player.currentAudioTrackIndex
        chosenSubtitle = player.currentVideoSubTitleIndex
        if let sleepAt, Date() >= sleepAt {
            pause()
            sleep(after: 0)
        }
        remote.show(video?.title ?? "", position: seconds, length: length, rate: playing ? rate : 0)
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
    @State private var volume = Volume()
    /// The level when a swipe began, and what to show while it lasts.
    @State private var swipeStart: Double?
    @State private var level: (icon: String, value: Double)?
    @State private var brightness = Double(UIScreen.main.brightness)
    @State private var searchingSubtitles = false
    @State private var pickingSubtitle = false
    @Environment(\.accessibilityReduceMotion) private var calm
    /// How far a held finger has slid sideways; nil when none is held.
    @GestureState private var held: CGFloat?
    @State private var holdSpeed: Float?
    @State private var released = Date.distantPast

    var body: some View {
        ZStack {
            VLCSurface(model: model, video: video)
                .ignoresSafeArea()
            VolumeHost(volume: volume)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
            // A tap shows the controls; two taps on a side skip; swiping up or
            // down changes brightness on the left and volume on the right.
            HStack(spacing: 0) {
                touchArea(-10)
                touchArea(10)
            }
            .background(GeometryReader { area in
                Color.clear
                    .onAppear { model.resize(to: area.size) }
                    .onChange(of: area.size) { model.resize(to: $0) }
            })
            if let level {
                Label("\(Int(level.value * 100))%", systemImage: level.icon)
                    .padding(12)
                    .background(.black.opacity(0.7), in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 70)
                    .allowsHitTesting(false)
            }
            if let holdSpeed { speedNote(holdSpeed) }
            if model.failed {
                Text("This file cannot be played.")
                    .padding()
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            } else if let id = video.streaming, model.waiting {
                StreamNote(id: id)
            } else if model.ended, let next = video.next {
                Button(action: next) {
                    Label("Next episode", systemImage: "forward.end.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.violet)
            }
            if controls || model.failed {
                ZStack {
                    scrims
                    if !model.failed && !(video.streaming != nil && model.waiting) { transport }
                    VStack {
                        top
                        Spacer()
                        bottom
                    }
                    .padding(Space.m)
                }
                .transition(.opacity)
            }
        }
        .animation(calm ? nil : .easeOut(duration: 0.2), value: controls)
        .onChange(of: held) { hold($0) }
        .foregroundStyle(.white)
        .onChange(of: phase) { now in
            if now == .background { model.enterBackground() }
            if now == .active { model.becomeActive() }
        }
        .onDisappear {
            model.stop()
            // Brightness belongs to the rest of the phone again.
            UIScreen.main.brightness = CGFloat(brightness)
        }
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

    private func speedNote(_ speed: Float) -> some View {
        VStack(spacing: Space.s) {
            Label("\(speed.formatted())x", systemImage: "forward.fill")
                .padding(12)
                .background(.black.opacity(0.7), in: Capsule())
            Text("Swipe sideways to change speed")
                .font(.meta)
                .shadow(color: .black.opacity(0.6), radius: 3)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 70)
        .allowsHitTesting(false)
    }

    /// Holding plays at twice the speed, and sliding sideways then changes it.
    private func hold(_ slide: CGFloat?) {
        guard let slide else {
            if holdSpeed != nil {
                holdSpeed = nil
                released = Date()
                model.holdRate(nil)
            }
            return
        }
        guard holdSpeed != nil || model.playing else { return }
        // Half the width either way covers 0.75x to 3x, in tenths.
        let share = Float(slide / max(UIScreen.main.bounds.width, 1))
        let speed = min(max(((2 + share * 2.5) * 10).rounded() / 10, 0.5), 3)
        if speed != holdSpeed {
            if holdSpeed == nil { Haptics.select() }
            holdSpeed = speed
            model.holdRate(speed)
        }
    }

    private func touchArea(_ seconds: Int32) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.skip(seconds) }
            .onTapGesture {
                // Lifting a held finger is not a tap.
                if Date().timeIntervalSince(released) > 0.3 { controls.toggle() }
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .updating($held) { value, state, _ in
                        if case .second(true, let drag) = value {
                            state = drag?.translation.width ?? 0
                        }
                    }
            )
            .gesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { drag in swipe(drag, volumeSide: seconds > 0) }
                    .onEnded { _ in
                        swipeStart = nil
                        level = nil
                    }
            )
    }

    private func swipe(_ drag: DragGesture.Value, volumeSide: Bool) {
        // A held finger is choosing the speed.
        guard holdSpeed == nil else { return }
        if swipeStart == nil {
            // Sideways swipes are left alone.
            guard abs(drag.translation.height) > abs(drag.translation.width) else { return }
            swipeStart = volumeSide ? Double(volume.level) : Double(UIScreen.main.brightness)
        }
        guard let swipeStart else { return }
        let value = min(max(swipeStart - Double(drag.translation.height) / 300, 0), 1)
        if volumeSide {
            volume.set(Float(value))
        } else {
            UIScreen.main.brightness = CGFloat(value)
        }
        level = (volumeSide ? "speaker.wave.2.fill" : "sun.max.fill", value)
    }

    private var top: some View {
        HStack(spacing: 12) {
            CloseButton(close: close)
            Text(video.title)
                .font(.cardTitle)
                .lineLimit(1)
                .shadow(color: .black.opacity(0.6), radius: 3)
            Spacer()
            TurnButton()
            moreMenu
            audioMenu
            subtitleMenu
        }
    }

    private var moreMenu: some View {
        Menu {
            Menu("Speed") {
                ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { speed in
                    choice("\(speed.formatted())x", speed == model.rate) { model.setRate(speed) }
                }
            }
            Menu("Picture size") {
                ForEach(PictureFit.allCases) { fit in
                    choice(fit.label, fit == model.fit) { model.shape(fit) }
                }
            }
            Menu("Sleep timer") {
                ForEach(sleepChoices, id: \.self) { minutes in
                    choice("\(minutes) min", minutes == model.sleepMinutes) { model.sleep(after: minutes) }
                }
                Button("Off") { model.sleep(after: 0) }
            }
        } label: {
            MenuIcon(name: model.sleepMinutes > 0 ? "moon.fill" : "ellipsis")
        }
        .accessibilityLabel("Speed and sleep timer")
    }

    private var audioMenu: some View {
        Menu {
            ForEach(model.audio) { track in
                choice(track.name, track.id == model.chosenAudio) { model.chooseAudio(track.id) }
            }
            Menu("Delay: \(model.audioDelay.formatted()) s") {
                Button("Sound 0.1 s later") { model.delayAudio(by: 0.1) }
                Button("Sound 0.1 s earlier") { model.delayAudio(by: -0.1) }
                Button("Reset") { model.delayAudio(by: nil) }
            }
        } label: {
            MenuIcon(name: "waveform")
        }
        .accessibilityLabel("Audio")
    }

    private var subtitleMenu: some View {
        Menu {
            ForEach(model.subtitles) { track in
                choice(track.name, track.id == model.chosenSubtitle) { model.chooseSubtitle(track.id) }
            }
            Menu("Delay: \(model.subtitleDelay.formatted()) s") {
                Button("Subtitles 0.5 s later") { model.delaySubtitles(by: 0.5) }
                Button("Subtitles 0.5 s earlier") { model.delaySubtitles(by: -0.5) }
                Button("Reset") { model.delaySubtitles(by: nil) }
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
            MenuIcon(name: "captions.bubble")
        }
        .accessibilityLabel("Subtitles")
    }

    /// A menu row with a mark on the one in use.
    private func choice(_ name: String, _ chosen: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if chosen {
                Label(name, systemImage: "checkmark")
            } else {
                Text(name)
            }
        }
    }

    /// Soft shading, so that the controls read on any picture.
    private var scrims: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 140)
            Spacer()
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                .frame(height: 160)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    /// The main controls sit in the middle, under the thumbs.
    private var transport: some View {
        HStack(spacing: 32) {
            control("gobackward.10", "Back 10 seconds") { model.skip(-10) }
            control(
                model.playing ? "pause.fill" : "play.fill", model.playing ? "Pause" : "Play",
                size: 76, filled: true
            ) {
                Haptics.tap()
                model.toggle()
            }
            control("goforward.10", "Forward 10 seconds") { model.skip(10) }
        }
    }

    private var bottom: some View {
        VStack(spacing: Space.s) {
            HStack(spacing: Space.m) {
                Text(clock(dragging ?? model.seconds))
                    .frame(minWidth: 48, alignment: .leading)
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
                .overlay { thumbTime }
                Text("-" + clock(max(model.length - (dragging ?? model.seconds), 0)))
                    .frame(minWidth: 52, alignment: .trailing)
            }
            .font(.meta.monospacedDigit())
            if let next = video.next {
                HStack {
                    Spacer()
                    Button(action: next) {
                        Chip(text: "Next episode", icon: "forward.end.fill")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, Space.s)
    }

    /// The time being dragged to, just above the thumb.
    private var thumbTime: some View {
        GeometryReader { bar in
            if let dragging {
                // The thumb, about 28 points wide, stays inside the bar.
                let share = CGFloat(dragging / max(model.length, 1))
                let thumb = 14 + (bar.size.width - 28) * share
                Text(clock(dragging))
                    .font(.cardTitle.monospacedDigit())
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .padding(.vertical, Space.s)
                    .background(.black.opacity(0.85), in: Capsule())
                    .position(x: min(max(thumb, 32), bar.size.width - 32), y: -24)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(calm ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: dragging != nil)
        .allowsHitTesting(false)
    }

    private func control(
        _ icon: String, _ label: String, size: CGFloat = 56, filled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .id(icon)
                .transition(.scale.combined(with: .opacity))
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(filled ? Brand.onViolet : Color.white)
                .frame(width: size, height: size)
                .background(filled ? Brand.violet : Color.black.opacity(0.35), in: Circle())
                .animation(calm ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: icon)
        }
        .accessibilityLabel(label)
    }

    private func clock(_ time: Double) -> String {
        let whole = Int(max(time, 0))
        let minutes = String(format: "%02d:%02d", whole / 60 % 60, whole % 60)
        return whole >= 3600 ? "\(whole / 3600):\(minutes)" : minutes
    }
}
