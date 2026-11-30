import Foundation

private let json = "application/json"
private let hashPattern = Pattern("^[a-f0-9]{40}$")

public struct YtsSource: Source {
    public let id = SourceId.yts
    public let label = "YTS"
    public let groups: Set<SourceGroup> = [.movies]
    public let reportsHealth = true
    private let fetcher: any HttpFetcher
    private let hosts = ["yts.mx", "yts.am", "yts.rs"]

    public init(fetcher: any HttpFetcher) { self.fetcher = fetcher }

    public func search(_ query: String) async throws -> [TorrentResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let params = [("limit", "50"), q.isEmpty ? ("sort_by", "date_added") : ("query_term", q)]
        var last: Error = HttpError(0, "YTS unreachable")
        for host in hosts {
            do {
                let url = "https://\(host)/api/v2/list_movies.json?\(queryString(params))"
                return try map(try await fetchChecked(fetcher, url, accept: json, name: "YTS"))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                last = error
            }
        }
        throw last
    }

    private func map(_ body: String) throws -> [TorrentResult] {
        let root = JSONObject(try JSONObject.parse(body))
        guard let movies = root?.object("data")?.objects("movies") else { return [] }
        var out: [TorrentResult] = []
        for movie in movies {
            let base = movie.string("title_long") ?? movie.string("title") ?? "Unknown"
            let date = movie.long("date_uploaded_unix")
            for torrent in movie.objects("torrents") ?? [] {
                guard let hash = torrent.string("hash")?.lowercased() else { continue }
                let tag = [torrent.string("quality"), torrent.string("type")].compactMap { $0 }.joined(separator: " ")
                let name = tag.isEmpty ? base : "\(base) [\(tag)]"
                out.append(TorrentResult(
                    infoHash: hash,
                    name: name,
                    sizeBytes: torrent.long("size_bytes") ?? 0,
                    seeders: torrent.int("seeds") ?? 0,
                    leechers: torrent.int("peers") ?? 0,
                    source: id,
                    magnet: buildMagnet(hash, name: name),
                    added: date
                ))
            }
        }
        return out
    }
}

public struct PirateBaySource: Source {
    private static let api = "https://apibay.org"
    private static let zeroHash = String(repeating: "0", count: 40)

    public let id: SourceId
    public let label = "TPB"
    public let groups: Set<SourceGroup>
    public let reportsHealth = true
    private let fetcher: any HttpFetcher
    private let categories: Set<Int>
    private let browseURL: String

    public static func movies(_ fetcher: any HttpFetcher) -> PirateBaySource {
        PirateBaySource(
            id: .tpbMovies, groups: [.movies], fetcher: fetcher,
            categories: [201, 202, 207, 209], browseURL: "\(api)/precompiled/data_top100_207.json"
        )
    }

    public static func tv(_ fetcher: any HttpFetcher) -> PirateBaySource {
        PirateBaySource(
            id: .tpbTV, groups: [.tv], fetcher: fetcher,
            categories: [205, 208], browseURL: "\(api)/precompiled/data_top100_208.json"
        )
    }

    public func search(_ query: String) async throws -> [TorrentResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = q.isEmpty ? try await fetch(browseURL) : try await searchItems(q)
        return items.compactMap { item in
            if !q.isEmpty && !categories.contains(item.int("category") ?? -1) { return nil }
            return result(item)
        }
    }

    private func fetch(_ url: String) async throws -> [JSONObject] {
        let body = try await fetchChecked(fetcher, url, accept: json, name: "Pirate Bay")
        let list = (try? JSONObject.parse(body)) as? [Any]
        return list?.compactMap { JSONObject($0) } ?? []
    }

    private func searchItems(_ q: String) async throws -> [JSONObject] {
        let url = "\(Self.api)/q.php?q=\(percentEncode(q))"
        let first = try await fetch(url)
        // apibay answers an empty search with one placeholder row instead of [].
        guard first.count == 1, first[0].string("id") == "0" else { return first }
        return try await fetch("\(url)&cat=0")
    }

    private func result(_ item: JSONObject) -> TorrentResult? {
        guard let hash = item.string("info_hash")?.lowercased(),
              hash != Self.zeroHash, item.string("id") != "0"
        else { return nil }
        let name = item.string("name") ?? "Unknown"
        return TorrentResult(
            infoHash: hash,
            name: name,
            sizeBytes: item.long("size") ?? 0,
            seeders: item.int("seeders") ?? 0,
            leechers: item.int("leechers") ?? 0,
            numFiles: item.int("num_files").flatMap { $0 > 0 ? $0 : nil },
            source: id,
            magnet: buildMagnet(hash, name: name),
            added: item.long("added")
        )
    }
}

