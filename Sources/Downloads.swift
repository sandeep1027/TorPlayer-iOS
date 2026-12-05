import Network
import SwiftUI
import TorPlayerCore
import UIKit

/// A torrent in the list, as remembered between launches.
struct DownloadItem: Codable, Identifiable, Equatable {
    /// The info hash.
    let id: String
    var name: String
    let magnet: String
    var paused = false
    var finished = false
    var total: Int64 = 0
    /// The biggest file, as remembered by versions before 0.7.
    var file: String?
    /// Unknown until the file list has arrived.
    var videos: [VideoEntry]?
    /// Unix seconds.
    var added: Int64?
    /// Files left out of the download.
    var skipped: [Int]?
    /// Kilobytes per second for this torrent alone.
    var downloadLimit: Int?
    var uploadLimit: Int?
    /// Fetched from start to end.
    var sequential: Bool?
    /// Started by watching it while it downloaded.
    var streamed: Bool?
    /// Unix seconds.
    var finishedAt: Int64?
}

/// What the engine says about a torrent right now.
struct DownloadStatus {
    let state: String
    let progress: Double
    let downloaded: Int64
    let rate: Int64
    let peers: Int
    let error: String
}

/// The names under which settings are kept.
enum SettingKey {
    static let wifiOnly = "wifiOnly"
    /// Kilobytes per second; 0 means no limit.
    static let downloadLimit = "downloadLimit"
    static let uploadLimit = "uploadLimit"
    static let keepSharing = "keepSharing"
    static let keepAwake = "keepAwake"
    static let aliveOnly = "aliveOnly"
    /// How many downloads run at once; 0 means no limit.
    static let atOnce = "atOnce"

    static let chargingOnly = "chargingOnly"
    static let vpnOnly = "vpnOnly"
    static let scheduled = "scheduled"
    /// Minutes after midnight.
    static let scheduleFrom = "scheduleFrom"
    static let scheduleTo = "scheduleTo"
    /// In tenths: 15 stands for a ratio of 1.5. 0 means no limit.
    static let seedRatio = "seedRatio"
    static let seedMinutes = "seedMinutes"
    /// Addresses added to every torrent, one a line.
    static let trackers = "trackers"
    static let notify = "notify"
    static let deleteWatched = "deleteWatched"
    static let deleteStreamed = "deleteStreamed"
    static let cleanupDays = "cleanupDays"
    static let pureBlack = "pureBlack"
    static let libraryGrid = "libraryGrid"
    static let background = "backgroundPlayback"
    /// A language code, or empty to leave subtitles as the video has them.
    static let subtitleLanguage = "preferredSubtitle"
    static let autoSubtitles = "autoSubtitles"

    static let theme = "theme"
    static let turnPlayer = "turnPlayer"
    /// "", "share", "vlc" or "infuse".
    static let player = "externalPlayer"
    static let autoExport = "autoExport"
    static let cachedOnly = "debridCachedOnly"

    static let debrid = "debrid"
    static let dns = "dns"
    static let dnsAddress = "dnsAddress"

    static let numbers = [
        downloadLimit, uploadLimit, atOnce, scheduleFrom, scheduleTo, seedRatio, seedMinutes, cleanupDays,
    ]
    static let switches = [
        wifiOnly, keepSharing, keepAwake, aliveOnly, debrid, chargingOnly, vpnOnly, scheduled, notify,
        deleteWatched, deleteStreamed, pureBlack, libraryGrid, background, autoSubtitles, cachedOnly,
        turnPlayer,
    ]
    static let texts = [dns, dnsAddress, trackers, subtitleLanguage, theme, player]
}

@MainActor
final class Downloads: ObservableObject {
    @Published private(set) var items: [DownloadItem] = []
    @Published private(set) var status: [String: DownloadStatus] = [:]
    /// Why every download is held back just now, or nil.
    @Published private(set) var waitingFor: String?
    @Published var notice = ""
    /// Swiped away but not yet removed.
    @Published private(set) var leaving: Set<String> = []

