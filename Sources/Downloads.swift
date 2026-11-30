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
    /// The biggest file, relative to the downloads folder, once finished.
    var file: String?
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

@MainActor
final class Downloads: ObservableObject {
    @Published private(set) var items: [DownloadItem] = []
    @Published private(set) var status: [String: DownloadStatus] = [:]
    @Published var notice = ""

    private var session: OpaquePointer?
    private var ticking: Task<Void, Never>?
    private var ticks = 0

    private nonisolated static func directory(_ base: FileManager.SearchPathDirectory, _ name: String) -> URL {
        let url = FileManager.default.urls(for: base, in: .userDomainMask)[0]
            .appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Visible in the Files app, so that other players can open what is here.
    let folder = Downloads.directory(.documentDirectory, "Downloads")
    private let support = Downloads.directory(.applicationSupportDirectory, "Torrents")
    private var list: URL { support.appendingPathComponent("downloads.json") }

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
        for item in items where !item.finished {
            addToEngine(item)
        }
        ticking = Task {
            while !Task.isCancelled {
                tick()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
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
            id: parsed.infoHash, name: cleanText(name ?? parsed.name), magnet: parsed.magnet
        )
        guard addToEngine(item) else { return notice }
        items.insert(item, at: 0)
        save()
        return "Added to Downloads."
    }

    func contains(_ id: String) -> Bool { items.contains { $0.id == id } }

    func setPaused(_ item: DownloadItem, _ paused: Bool) {
        change(item.id) { $0.paused = paused }
        if let session { tp_set_paused(session, item.id, paused ? 1 : 0) }
        save()
        keepAwake()
    }

    func remove(_ item: DownloadItem, deleteFiles: Bool) {
        if let session { tp_remove(session, item.id, deleteFiles ? 1 : 0) }
        // A finished download is no longer in the engine after a restart.
        if deleteFiles, let file = item.file, let top = file.split(separator: "/").first, top != "..", top != "." {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(String(top)))
        }
        items.removeAll { $0.id == item.id }
        status[item.id] = nil
        save()
        keepAwake()
    }

    func location(of item: DownloadItem) -> URL? {
        guard let file = item.file else { return nil }
        let url = folder.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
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

    @discardableResult
    private func addToEngine(_ item: DownloadItem) -> Bool {
        guard let session else { return false }
        var reason = [CChar](repeating: 0, count: 256)
        if tp_add(session, item.id, item.magnet, item.paused ? 1 : 0, &reason, 256) == 1 { return true }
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
            status[item.id] = DownloadStatus(
                state: item.paused ? "Paused" : names.indices.contains(state) ? names[state] : "State \(state)",
                progress: Double(found.progress),
                downloaded: found.downloaded,
                rate: Int64(found.downloadRate),
                peers: Int(found.peers),
                error: text(found.error)
            )
            if found.hasMetadata == 1 {
                let name = cleanText(text(found.name))
                if found.total > 0 { change(item.id) { $0.name = name; $0.total = found.total } }
            }
            if found.finished == 1 && found.hasMetadata == 1 {
                var path = [CChar](repeating: 0, count: 1024)
                var file: String?
                if tp_largest_file(session, item.id, &path, 1024) == 1 {
                    let full = String(cString: path)
                    if full.hasPrefix(folder.path + "/") { file = String(full.dropFirst(folder.path.count + 1)) }
                }
                // Finished torrents are paused rather than shared on.
                tp_set_paused(session, item.id, 1)
                change(item.id) { $0.finished = true; $0.file = file }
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

    /// iOS stops the app soon after the screen locks, so stay awake while downloading.
    private func keepAwake() {
        UIApplication.shared.isIdleTimerDisabled =
            ScreenAwake.watching || items.contains { !$0.finished && !$0.paused }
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
