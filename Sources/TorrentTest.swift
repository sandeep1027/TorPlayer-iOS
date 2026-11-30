import SwiftUI
import TorPlayerCore
import UIKit

/// Drives the test torrent: a freely licensed film made to be shared.
@MainActor
final class TorrentTest: ObservableObject {
    /// Big Buck Bunny, (c) Blender Foundation, Creative Commons Attribution.
    private static let magnet = buildMagnet("dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c", name: "Big Buck Bunny")

    struct Snapshot {
        let name: String
        let state: String
        let progress: Double
        let downloaded: Int64
        let total: Int64
        let rate: Int64
        let peers: Int
        let seeds: Int
        let finished: Bool
        let error: String
    }

    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var message = ""
    @Published private(set) var video: URL?

    let version = String(cString: tp_version())
    private var session: OpaquePointer?
    private var polling: Task<Void, Never>?

    private var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TorrentTest", isDirectory: true)
    }

    var running: Bool { polling != nil }

    /// Carries on with a download that was begun earlier.
    func resumeIfStarted() {
        if UserDefaults.standard.bool(forKey: "torrentTestStarted") { start() }
    }

    func start() {
        guard polling == nil else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if session == nil { session = tp_create(folder.path) }
        guard let session else {
            message = "The torrent engine did not start."
            return
        }
        var reason = [CChar](repeating: 0, count: 256)
        guard tp_add_magnet(session, Self.magnet, &reason, 256) == 1 else {
            message = "Could not add the torrent: \(String(cString: reason))"
            return
        }
        UserDefaults.standard.set(true, forKey: "torrentTestStarted")
        message = ""
        // iOS stops the app soon after the screen locks, so keep it awake.
        UIApplication.shared.isIdleTimerDisabled = true
        polling = Task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func remove() {
        polling?.cancel()
        polling = nil
        if let session { tp_remove(session, 1) }
        UserDefaults.standard.set(false, forKey: "torrentTestStarted")
        UIApplication.shared.isIdleTimerDisabled = false
        snapshot = nil
        video = nil
        message = "Removed."
    }

    private func refresh() {
        guard let session else { return }
        var status = TPStatus()
        guard tp_status(session, &status) == 1 else { return }
        let names = [
            "Queued", "Checking files", "Finding the file list", "Downloading",
            "Finished", "Seeding", "Allocating", "Checking saved data",
        ]
        let state = Int(status.state)
        snapshot = Snapshot(
            name: text(status.name),
            state: names.indices.contains(state) ? names[state] : "State \(state)",
            progress: Double(status.progress),
            downloaded: status.downloaded,
            total: status.total,
            rate: Int64(status.downloadRate),
            peers: Int(status.peers),
            seeds: Int(status.seeds),
            finished: status.finished == 1 && status.hasMetadata == 1,
            error: text(status.error)
        )
        if snapshot?.finished == true {
            UIApplication.shared.isIdleTimerDisabled = false
            var path = [CChar](repeating: 0, count: 1024)
            if video == nil, tp_largest_file(session, &path, 1024) == 1 {
                video = URL(fileURLWithPath: String(cString: path))
            }
        }
    }

    /// A fixed-size C string, which Swift sees as a tuple of characters.
    private func text<T>(_ characters: T) -> String {
        withUnsafeBytes(of: characters) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