public struct BitTorrentedSource: Source {
    private static let base = "https://bittorrented.com"

    public let id = SourceId.bittorrented
    public let label = "BitTorrented"
    public let groups: Set<SourceGroup> = [.movies, .tv]
    public let reportsHealth = true
    private let fetcher: any HttpFetcher

    public init(fetcher: any HttpFetcher) { self.fetcher = fetcher }

    public func search(_ query: String) async throws -> [TorrentResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // The service wants at least three characters.
        guard q.count >= 3 else { return [] }
        let url = "\(Self.base)/api/search/torrents?" + queryString([
            ("q", q), ("type", "video"), ("limit", "50"), ("sortBy", "seeders"), ("sortOrder", "desc"),
        ])
        let body = try await fetchChecked(fetcher, url, accept: json, name: "BitTorrented")
        guard let rows = JSONObject(try JSONObject.parse(body))?.objects("results") else { return [] }
        return rows.compactMap { row in
            guard let hash = row.string("torrent_infohash")?.lowercased(), hashPattern.matches(hash) else {
                return nil
            }
            let name = row.string("torrent_name") ?? hash
            return TorrentResult(
                infoHash: hash,
                name: name,
                sizeBytes: row.long("torrent_total_size") ?? 0,
                seeders: row.int("torrent_seeders") ?? 0,
                leechers: row.int("torrent_leechers") ?? 0,
                numFiles: row.int("torrent_file_count"),
                source: id,
                magnet: buildMagnet(hash, name: name),
                added: parseUnixSeconds(row.string("torrent_created_at"))
            )
        }
    }
}

public struct SubsPleaseSource: Source {
    private static let api = "https://subsplease.org/api/"
    private static let preferred = ["1080", "720", "480"]
    private static let sizeInMagnet = Pattern("[?&]xl=(\\d+)")

    public let id = SourceId.subsplease
    public let label = "SubsPlease"
    public let groups: Set<SourceGroup> = [.anime]
    public let reportsHealth = false
    private let fetcher: any HttpFetcher

    public init(fetcher: any HttpFetcher) { self.fetcher = fetcher }

    public func search(_ query: String) async throws -> [TorrentResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var params = [("tz", "UTC")]
        if q.isEmpty {
            params.append(("f", "latest"))
        } else {
            params.append(("f", "search"))
            params.append(("s", q))
        }
        let url = "\(Self.api)?\(queryString(params))"
        let body = try await fetchChecked(fetcher, url, accept: json, name: "SubsPlease")
        guard let root = JSONObject(try JSONObject.parse(body)) else { return [] }
        // Dictionaries have no order of their own, so give them one.
        return root.raw.keys.sorted().compactMap { key in
            guard let entry = root.object(key),
                  let downloads = entry.objects("downloads"),
                  let best = pickBest(downloads),
                  let magnet = best.string("magnet"),
                  let parsed = parseMagnet(magnet)
            else { return nil }
            let show = entry.string("show") ?? "Unknown"
            let episode = entry.string("episode").map { " - \($0)" } ?? ""
            let resolution = best.string("res") ?? "?"
            let size = Self.sizeInMagnet.first(in: magnet).flatMap { Int64($0.groups[1]) } ?? 0
            return TorrentResult(
                infoHash: parsed.infoHash,
                name: "\(show)\(episode) [\(resolution)p]",
                sizeBytes: size,
                source: id,
                magnet: parsed.magnet,
                added: parseUnixSeconds(entry.string("release_date"))
            )
        }
    }

    private func pickBest(_ downloads: [JSONObject]) -> JSONObject? {
        for resolution in Self.preferred {
            if let found = downloads.first(where: { $0.string("res") == resolution && $0.string("magnet") != nil }) {
                return found
            }
        }
        return downloads.first { $0.string("magnet") != nil }
    }
}

