import Foundation

/// What a release or file name says about its contents.
public struct ReleaseName: Equatable, Sendable {
    /// The film or series title, without episode, year or quality tags.
    public let title: String
    public let season: Int?
    public let episode: Int?
    public let year: Int?
    /// "2160p", "1080p" and so on, or nil if the name does not say.
    public let resolution: String?
    public let hevc: Bool

    public var isSeries: Bool { season != nil || episode != nil }

    /// Groups spellings of the same series: case and punctuation are ignored.
    public var key: String {
        notWord.replacing(title.lowercased(), with: " ").trimmingCharacters(in: .whitespaces)
    }
}

private let notWord = Pattern("[^\\p{L}\\p{N}]+")
private let fileExtension = Pattern(
    "\\.(mkv|mp4|avi|mov|m4v|webm|ts|m2ts|wmv|mpe?g|srt|ass|torrent)$", ignoreCase: true
)
// A leading "[Group]" tag, as used by anime releases.
private let groupPrefix = Pattern("^\\s*\\[[^\\]]*\\]\\s*")
private let seasonEpisode = Pattern("\\bS(\\d{1,2})[ ._-]*E(\\d{1,3})", ignoreCase: true)
private let crossStyle = Pattern("\\b(\\d{1,2})x(\\d{2,3})\\b", ignoreCase: true)
private let seasonOnly = Pattern("\\b(?:S|Season[ ._]*)(\\d{1,2})\\b", ignoreCase: true)
// "Title - 07" with an optional version suffix, the usual anime numbering.
private let dashEpisode = Pattern("\\s-\\s(\\d{1,4})(?:v\\d)?(?=\\s|$|\\[|\\()")
private let yearPattern = Pattern("(?<![\\dA-Za-z])(19[3-9]\\d|20\\d\\d)(?![\\dA-Za-z])")
private let resolutionPattern = Pattern("\\b(2160p|1440p|1080p|720p|576p|480p|4k|uhd)\\b", ignoreCase: true)
private let hevcPattern = Pattern("\\b(x265|h[ .]?265|hevc)\\b", ignoreCase: true)
private let otherTag = Pattern(
    "\\b(bluray|blu-ray|bdrip|brrip|web-?dl|web-?rip|hdtv|hdrip|dvdrip|remux|x264|h[ .]?264|"
        + "proper|repack|extended|complete)\\b",
    ignoreCase: true
)
private let bracketTail = Pattern("[\\[({].*$")
private let spaces = Pattern("\\s+")

public func parseReleaseName(_ raw: String) -> ReleaseName {
    var name = raw.components(separatedBy: "/").last ?? raw
    name = groupPrefix.replacing(fileExtension.replacing(name, with: ""), with: "")
        .replacingOccurrences(of: "_", with: " ")
        .replacingOccurrences(of: ".", with: " ")

    let full = seasonEpisode.first(in: name) ?? crossStyle.first(in: name)
    let season = full == nil ? seasonOnly.first(in: name) : nil
    let dashed = full == nil ? dashEpisode.first(in: name) : nil
    // A year at the very start is part of the title, as in "1917".
    let year = yearPattern.all(in: name).last { $0.range.lowerBound > name.startIndex }
    let resolution = resolutionPattern.first(in: name)
    let hevc = hevcPattern.first(in: name)

    // The title ends where the first tag begins.
    let cut = [full, season, dashed, year, resolution, hevc, otherTag.first(in: name)]
        .compactMap { $0?.range.lowerBound }
        .min() ?? name.endIndex
    var title = bracketTail.replacing(String(name[..<cut]), with: "")
    title = spaces.replacing(title, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -:"))
    if title.isEmpty { title = name.trimmingCharacters(in: .whitespaces) }

    var found = resolution?.groups[0].lowercased()
    if found == "4k" || found == "uhd" { found = "2160p" }
    return ReleaseName(
        title: title,
        season: (full ?? season).flatMap { Int($0.groups[1]) },
        episode: full.flatMap { Int($0.groups[2]) } ?? dashed.flatMap { Int($0.groups[1]) },
        year: year.flatMap { Int($0.groups[0]) },
        resolution: found,
        hevc: hevc != nil
    )
}

// Filmed in a cinema, or an early screener copy.
private let poorCopy = Pattern(
    "\\b(cam|camrip|hdcam|hqcam|ts|hdts|telesync|tc|hdtc|telecine|scr|screener|dvdscr|workprint)\\b",
    ignoreCase: true
)

private func words(_ text: String) -> [String] { notWord.split(text.lowercased()) }

// 1080p suits most screens without the size of 2160p.
private func resolutionRank(_ resolution: String?) -> Int {
    switch resolution {
    case "1080p": return 5
    case "720p": return 4
    case "1440p": return 3
    case "2160p": return 2
    case nil: return 1
    default: return 0
    }
}

/// The film or episode among [results] that someone searching for [query] most
/// likely wants to watch, or nil when none is suitable.
///
/// A release must contain every word searched for, have someone seeding it and
/// not be a cinema recording. Among those, the title that is exactly what was
/// asked for wins, then a healthy swarm, a sensible size, the resolution and
/// finally the number of seeders.
public func bestMatch(_ results: [TorrentResult], query: String) -> TorrentResult? {
    let wanted = words(query)
    if wanted.isEmpty { return nil }
    let wantedTitle = parseReleaseName(query).key

    var best: (result: TorrentResult, rank: [Int])?
    for result in results {
        let plain = result.name.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ")
        guard result.isWatchable, result.seeders > 0, !poorCopy.matches(plain),
              Set(words(result.name)).isSuperset(of: wanted)
        else { continue }
        let release = parseReleaseName(result.name)
        let rank = [
            release.key == wantedTitle ? 1 : 0,
            result.seeders >= 10 ? 1 : 0,
            result.sizeBytes <= 20 * 1024 * 1024 * 1024 ? 1 : 0,
            resolutionRank(release.resolution),
            result.seeders,
        ]
        if best == nil || best!.rank.lexicographicallyPrecedes(rank) {
            best = (result, rank)
        }
    }
    return best?.result
}