    private var session: OpaquePointer?
    private var ticking: Task<Void, Never>?
    private var removal: Task<Void, Never>?
    private var finishRemoval: (() -> Void)?
    private var ticks = 0
    private let server = StreamServer()
    /// The only network interface torrents may use; empty means any.
    private var device = ""
    /// Finished torrents that have been shared as much as was asked.
    private var shared: Set<String> = []
    /// What the engine was last told about each torrent: paused or not.
    private var told: [String: Bool] = [:]
    /// Bytes each torrent had moved at the last look.
    private var counted: [String: (received: Int64, sent: Int64)] = [:]
    /// Until when a "finished" answer may predate a change of files.
    private var settling: [String: Date] = [:]
    private let network = NWPathMonitor()
    /// A connection that costs nothing extra: not mobile data or a hotspot.
    private var unmetered = false

    private static func directory(_ base: FileManager.SearchPathDirectory, _ name: String) -> URL {
        let url = FileManager.default.urls(for: base, in: .userDomainMask)[0]
            .appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Visible in the Files app, so that other players can open what is here.
    let folder = Downloads.directory(.documentDirectory, "Downloads")
    private let support = Downloads.directory(.applicationSupportDirectory, "Torrents")
    private var list: URL { support.appendingPathComponent("downloads.json") }

    private var settings: UserDefaults { .standard }
    private var sharing: Bool { settings.bool(forKey: SettingKey.keepSharing) }

    func start() {
        guard session == nil else { return }
        if let data = try? Data(contentsOf: list),
           let saved = try? JSONDecoder().decode([DownloadItem].self, from: data) {
            items = saved
            for place in items.indices where items[place].finished && items[place].finishedAt == nil {
                items[place].finishedAt = Int64(Date().timeIntervalSince1970)
            }
        }
        // Chosen before the engine exists, so that nothing leaves another way.
        device = allowedDevice()
        session = tp_create(folder.path, support.path, device)
        guard session != nil else {
            notice = "The torrent engine did not start."
            return
        }
        network.pathUpdateHandler = { [weak self] path in
            let free = path.status == .satisfied && !path.isExpensive
            Task { @MainActor in
                self?.unmetered = free
                self?.applySettings()
            }
        }
        network.start(queue: DispatchQueue(label: "torplayer.network"))
        applySettings()
        ticking = Task {
            while !Task.isCancelled {
                tick()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    /// Called at the start, and when a setting or the connection changes.
    func applySettings() {
        guard let session else { return }
        checkConditions()
        tp_set_limits(
            session,
            Int32(settings.integer(forKey: SettingKey.downloadLimit) * 1024),
            Int32(settings.integer(forKey: SettingKey.uploadLimit) * 1024)
        )
        shared = []
        for item in items where !item.finished || sharing {
            if told[item.id] == nil { addToEngine(item) }
        }
        applyHolds()
        keepAwake()
    }

    /// With "VPN only", the VPN's interface, or a name that does not exist so
    /// that nothing is sent while there is no VPN.
    private func allowedDevice() -> String {
        guard settings.bool(forKey: SettingKey.vpnOnly) else { return "" }
        return Device.vpn ?? "utun97"
    }

    /// Looks at the connection, the charger and the clock.
    private func checkConditions() {
        let wanted = allowedDevice()
        if wanted != device, let session {
            device = wanted
            tp_set_interface(session, wanted)
        }
        var reason: String?
        if settings.bool(forKey: SettingKey.vpnOnly) && Device.vpn == nil {
            reason = "Waiting for VPN"
        } else if settings.bool(forKey: SettingKey.wifiOnly) && !unmetered {
            reason = "Waiting for Wi-Fi"
        } else if settings.bool(forKey: SettingKey.chargingOnly) && !Device.charging {
            reason = "Waiting for charger"
        } else if settings.bool(forKey: SettingKey.scheduled) && !scheduleAllows(
            Device.minutesAfterMidnight,
            from: settings.integer(forKey: SettingKey.scheduleFrom),
            to: settings.integer(forKey: SettingKey.scheduleTo)
        ) {
            reason = "Waiting for the scheduled hours"
        }
        if reason != waitingFor { waitingFor = reason }
        DirectDownloads.shared.allow(!(settings.bool(forKey: SettingKey.vpnOnly) && Device.vpn == nil))
    }

    private var atOnce: Int { settings.object(forKey: SettingKey.atOnce) as? Int ?? 3 }

    /// Downloads waiting for others to finish.
    var queued: Set<String> {
        beyondLimit(items.filter { !$0.finished && !$0.paused }.map(\.id), limit: atOnce)
    }

    private func held(_ item: DownloadItem) -> Bool {
        if item.paused || waitingFor != nil || leaving.contains(item.id) { return true }
        if item.finished { return !sharing || shared.contains(item.id) }
        return queued.contains(item.id)
    }

    /// Tells the engine which torrents are to run, when that has changed.
    private func applyHolds() {
        guard let session else { return }
        for item in items where told[item.id] != nil {
            let hold = held(item)
            if told[item.id] != hold {
                tp_set_paused(session, item.id, hold ? 1 : 0)
                told[item.id] = hold
            }
        }
    }

    /// Speed limits and order for one download.
    func setOptions(_ id: String, download: Int, upload: Int, sequential: Bool) {
        change(id) {
            $0.downloadLimit = download
            $0.uploadLimit = upload
            $0.sequential = sequential
        }
        if let session {
            tp_set_torrent_limits(session, id, Int32(download * 1024), Int32(upload * 1024))
            tp_set_sequential(session, id, sequential ? 1 : 0)
        }
        save()
    }

    func addTracker(_ id: String, _ address: String) {
        guard let session else { return }
        tp_add_tracker(session, id, address)
    }

    /// Trackers or peers as lines of tab separated fields.
    func details(_ id: String, peers: Bool) -> [[String]] {
        guard let session else { return [] }
        if let item = item(id), told[id] == nil { addToEngine(item) }
        var buffer = [CChar](repeating: 0, count: 32768)
        if peers {
            tp_peers(session, id, &buffer, Int32(buffer.count))
        } else {
            tp_trackers(session, id, &buffer, Int32(buffer.count))
        }
        return String(cString: buffer).split(separator: "\n").map {
            $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        }
    }

    /// The engine's latest problems, without names, addresses or keys.
    func log() -> String {
        guard let session else { return "" }
        var buffer = [CChar](repeating: 0, count: 32768)
        tp_log(session, &buffer, Int32(buffer.count))
        return String(cString: buffer).split(separator: "\n")
            .map { redactReport(withoutName(String($0))) }
            .joined(separator: "\n")
    }

    /// Removes finished downloads as the clean-up settings ask. Favourites stay.
    func cleanUp(_ saved: Saved) {
        // Never while something is being watched.
        guard !ScreenAwake.watching else { return }
        let days = settings.integer(forKey: SettingKey.cleanupDays)
        let watched = settings.bool(forKey: SettingKey.deleteWatched)
        let streamed = settings.bool(forKey: SettingKey.deleteStreamed)
        guard days > 0 || watched || streamed else { return }
        let now = Int64(Date().timeIntervalSince1970)
        for item in items where item.finished && !saved.isFavourite(item.id) {
            let all = videos(of: item)
            let seen = !all.isEmpty && all.allSatisfy { saved.progress(item.id, $0.index)?.watched == true }
            if olderThan(item.finishedAt, days: days, now: now)
                || (seen && (watched || (streamed && item.streamed == true))) {
                remove(item, deleteFiles: true)
                saved.forget(item.id)
            }
        }
    }

    /// Adds a magnet link or info hash. Returns what to tell the person.
    @discardableResult
    func add(_ input: String, name: String? = nil) -> String {
        start()
        guard let parsed = parseInput(input) else { return "That is not a magnet link." }
        if items.contains(where: { $0.id == parsed.infoHash }) { return "Already in Downloads." }
        let item = DownloadItem(
            id: parsed.infoHash, name: cleanText(name ?? parsed.name), magnet: parsed.magnet,
            added: Int64(Date().timeIntervalSince1970)
        )
        items.append(item)
        guard addToEngine(item) else {
            items.removeAll { $0.id == item.id }
            return notice
        }
        applyHolds()
        save()
        return "Added to Downloads."
    }

    /// Adds a .torrent file. The identifier is nil if it could not be read.
    func addFile(_ url: URL) -> (message: String, id: String?) {
        start()
        guard let session else { return (notice, nil) }
        var answer = [CChar](repeating: 0, count: 16384)
        guard tp_import(session, url.path, &answer, Int32(answer.count)) == 1 else {
            return ("Could not read the torrent file: \(String(cString: answer))", nil)
        }
        let link = String(cString: answer)
        let message = add(link)
        return (message, parseInput(link).map(\.infoHash).flatMap { contains($0) ? $0 : nil })
    }

    func item(_ id: String) -> DownloadItem? { items.first { $0.id == id } }

    func contains(_ id: String) -> Bool { item(id) != nil }

    func setPaused(_ item: DownloadItem, _ paused: Bool) {
        change(item.id) { $0.paused = paused }
        // Resuming also gives a torrent that stopped on an error another try.
        if !paused { told[item.id] = true }
        applyHolds()
        save()
        keepAwake()
    }

    /// Hides a download and removes it a few seconds later, unless undone. If
    /// the app is closed meanwhile, nothing is removed.
    func removeSoon(_ item: DownloadItem, deleteFiles: Bool, saved: Saved) {
        // An earlier one can no longer be undone.
        finishRemoval?()
        removal?.cancel()
        leaving = [item.id]
        applyHolds()
        finishRemoval = { [weak self] in
            guard let self, let found = self.item(item.id) else { return }
            self.finishRemoval = nil
            self.leaving = []
            self.remove(found, deleteFiles: deleteFiles)
            saved.forget(item.id)
        }
        removal = Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { finishRemoval?() }
        }
    }

    func undoRemoval() {
        removal?.cancel()
        finishRemoval = nil
        leaving = []
        applyHolds()
    }

    /// Copies a finished download to the export folder.
    func export(_ item: DownloadItem) {
        guard let path = item.videos?.first?.path ?? item.file,
              let top = path.split(separator: "/").first, top != "..", top != "."
        else {
            Exporter.shared.message = "There is nothing to export."
            return
        }
        Exporter.shared.copy(folder.appendingPathComponent(String(top)))
    }

    /// Changes the order of the queue.
    func move(from: IndexSet, to: Int) {
        items.move(fromOffsets: from, toOffset: to)
        applyHolds()
        save()
    }

    /// What is about to be watched goes to the head of the queue and runs. A
    /// queued or paused torrent cannot even learn which files it holds.
    func bringForward(_ id: String) {
        guard let place = items.firstIndex(where: { $0.id == id }), !items[place].finished else { return }
        if place > 0 { move(from: IndexSet(integer: place), to: 0) }
        if items[0].paused { setPaused(items[0], false) }
        applyHolds()
    }

    /// Newest first.
    var recent: [DownloadItem] { items.sorted { ($0.added ?? 0) > ($1.added ?? 0) } }

    /// Every file of a download, for choosing among them. Empty until known.
    func allFiles(of id: String) -> [VideoEntry] {
        guard let item = item(id) else { return [] }
        if told[id] == nil { addToEngine(item) }
        // Padding files only fill out pieces.
        return files(of: id).filter { !$0.path.contains(".pad/") }
    }

    func setWanted(_ id: String, _ file: Int, _ wanted: Bool) {
        guard let session, item(id) != nil else { return }
        change(id) { item in
            var skipped = Set(item.skipped ?? [])
            if wanted {
                skipped.remove(file)
                // There is more to fetch again.
                item.finished = false
            } else {
                skipped.insert(file)
            }
            item.skipped = skipped.sorted()
        }
        tp_set_wanted(session, id, Int32(file), wanted ? 1 : 0)
        settling[id] = Date().addingTimeInterval(3)
        applyHolds()
        save()
    }

    func backup() -> [BackupDownload] {
        items.map {
            BackupDownload(magnet: $0.magnet, name: $0.name, paused: $0.paused, skipped: $0.skipped, added: $0.added)
        }
    }

    /// Adds the downloads of a backup that are not here already. Files still on
    /// this device are checked and kept; the rest are downloaded again.
    func restore(_ downloads: [BackupDownload]) -> Int {
        start()
        var count = 0
        for old in downloads {
            guard let parsed = parseInput(old.magnet), !contains(parsed.infoHash) else { continue }
            let item = DownloadItem(
                id: parsed.infoHash, name: cleanText(old.name), magnet: parsed.magnet,
                paused: old.paused, added: old.added, skipped: old.skipped
            )
            items.append(item)
            if addToEngine(item) {
                count += 1
            } else {
                items.removeAll { $0.id == item.id }
            }
        }
        applySettings()
        save()
        return count
    }

    func remove(_ item: DownloadItem, deleteFiles: Bool) {
        server.forget(prefix: item.id)
        if let session { tp_remove(session, item.id, deleteFiles ? 1 : 0) }
        // A finished download may no longer be in the engine.
        if deleteFiles, let path = item.videos?.first?.path ?? item.file,
           let top = path.split(separator: "/").first, top != "..", top != "." {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(String(top)))
        }
        items.removeAll { $0.id == item.id }
        status[item.id] = nil
        told[item.id] = nil
        counted[item.id] = nil
        applyHolds()
        save()
        keepAwake()
    }

    /// The videos of a download, or an empty list while that is unknown.
    func videos(of item: DownloadItem) -> [VideoEntry] {
        if let videos = item.videos {
            let skipped = Set(item.skipped ?? [])
            return videos.filter { !skipped.contains($0.index) }
        }
        guard let file = item.file, isVideoPath(file) else { return [] }
        return [VideoEntry(index: 0, path: file, size: item.total)]
    }

    func location(of video: VideoEntry) -> URL? {
        let url = folder.appendingPathComponent(video.path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Where to play a video from: the file itself once it is complete,
    /// otherwise the app's own server, which feeds the player as pieces arrive.
    func playbackAddress(_ id: String, _ video: VideoEntry) async -> (url: URL, streaming: Bool)? {
        start()
        guard let item = item(id) else { return nil }
        if item.finished {
            guard let url = location(of: video) else {
                notice = "The file is no longer there."
                return nil
            }
            return (url, false)
        }
        guard let session else { return nil }
        let index = Int32(video.index)
        if tp_available(session, id, index, 0, video.size) >= video.size, let url = location(of: video) {
            return (url, false)
        }
        bringForward(id)
        change(id) { $0.streamed = true }
        save()
        tp_stream(session, id, index, 0)
        guard let source = self.source(id, video),
              let url = await server.address(of: source, key: "\(id)-\(video.index)", name: video.name)
        else {
            notice = "Streaming could not start."
            return nil
        }
        return (url, true)
    }

    /// What a server needs to hand a video to a player, complete or not.
    func source(_ id: String, _ video: VideoEntry) -> StreamServer.Source? {
        guard let item = item(id) else { return nil }
        let file = folder.appendingPathComponent(video.path)
        let type = videoContentType(video.name)
        if item.finished {
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            return StreamServer.Source(
                file: file, size: video.size,
                available: { _, limit in limit }, wanted: { _ in }, type: type
            )
        }
        guard let session else { return nil }
        let index = Int32(video.index)
        return StreamServer.Source(
            file: file, size: video.size,
            available: { offset, limit in tp_available(session, id, index, offset, limit) },
            wanted: { offset in tp_stream(session, id, index, offset) },
            type: type
        )
    }

    /// Called as the app leaves the screen: iOS may stop it soon afterwards.
    func saveForLater() {
        guard let session else { return }
        var token = UIBackgroundTaskIdentifier.invalid
        token = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(token)
            token = .invalid
        }
        tp_save_resume(session)
        save()
        StatsStore.shared.flush()
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            tp_pump(session)
            if token != .invalid {
                UIApplication.shared.endBackgroundTask(token)
                token = .invalid
            }
        }
    }

    /// The space the downloaded files take.
    func usedSpace() -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in files {
            total += Int64((try? url.resourceValues(forKeys: Set(keys)))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    @discardableResult
    private func addToEngine(_ item: DownloadItem) -> Bool {
        guard let session else { return false }
        var reason = [CChar](repeating: 0, count: 256)
        let hold = held(item)
        if tp_add(session, item.id, item.magnet, hold ? 1 : 0, &reason, 256) == 1 {
            told[item.id] = hold
            for file in item.skipped ?? [] {
                tp_set_wanted(session, item.id, Int32(file), 0)
            }
            tp_set_torrent_limits(
                session, item.id,
                Int32((item.downloadLimit ?? 0) * 1024), Int32((item.uploadLimit ?? 0) * 1024)
            )
            if item.sequential == true { tp_set_sequential(session, item.id, 1) }
            let extra = settings.string(forKey: SettingKey.trackers) ?? ""
            for line in extra.split(whereSeparator: \.isNewline) {
                let address = line.trimmingCharacters(in: .whitespaces)
                if address.contains("://") { tp_add_tracker(session, item.id, address) }
            }
            return true
        }
        notice = "Could not add the torrent: \(String(cString: reason))"
        return false
    }

    private func tick() {
        guard let session else { return }
        tp_pump(session)
        checkConditions()
        checkSharing()
        let names = [
            "Queued", "Checking files", "Finding the file list", "Downloading",
            "Finished", "Seeding", "Allocating", "Checking saved data",
        ]
        let waiting = queued
        for item in items where !item.finished {
            var found = TPStatus()
            guard tp_status(session, item.id, &found) == 1 else { continue }
            let state = Int(found.state)
            let described = names.indices.contains(state) ? names[state] : "State \(state)"
            let doing = item.paused
                ? "Paused"
                : waitingFor ?? (waiting.contains(item.id) ? "Queued" : described)
            status[item.id] = DownloadStatus(
                state: NSLocalizedString(doing, comment: "What a download is doing"),
                progress: Double(found.progress),
                downloaded: found.downloaded,
                rate: Int64(found.downloadRate),
                peers: Int(found.peers),
                error: text(found.error)
            )
            guard found.hasMetadata == 1 else { continue }
            let name = cleanText(text(found.name))
            if found.total > 0 { change(item.id) { $0.name = name; $0.total = found.total } }
            if item.videos == nil {
                let videos = videosToOffer(files(of: item.id))
                change(item.id) { $0.videos = videos }
                // Without a file list the engine could not take this earlier.
                for file in item.skipped ?? [] {
                    tp_set_wanted(session, item.id, Int32(file), 0)
                }
                settling[item.id] = Date().addingTimeInterval(3)
                save()
            }
            if found.finished == 1, Date() > (settling[item.id] ?? .distantPast) {
                // Finished torrents are not shared on unless asked for.
                change(item.id) {
                    $0.finished = true
                    $0.finishedAt = Int64(Date().timeIntervalSince1970)
                }
                status[item.id] = nil
                Notifier.shared.tell(NSLocalizedString("Download finished", comment: ""), name)
                Haptics.success()
                if settings.bool(forKey: SettingKey.autoExport), let done = self.item(item.id) {
                    export(done)
                }
                save()
            }
        }
        countTraffic()
        // A finished download frees a place in the queue.
        applyHolds()
        ticks += 1
        if ticks % 10 == 0 {
            tp_save_resume(session)
            save()
        }
        keepAwake()
    }

    /// Stops sharing finished torrents that have reached a limit.
    private func checkSharing() {
        guard let session, sharing else { return }
        let ratio = settings.integer(forKey: SettingKey.seedRatio)
        let minutes = settings.integer(forKey: SettingKey.seedMinutes)
        guard ratio > 0 || minutes > 0 else { return }
        for item in items where item.finished && !shared.contains(item.id) {
            var found = TPStatus()
            guard tp_status(session, item.id, &found) == 1 else { continue }
            if sharingDone(
                uploaded: found.uploadedEver, size: item.total, seedingSeconds: found.seedingSeconds,
                ratioTenths: ratio, minutes: minutes
            ) {
                shared.insert(item.id)
            }
        }
    }

    private func countTraffic() {
        guard let session else { return }
        var moved = Traffic()
        for id in told.keys {
            var found = TPStatus()
            guard tp_status(session, id, &found) == 1 else { continue }
            let before = counted[id] ?? (0, 0)
            // A smaller number means the torrent was added again.
            moved.downloaded += found.received >= before.received ? found.received - before.received : found.received
            moved.uploaded += found.sent >= before.sent ? found.sent - before.sent : found.sent
            counted[id] = (found.received, found.sent)
        }
        StatsStore.shared.add(moved)
    }

    private func files(of id: String) -> [VideoEntry] {
        guard let session else { return [] }
        return (0..<tp_file_count(session, id)).compactMap { index in
            var file = TPFile()
            guard tp_file(session, id, index, &file) == 1 else { return nil }
            return VideoEntry(index: Int(index), path: text(file.path), size: file.size)
        }
    }

    /// iOS stops the app soon after the screen locks, so stay awake while downloading.
    private func keepAwake() {
        let wanted = settings.object(forKey: SettingKey.keepAwake) as? Bool ?? true
        UIApplication.shared.isIdleTimerDisabled =
            ScreenAwake.watching || ScreenAwake.sharing
            || (wanted && items.contains { !$0.finished && !held($0) })
    }

    private func change(_ id: String, _ update: (inout DownloadItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[index]
        update(&item)
        if item != items[index] { items[index] = item }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: list, options: .atomic)
    }

    /// A fixed-size C string, which Swift sees as a tuple of characters.
    private func text<T>(_ characters: T) -> String {
        withUnsafeBytes(of: characters) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
