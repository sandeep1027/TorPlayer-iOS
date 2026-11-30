import SwiftUI
import TorPlayerCore

/// What the person has kept: watch progress, favourites and searches.
@MainActor
final class Saved: ObservableObject {
    private struct Contents: Codable {
        var progress: [String: WatchProgress] = [:]
        var favourites: [String] = []
        var searches: [String] = []
        var history: [String] = []
    }

    @Published private var contents = Contents() {
        didSet {
            guard let data = try? JSONEncoder().encode(contents) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }

    private let file: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        file = support.appendingPathComponent("saved.json")
        if let data = try? Data(contentsOf: file),
           let found = try? JSONDecoder().decode(Contents.self, from: data) {
            contents = found
        }
    }

    // MARK: Watch progress

    nonisolated static func key(_ id: String, _ video: Int) -> String { "\(id)/\(video)" }

    var progress: [String: WatchProgress] { contents.progress }

    func progress(_ id: String, _ video: Int) -> WatchProgress? {
        contents.progress[Saved.key(id, video)]
    }

    /// Called often while playing; small steps are not worth writing down.
    func record(_ key: String, seconds: Double, length: Double, final: Bool) {
        guard seconds > 0, length > 0 else { return }
        let old = contents.progress[key]
        if !final, let old, abs(old.seconds - seconds) < 5 { return }
        contents.progress[key] = WatchProgress(seconds: seconds, length: length, updated: now)
    }

    func mark(_ id: String, videos: [VideoEntry], watched: Bool) {
        var changed = contents.progress
        for video in videos {
            changed[Saved.key(id, video.index)] =
                watched ? WatchProgress(seconds: 1, length: 1, updated: now) : nil
        }
        contents.progress = changed
    }

    func clearProgress() { contents.progress = [:] }

    // MARK: Favourites

    func isFavourite(_ id: String) -> Bool { contents.favourites.contains(id) }

    func toggleFavourite(_ id: String) {
        if isFavourite(id) {
            contents.favourites.removeAll { $0 == id }
        } else {
            contents.favourites.append(id)
        }
    }

    /// Drops everything kept about a download that has been removed.
    func forget(_ id: String) {
        var changed = contents
        changed.favourites.removeAll { $0 == id }
        changed.progress = changed.progress.filter { !$0.key.hasPrefix(id + "/") }
        contents = changed
    }

    // MARK: Searches

    var searches: [String] { contents.searches }
    var history: [String] { contents.history }

    func isSavedSearch(_ query: String) -> Bool {
        contents.searches.contains { $0.caseInsensitiveCompare(query) == .orderedSame }
    }

    func toggleSearch(_ query: String) {
        if isSavedSearch(query) {
            contents.searches.removeAll { $0.caseInsensitiveCompare(query) == .orderedSame }
        } else {
            contents.searches.append(query)
        }
    }

    func remember(_ query: String) { contents.history = remembered(query, in: contents.history) }

    func clearHistory() { contents.history = [] }

    private var now: Int64 { Int64(Date().timeIntervalSince1970) }
}
