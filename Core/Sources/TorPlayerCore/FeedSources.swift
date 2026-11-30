import Foundation

private let rss = "application/rss+xml"

private let entities: [(Pattern, String)] = [
    (Pattern("&#0?38;|&amp;"), "&"),
    (Pattern("&#8211;|&#8212;"), "-"),
    (Pattern("&#8217;|&#0?39;|&apos;"), "'"),
    (Pattern("&#8220;|&#8221;|&quot;"), "\""),
    (Pattern("&lt;"), "<"),
    (Pattern("&gt;"), ">"),
]

public func unescapeEntities(_ value: String) -> String {
    entities.reduce(value) { text, entity in entity.0.replacing(text, with: entity.1) }
}

private func items(_ xml: String) -> [String] {
    Array(xml.components(separatedBy: "<item>").dropFirst())
}

private let magnetHref = Pattern("href=\"(magnet:\\?xt=urn:btih:[^\"]+)\"", ignoreCase: true)
private let btih = Pattern("urn:btih:([a-zA-Z0-9]+)")
private let titleTag = Pattern("<title>(.*?)</title>", dotAll: true)
private let pubDateTag = Pattern("<pubDate>(.*?)</pubDate>", dotAll: true)

public func parseRssItems(_ xml: String, source: SourceId) -> [TorrentResult] {
    items(xml).compactMap { item in
        guard let href = magnetHref.first(in: item)?.groups[1] else { return nil }
        let magnet = unescapeEntities(href)
        guard let hash = btih.first(in: magnet)?.groups[1].lowercased() else { return nil }
        return TorrentResult(
            infoHash: hash,
            name: unescapeEntities(titleTag.first(in: item)?.groups[1] ?? "Unknown Title"),
            source: source,
            magnet: magnet,
            added: parseUnixSeconds(pubDateTag.first(in: item)?.groups[1])
        )
    }
}

/// FitGirl repacks: a WordPress feed, with no swarm data in it.
public struct FitGirlSource: Source {
    private static let base = "https://fitgirl-repacks.site"
    private static let pageSize = 10
    private static let depth = 3

    public let id = SourceId.fitgirl
    public let label = "FitGirl"
    public let groups: Set<SourceGroup> = [.games]
    public let reportsHealth = false
    private let fetcher: any HttpFetcher

    public init(fetcher: any HttpFetcher) { self.fetcher = fetcher }

    // WordPress sorts by date unless orderby=relevance is present, so an older
    // exact match can sink below newer posts that merely mention the query.
    public func search(_ query: String) async throws -> [TorrentResult] {
        let first = try await page(query, 1)
        var results = parseRssItems(first, source: id)
        if items(first).count < Self.pageSize { return results }

        var seen = Set(results.map(\.infoHash))
        for number in 2...Self.depth {
            // A deeper page failing only narrows the search.
            guard let body = try? await page(query, number) else { continue }
            results += parseRssItems(body, source: id).filter { seen.insert($0.infoHash).inserted }
        }
        try Task.checkCancellation()
        return results
    }

    private func page(_ query: String, _ number: Int) async throws -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var url = q.isEmpty ? "\(Self.base)/feed/" : "\(Self.base)/?s=\(percentEncode(q))&feed=rss2&orderby=relevance"
        if number > 1 {
            url += q.isEmpty ? "?paged=\(number)" : "&paged=\(number)"
        }
        return try await fetchChecked(fetcher, url, accept: rss, name: "FitGirl feed")
    }
}

public struct NyaaSource: Source {
    private static let tags: [String: Pattern] = Dictionary(
        uniqueKeysWithValues: [
            "nyaa:infoHash", "title", "nyaa:size", "nyaa:seeders", "nyaa:leechers", "pubDate", "nyaa:categoryId",
        ].map { ($0, Pattern("<\($0)>(?:<!\\[CDATA\\[)?(.*?)(?:\\]\\]>)?</\($0)>", dotAll: true)) }
    )

    public let id = SourceId.nyaa
    public let label = "Nyaa"
    public let groups: Set<SourceGroup> = [.anime]
    public let reportsHealth = true
    private let fetcher: any HttpFetcher

    public init(fetcher: any HttpFetcher) { self.fetcher = fetcher }

    public func search(_ query: String) async throws -> [TorrentResult] {
        let url = "https://nyaa.si/?" + queryString([
            ("page", "rss"), ("q", query.trimmingCharacters(in: .whitespacesAndNewlines)), ("c", "0_0"), ("f", "0"),
        ])
        let body = try await fetchChecked(fetcher, url, accept: rss, name: "Nyaa")
        return items(body).compactMap { item in
            let hash = tag(item, "nyaa:infoHash").lowercased()
            let name = unescapeEntities(tag(item, "title"))
            guard !hash.isEmpty, !name.isEmpty else { return nil }
            // 1_x is anime and 4_x live action; the rest is not video.
            let category = tag(item, "nyaa:categoryId")
            return TorrentResult(
                infoHash: hash,
                name: name,
                sizeBytes: parseSize(tag(item, "nyaa:size")),
                seeders: Int(tag(item, "nyaa:seeders")) ?? 0,
                leechers: Int(tag(item, "nyaa:leechers")) ?? 0,
                source: id,
                magnet: buildMagnet(hash, name: name),
                added: parseUnixSeconds(tag(item, "pubDate")),
                videoCategory: category.hasPrefix("1_") || category.hasPrefix("4_")
            )
        }
    }

    private func tag(_ item: String, _ name: String) -> String {
        Self.tags[name]?.first(in: item)?.groups[1].trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
