import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The online services that need the person's own key: The Movie Database,
// OpenSubtitles and the debrid providers.

/// A request that may carry a method and a body.
public struct WebRequest: Sendable {
    public let url: String
    public var method: String
    public var headers: [String: String]
    public var body: String?

    public init(_ url: String, method: String = "GET", headers: [String: String] = [:], body: String? = nil) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
    }
}

public protocol WebClient: Sendable {
    func send(_ request: WebRequest) async throws -> HttpResponse
}

public struct URLSessionClient: WebClient {
    public init() {}

    public func send(_ request: WebRequest) async throws -> HttpResponse {
        guard let address = URL(string: request.url) else { throw HttpError(0, "Bad address", fatal: true) }
        var made = URLRequest(url: address, timeoutInterval: 30)
        made.httpMethod = request.method
        made.httpBody = request.body.map { Data($0.utf8) }
        for (name, value) in request.headers { made.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: made)
        guard let http = response as? HTTPURLResponse else { throw HttpError(0, "No response") }
        return HttpResponse(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
    }
}

// MARK: The Movie Database

/// Film or series details.
public struct MediaInfo: Codable, Equatable, Sendable {
    public let title: String
    public let year: String
    public let overview: String
    /// Average vote out of 10; 0 when there are no votes.
    public let rating: Double
    public let posterUrl: String?
}

/// One episode and the day it airs, as yyyy-mm-dd.
public struct AiringEpisode: Equatable, Sendable {
    public let season: Int
    public let episode: Int
    public let name: String
    public let airDate: String
}

/// A series, whether it is still being made, and its coming episodes.
public struct ShowSchedule: Equatable, Sendable {
    public let name: String
    public let status: String
    public let episodes: [AiringEpisode]
}

private let tmdbApi = "https://api.themoviedb.org/3"
private let tmdbImages = "https://image.tmdb.org/t/p/w342"

private func object(_ body: String) -> JSONObject? {
    JSONObject(try? JSONObject.parse(body))
}

public func parseTmdbSearch(_ body: String) -> MediaInfo? {
    guard let first = object(body)?.objects("results")?.first,
          let title = first.string("title") ?? first.string("name")
    else { return nil }
    let date = first.string("release_date") ?? first.string("first_air_date") ?? ""
    let poster = first.string("poster_path").flatMap { $0.hasPrefix("/") ? tmdbImages + $0 : nil }
    return MediaInfo(
        title: title,
        year: String(date.prefix(4)),
        overview: first.string("overview") ?? "",
        rating: first.string("vote_average").flatMap { Double($0) } ?? 0,
        posterUrl: poster
    )
}

/// The id of the series named [title], ignoring punctuation, or of the first result.
public func pickTmdbShow(_ body: String, title: String) -> Int? {
    func plain(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
    let results = object(body)?.objects("results") ?? []
    let wanted = plain(title)
    let match = results.first {
        plain($0.string("name") ?? "") == wanted || plain($0.string("original_name") ?? "") == wanted
    } ?? results.first
    return match?.int("id")
}

public func parseTmdbSeason(_ body: String) -> [AiringEpisode] {
    let episodes = object(body)?.objects("episodes") ?? []
    return episodes.compactMap { item -> AiringEpisode? in
        guard let date = item.string("air_date"), let episode = item.int("episode_number"),
              let season = item.int("season_number")
        else { return nil }
        return AiringEpisode(season: season, episode: episode, name: item.string("name") ?? "", airDate: date)
    }
    .sorted { ($0.airDate, $0.episode) < ($1.airDate, $1.episode) }
}

/// Uses the person's own TMDB credential: either the short API key or the long
/// "API Read Access Token".
public struct TmdbClient: Sendable {
    private let web: any WebClient
    private let key: String

    public init(web: any WebClient, credential: String) {
        self.web = web
        key = credential.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func get(_ path: String, _ query: [(String, String)] = []) async throws -> String {
        let token = key.count > 60
        let all = query + (token ? [] : [("api_key", key)])
        var headers = ["Accept": "application/json"]
        if token { headers["Authorization"] = "Bearer \(key)" }
        let url = tmdbApi + path + (all.isEmpty ? "" : "?" + queryString(all))
        let response = try await web.send(WebRequest(url, headers: headers))
        guard response.ok else { throw HttpError(response.status, "TMDB returned \(response.status)") }
        return response.body
    }

    public func find(_ name: ReleaseName) async throws -> MediaInfo? {
        guard !key.isEmpty, !name.title.isEmpty else { return nil }
        var query = [("query", name.title)]
        // For a series the year in a release name is often not the first one.
        if let year = name.year, !name.isSeries { query.append(("year", String(year))) }
        return parseTmdbSearch(try await get(name.isSeries ? "/search/tv" : "/search/movie", query))
    }

    /// The episodes of a series that air on or after [since] (yyyy-mm-dd). Nil
    /// when TMDB does not know the series.
    public func schedule(_ title: String, since: String) async throws -> ShowSchedule? {
        guard !key.isEmpty, !title.isEmpty else { return nil }
        let found = try await get("/search/tv", [("query", title)])
        guard let id = pickTmdbShow(found, title: title),
              let details = object(try await get("/tv/\(id)")), let name = details.string("name")
        else { return nil }
        // Only the season on air has dates worth listing.
        var season = details.object("next_episode_to_air")?.int("season_number")
        if season == nil, let last = details.object("last_episode_to_air"),
           (last.string("air_date") ?? "") >= since {
            season = last.int("season_number")
        }
        var episodes: [AiringEpisode] = []
        if let season {
            episodes = parseTmdbSeason(try await get("/tv/\(id)/season/\(season)"))
                .filter { $0.airDate >= since }
        }
        return ShowSchedule(name: name, status: details.string("status") ?? "", episodes: episodes)
    }
}

// MARK: OpenSubtitles

public struct SubtitleResult: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let title: String
    public let fileName: String
    public let language: String
    public let release: String
    public let downloads: Int
}

public func parseSubtitleSearch(_ body: String, language: String) -> [SubtitleResult] {
    let data = object(body)?.objects("data") ?? []
    return data.compactMap { item -> SubtitleResult? in
        guard let attributes = item.object("attributes"), let file = attributes.objects("files")?.first,
              let id = file.long("file_id"), id > 0
        else { return nil }
        return SubtitleResult(
            id: id,
            title: attributes.object("feature_details")?.string("title") ?? item.string("id") ?? "",
            fileName: file.string("file_name") ?? "",
            language: attributes.string("language") ?? language,
            release: attributes.string("release") ?? "",
            downloads: attributes.int("download_count") ?? 0
        )
    }
}

public struct SubtitleClient: Sendable {
    private static let base = "https://api.opensubtitles.com/api/v1"
    private let web: any WebClient
    private let key: String

    public init(web: any WebClient, key: String) {
        self.web = web
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var headers: [String: String] {
        ["Api-Key": key, "User-Agent": "TorPlayer v1.0", "Accept": "application/json"]
    }

    public func search(_ query: String, language: String) async throws -> [SubtitleResult] {
        let url = Self.base + "/subtitles?" + queryString([
            ("query", query), ("languages", language),
            ("order_by", "download_count"), ("order_direction", "desc"),
        ])
        let response = try await web.send(WebRequest(url, headers: headers))
        guard response.ok else { throw HttpError(response.status, "OpenSubtitles returned \(response.status)") }
        return parseSubtitleSearch(response.body, language: language)
    }

    /// The text of a subtitle file.
    public func download(_ result: SubtitleResult) async throws -> String {
        var post = headers
        post["Content-Type"] = "application/json"
        let answer = try await web.send(WebRequest(
            Self.base + "/download", method: "POST", headers: post, body: "{\"file_id\":\(result.id)}"
        ))
        guard answer.ok else { throw HttpError(answer.status, "OpenSubtitles returned \(answer.status)") }
        guard let link = object(answer.body)?.string("link"), link.hasPrefix("https://") else {
            throw HttpError(0, "OpenSubtitles gave no download link")
        }
        let file = try await web.send(WebRequest(link))
        guard file.ok else { throw HttpError(file.status, "The subtitle file returned \(file.status)") }
        return file.body
    }
}
