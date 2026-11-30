import Foundation

/// Files that Apple's player opens. It brings AirPlay and picture in picture.
public let appleVideoTypes: Set<String> = ["mp4", "mov", "m4v"]

/// Every kind of file offered for playing.
public let videoTypes: Set<String> = appleVideoTypes.union([
    "mkv", "avi", "webm", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg", "ogv", "ogm", "3gp", "vob",
])

public func isVideoPath(_ path: String) -> Bool {
    guard let dot = path.lastIndex(of: ".") else { return false }
    return videoTypes.contains(path[path.index(after: dot)...].lowercased())
}

/// A video inside a torrent.
public struct VideoEntry: Codable, Equatable, Sendable, Identifiable {
    /// Its place in the torrent's file list.
    public let index: Int
    /// Relative to the downloads folder.
    public let path: String
    public let size: Int64

    public var id: Int { index }
    public var name: String { path.components(separatedBy: "/").last ?? path }

    public init(index: Int, path: String, size: Int64) {
        self.index = index
        self.path = path
        self.size = size
    }
}

private let sampleName = Pattern("(^|[^\\p{L}])sample([^\\p{L}]|$)", ignoreCase: true)

/// The videos worth offering, in watching order. Small samples that come with
/// many releases are left out unless there is nothing else.
public func videosToOffer(_ files: [VideoEntry]) -> [VideoEntry] {
    let videos = files.filter { isVideoPath($0.path) }
    let biggest = videos.map(\.size).max() ?? 0
    let real = videos.filter { !(sampleName.matches($0.name) && $0.size < biggest / 4) }
    return real.sorted { $0.path.compare($1.path, options: [.numeric, .caseInsensitive]) == .orderedAscending }
}

/// How far someone got in a video.
public struct WatchProgress: Codable, Equatable, Sendable {
    public var seconds: Double
    public var length: Double
    /// Unix seconds.
    public var updated: Int64

    public init(seconds: Double, length: Double, updated: Int64) {
        self.seconds = seconds
        self.length = length
        self.updated = updated
    }

    public var fraction: Double { length > 0 ? min(max(seconds / length, 0), 1) : 0 }

    /// Only the end credits are left.
    public var watched: Bool { fraction >= 0.92 }

    /// Where to carry on from: the start if barely begun or already seen.
    public var resumeAt: Double { watched || seconds < 30 ? 0 : seconds }
}

/// Finished things that belong to one show, or a single film.
public struct Shelf<Item>: Identifiable {
    public let id: String
    public let title: String
    public let series: Bool
    public var items: [Item]
}

/// Puts the episodes of a series together, keeping the order in which each show
/// or film first appears. Episodes are sorted by season and number.
public func shelves<Item>(_ items: [Item], name: (Item) -> String) -> [Shelf<Item>] {
    var result: [Shelf<Item>] = []
    var places: [String: Int] = [:]
    for (number, item) in items.enumerated() {
        let release = parseReleaseName(name(item))
        if release.isSeries, !release.key.isEmpty {
            let key = "series:" + release.key
            if let place = places[key] {
                result[place].items.append(item)
            } else {
                places[key] = result.count
                result.append(Shelf(id: key, title: release.title, series: true, items: [item]))
            }
        } else {
            result.append(Shelf(id: "single:\(number)", title: release.title, series: false, items: [item]))
        }
    }
    for place in result.indices where result[place].series {
        result[place].items.sort {
            let a = parseReleaseName(name($0))
            let b = parseReleaseName(name($1))
            return (a.season ?? 0, a.episode ?? 0) < (b.season ?? 0, b.episode ?? 0)
        }
    }
    return result
}

/// The list of past searches with [query] put first.
public func remembered(_ query: String, in history: [String], limit: Int = 20) -> [String] {
    let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if wanted.isEmpty { return history }
    let others = history.filter { $0.caseInsensitiveCompare(wanted) != .orderedSame }
    return Array(([wanted] + others).prefix(limit))
}

/// Of the downloads waiting to run, in order, those that have to wait because
/// only [limit] may run at once. A limit of 0 means none.
public func beyondLimit(_ waiting: [String], limit: Int) -> Set<String> {
    limit > 0 ? Set(waiting.dropFirst(limit)) : []
}
