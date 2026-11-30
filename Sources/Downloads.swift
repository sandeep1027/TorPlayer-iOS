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
}

@MainActor
final class Downloads: ObservableObject {
    @Published private(set) var items: [DownloadItem] = []
    @Published private(set) var status: [String: DownloadStatus] = [:]
    /// Downloads are held back until there is Wi-Fi.
    @Published private(set) var waitingForWifi = false
    @Published var notice = ""

    private var session: OpaquePointer?
    private var ticking: Task<Void, Never>?
    private var ticks = 0
    private let server = StreamServer()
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
        }
        session = tp_create(folder.path, support.path)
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
        waitingForWifi = settings.bool(forKey: SettingKey.wifiOnly) && !unmetered
        tp_set_limits(
            session,
            Int32(settings.integer(forKey: SettingKey.downloadLimit) * 1024),
            Int32(settings.integer(forKey: SettingKey.uploadLimit) * 1024)
        )
        for item in items {
            if !item.finished || sharing {
                // Adding one that is there already does nothing.
                addToEngine(item)
            }
            tp_set_paused(session, item.id, held(item) ? 1 : 0)
        }
        keepAwake()
    }

    private func held(_ item: DownloadItem) -> Bool {
        item.paused || waitingForWifi || (item.finished && !sharing)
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
        guard addToEngine(item) else { return notice }
        items.insert(item, at: 0)
        save()
        return "Added to Downloads."
    }

    /// Adds a .torrent file.
    func addFile(_ url: URL) -> String {
        start()
        guard let session else { return notice }
        var answer = [CChar](repeating: 0, count: 16384)
        guard tp_import(session, url.path, &answer, Int32(answer.count)) == 1 else {
            return "Could not read the torrent file: \(String(cString: answer))"
        }
        return add(String(cString: answer))
    }

    func item(_ id: String) -> DownloadItem? { items.first { $0.id == id } }

    func contains(_ id: String) -> Bool { item(id) != nil }

    func setPaused(_ item: DownloadItem, _ paused: Bool) {
        change(item.id) { $0.paused = paused }
        if let session, let now = self.item(item.id) { tp_set_paused(session, item.id, held(now) ? 1 : 0) }
        save()
        keepAwake()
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
        save()
        keepAwake()
    }

    /// The videos of a download, or an empty list while that is unknown.
    func videos(of item: DownloadItem) -> [VideoEntry] {
        if let videos = item.videos { return videos }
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
        if item.paused { setPaused(item, false) }
        tp_stream(session, id, index, 0)
        let source = StreamServer.Source(
            file: folder.appendingPathComponent(video.path),
            size: video.size,
            available: { offset, limit in tp_available(session, id, index, offset, limit) },
            wanted: { offset in tp_stream(session, id, index, offset) }
        )
        guard let url = await server.address(of: source, key: "\(id)-\(video.index)", name: video.name) else {
            notice = "Streaming could not start."
            return nil
        }
        return (url, true)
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
        if tp_add(session, item.id, item.magnet, held(item) ? 1 : 0, &reason, 256) == 1 { return true }
        notice = "Could not add the torrent: \(String(cString: reason))"
        return false
    }

    private func tick() {
        guard let session else { return }
        tp_pump(session)
        let names = [
            "Queued", "Checking files", "Finding the file list", "Downloading",
            "Finished", "Seeding", "Allocating", "Checking saved data",
        ]
        for item in items where !item.finished {
            var found = TPStatus()
            guard tp_status(session, item.id, &found) == 1 else { continue }
            let state = Int(found.state)
            let described = names.indices.contains(state) ? names[state] : "State \(state)"
            status[item.id] = DownloadStatus(
                state: item.paused ? "Paused" : waitingForWifi ? "Waiting for Wi-Fi" : described,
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
                save()
            }
            if found.finished == 1 {
                change(item.id) { $0.finished = true }
                // Finished torrents are not shared on unless asked for.
                if !sharing { tp_set_paused(session, item.id, 1) }
                status[item.id] = nil
                save()
            }
        }
        ticks += 1
        if ticks % 10 == 0 {
            tp_save_resume(session)
            save()
        }
        keepAwake()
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
            ScreenAwake.watching || (wanted && items.contains { !$0.finished && !held($0) })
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