/// EZTV's API has no text query: limit, page and imdb_id are the only inputs it
/// honours. Match the query against a cached recent index, then ask for the
/// matched shows by imdb_id to get their whole catalogue.
public actor EztvSource: Source {
    private static let api = "https://eztvx.to/api/get-torrents"
    private static let pageLimit = 100
    private static let indexPages = 10
    private static let maxShows = 2
    private static let maxResults = 100
    private static let indexLife: TimeInterval = 5 * 60

    public nonisolated let id = SourceId.eztv
    public nonisolated let label = "EZTV"
    public nonisolated let groups: Set<SourceGroup> = [.tv]
    public nonisolated let reportsHealth = true
    private let fetcher: any HttpFetcher
    private var index: (at: Date, rows: [TorrentRow])?
    private var loading: Task<[TorrentRow], Error>?

    /// One row of the index, with the text a query is matched against.
    private struct TorrentRow: Sendable {
        let haystack: String
        let imdbId: String
        let result: TorrentResult
    }

    public init(fetcher: any HttpFetcher) { self.fetcher = fetcher }

    public func search(_ query: String) async throws -> [TorrentResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            return unique(try await Self.page(fetcher, [("page", "1")]))
        }
        let tokens = q.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let matches: @Sendable (TorrentRow) -> Bool = { row in tokens.allSatisfy { row.haystack.contains($0) } }

        let hits = try await recentIndex().filter(matches)
        var shows: [String] = []
        for row in hits where !row.imdbId.isEmpty && row.imdbId != "0" && !shows.contains(row.imdbId) {
            shows.append(row.imdbId)
            if shows.count == Self.maxShows { break }
        }

        var catalogue: [TorrentRow] = []
        for show in shows {
            // One show failing narrows the results; it does not fail the search.
            let rows = (try? await Self.page(fetcher, [("page", "1"), ("imdb_id", show)])) ?? []
            catalogue += rows.filter(matches)
        }
        try Task.checkCancellation()
        let sorted = unique(hits + catalogue).stableSorted { $0.seeders > $1.seeders }
        return Array(sorted.prefix(Self.maxResults))
    }

    private func recentIndex() async throws -> [TorrentRow] {
        if let index, Date().timeIntervalSince(index.at) < Self.indexLife { return index.rows }
        // Searches that arrive together share one download of the index.
        if let loading { return try await loading.value }
        let fetcher = self.fetcher
        let task = Task { () throws -> [TorrentRow] in
            // Page 1 decides whether the source is reachable at all; deeper
            // pages only widen the window, so one failing narrows the search.
            let first = try await Self.page(fetcher, [("page", "1")])
            let deeper = await withTaskGroup(of: (Int, [TorrentRow]).self) { group in
                for number in 2...Self.indexPages {
                    group.addTask {
                        (number, (try? await Self.page(fetcher, [("page", "\(number)")])) ?? [])
                    }
                }
                var pages: [(Int, [TorrentRow])] = []
                for await page in group { pages.append(page) }
                return pages.sorted { $0.0 < $1.0 }.flatMap { $0.1 }
            }
            return first + deeper
        }
        loading = task
        defer { loading = nil }
        let rows = try await task.value
        index = (Date(), rows)
        return rows
    }

    private static func page(_ fetcher: any HttpFetcher, _ params: [(String, String)]) async throws -> [TorrentRow] {
        let url = "\(api)?" + queryString([("limit", "\(pageLimit)")] + params)
        let body = try await fetchChecked(fetcher, url, accept: json, name: "EZTV")
        let rows = JSONObject(try JSONObject.parse(body))?.objects("torrents") ?? []
        return rows.compactMap { row in
            guard let hash = row.string("hash")?.lowercased() else { return nil }
            let name = row.string("title") ?? row.string("filename") ?? hash
            let result = TorrentResult(
                infoHash: hash,
                name: name,
                sizeBytes: row.long("size_bytes") ?? 0,
                seeders: row.int("seeds") ?? 0,
                leechers: row.int("peers") ?? 0,
                source: .eztv,
                magnet: row.string("magnet_url") ?? buildMagnet(hash, name: name),
                added: row.long("date_released_unix")
            )
            return TorrentRow(
                haystack: "\(row.string("title") ?? "") \(row.string("filename") ?? "")".lowercased(),
                imdbId: row.string("imdb_id")?.trimmingCharacters(in: .whitespaces) ?? "",
                result: result
            )
        }
    }

    private func unique(_ rows: [TorrentRow]) -> [TorrentResult] {
        var seen = Set<String>()
        return rows.map(\.result).filter { seen.insert($0.infoHash).inserted }
    }
}
