import Foundation

// Watch rules that queue new matches, feeds, and transfer statistics.

private let notWords = Pattern("[^\\p{L}\\p{N}]+")
private let separators = Pattern("[\\s,]+")

/// Each argument is a list of words separated by commas or spaces, matched whole
/// and without regard to case, so excluding "cam" does not reject "Camelot". A
/// title must contain every [include] word, no [exclude] word, and at least one
/// [quality] word when any are given.
public func matchesTitle(_ title: String, include: String = "", exclude: String = "", quality: String = "") -> Bool {
    let haystack = Set(notWords.split(title.lowercased()))
    func present(_ word: String) -> Bool {
        let parts = notWords.split(word)
        return !parts.isEmpty && parts.allSatisfy { haystack.contains($0) }
    }
    func words(_ text: String) -> [String] { separators.split(text.lowercased()) }
    let wanted = words(quality)
    return words(include).allSatisfy(present) && !words(exclude).contains(where: present)
        && (wanted.isEmpty || wanted.contains(where: present))
}

public struct WatchRule: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var query = ""
    public var feedUrl = ""
    public var minSeeders = 1
    /// A search category by name: all, games, movies, tv or anime.
    public var category = "all"
    public var enabled = true
    public var intervalMinutes = 60
    /// Unix seconds.
    public var lastChecked: Int64 = 0
    public var seen: [String] = []
    public var includeWords = ""
    public var excludeWords = ""
    public var quality = ""
    /// Set when following a series: only new episodes of it are queued.
    public var seriesKey = ""
    /// The episode, as `episodeOrder`, that the following started from.
    public var afterEpisode = 0

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    public func accepts(_ title: String) -> Bool {
        matchesTitle(title, include: includeWords, exclude: excludeWords, quality: quality)
    }

    public func isDue(_ now: Int64) -> Bool {
        enabled && now - lastChecked >= Int64(max(intervalMinutes, 15)) * 60
    }
}

/// Orders episodes across seasons; anime without seasons counts as season 0.
public func episodeOrder(_ season: Int?, _ episode: Int) -> Int { (season ?? 0) * 10_000 + episode }

public func episodeLabel(_ season: Int?, _ episode: Int?) -> String {
    func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
    if let season, let episode { return "S\(two(season))E\(two(episode))" }
    if let episode { return "Episode \(episode)" }
    if let season { return "Season \(season)" }
    return ""
}

/// The marker a watch rule keeps for an episode it has already queued.
public func episodeMarker(_ order: Int) -> String { "episode:\(order)" }

/// The best release, meaning the most seeders, of each episode of the series that
/// comes after [after] and is not in [taken]. Season packs and other series are
/// ignored.
public func pickNewEpisodes(
    _ results: [TorrentResult], seriesKey: String, after: Int, taken: Set<String>
) -> [(order: Int, result: TorrentResult)] {
    var best: [Int: TorrentResult] = [:]
    for result in results {
        let name = parseReleaseName(result.name)
        guard let episode = name.episode, name.key == seriesKey else { continue }
        let order = episodeOrder(name.season, episode)
        if order <= after || taken.contains(episodeMarker(order)) { continue }
        if let current = best[order], current.seeders >= result.seeders { continue }
        best[order] = result
    }
    return best.keys.sorted().map { ($0, best[$0]!) }
}

public struct FeedItem: Equatable, Sendable {
    public let title: String
    public let magnet: String
    public let infoHash: String
}

private let feedBlock = Pattern("<(item|entry)[\\s\\S]*?</\\1>", ignoreCase: true)
private let feedTitle = Pattern("<title[^>]*>([\\s\\S]*?)</title>", ignoreCase: true)
private let feedMagnet = Pattern("magnet:\\?[^\"'<>\\s]+", ignoreCase: true)
private let anyTag = Pattern("<[^>]+>")

/// The magnet links of an RSS or Atom feed.
public func parseFeed(_ xml: String) -> [FeedItem] {
    feedBlock.all(in: xml).compactMap { match in
        let body = unescapeEntities(match.groups[0])
        guard let magnet = feedMagnet.first(in: body)?.groups[0], let parsed = parseMagnet(magnet) else {
            return nil
        }
        var title = unescapeEntities(feedTitle.first(in: body)?.groups[1] ?? "")
        title = title.replacingOccurrences(of: "<![CDATA[", with: "").replacingOccurrences(of: "]]>", with: "")
        title = cleanText(anyTag.replacing(title, with: " "))
        if title == "Untitled" { title = parsed.name }
        return FeedItem(title: title, magnet: magnet, infoHash: parsed.infoHash)
    }
}

/// Bytes moved: torrent traffic both ways, and direct (debrid) downloads.
public struct Traffic: Codable, Equatable, Sendable {
    public var downloaded: Int64
    public var uploaded: Int64
    public var direct: Int64

    public init(downloaded: Int64 = 0, uploaded: Int64 = 0, direct: Int64 = 0) {
        self.downloaded = downloaded
        self.uploaded = uploaded
        self.direct = direct
    }

    public static func + (a: Traffic, b: Traffic) -> Traffic {
        Traffic(downloaded: a.downloaded + b.downloaded, uploaded: a.uploaded + b.uploaded, direct: a.direct + b.direct)
    }

    public var isEmpty: Bool { downloaded == 0 && uploaded == 0 && direct == 0 }
}

public struct Statistics: Codable, Equatable, Sendable {
    /// The day counting began, as yyyy-mm-dd.
    public var since: String
    public var total: Traffic
    /// The last 30 days that had traffic.
    public var days: [String: Traffic]

    public init(since: String, total: Traffic = Traffic(), days: [String: Traffic] = [:]) {
        self.since = since
        self.total = total
        self.days = days
    }

    public mutating func add(_ moved: Traffic, on day: String) {
        if moved.isEmpty { return }
        total = total + moved
        days[day] = (days[day] ?? Traffic()) + moved
        for old in days.keys.sorted().dropLast(30) { days[old] = nil }
    }

    /// Traffic on the days from [first] onwards.
    public func since(day first: String) -> Traffic {
        days.filter { $0.key >= first }.values.reduce(Traffic(), +)
    }
}
