import Foundation
import XCTest
@testable import TorPlayerCore

/// Answers by the end of the address, and remembers what was asked.
private final class FakeWeb: WebClient, @unchecked Sendable {
    private let answers: [String: String]
    private(set) var asked: [WebRequest] = []

    init(_ answers: [String: String]) { self.answers = answers }

    func send(_ request: WebRequest) async throws -> HttpResponse {
        asked.append(request)
        let path = request.url.split(separator: "?").first.map(String.init) ?? ""
        for (end, body) in answers where path.hasSuffix(end) {
            return HttpResponse(status: 200, body: body)
        }
        return HttpResponse(status: 404, body: "{}")
    }
}

private let sample = String(repeating: "a", count: 40)

final class ServiceTests: XCTestCase {
    func testReadsAFilmFromTmdb() async throws {
        let web = FakeWeb(["/search/movie": #"{"results":[{"title":"Sintel","release_date":"2010-09-30","overview":"A girl.","vote_average":7.5,"poster_path":"/p.jpg"}]}"#])
        let info = try await TmdbClient(web: web, credential: "short").find(parseReleaseName("Sintel.2010.1080p"))
        XCTAssertEqual(info?.year, "2010")
        XCTAssertEqual(info?.rating, 7.5)
        XCTAssertEqual(info?.posterUrl, "https://image.tmdb.org/t/p/w342/p.jpg")
        XCTAssertTrue(web.asked[0].url.contains("api_key=short"))
        XCTAssertTrue(web.asked[0].url.contains("year=2010"))
    }

    func testListsComingEpisodes() async throws {
        let web = FakeWeb([
            "/search/tv": #"{"results":[{"id":1,"name":"Other"},{"id":2,"name":"The Show"}]}"#,
            "/tv/2": #"{"name":"The Show","status":"Returning Series","next_episode_to_air":{"season_number":3}}"#,
            "/tv/2/season/3": #"{"episodes":[{"season_number":3,"episode_number":1,"name":"Old","air_date":"2026-01-01"},{"season_number":3,"episode_number":2,"name":"New","air_date":"2026-12-01"}]}"#,
        ])
        let found = try await TmdbClient(web: web, credential: "k").schedule("the show", since: "2026-11-01")
        XCTAssertEqual(found?.episodes.map(\.name), ["New"])
    }

    func testDownloadsASubtitle() async throws {
        let web = FakeWeb([
            "/subtitles": #"{"data":[{"id":"9","attributes":{"language":"en","release":"R","download_count":3,"feature_details":{"title":"Film"},"files":[{"file_id":77,"file_name":"f.srt"}]}}]}"#,
            "/download": #"{"link":"https://files.example/f.srt"}"#,
            "/f.srt": "1\n00:00:01,000 --> 00:00:02,000\nHi\n",
        ])
        let client = SubtitleClient(web: web, key: "k")
        let results = try await client.search("film", language: "en")
        XCTAssertEqual(results.map(\.id), [77])
        let text = try await client.download(results[0])
        XCTAssertTrue(text.contains("Hi"))
        XCTAssertEqual(web.asked[1].body, "{\"file_id\":77}")
    }

    func testResolvesATorBoxFile() async throws {
        let web = FakeWeb([
            "/createtorrent": #"{"success":true,"data":{"torrent_id":5}}"#,
            "/mylist": #"{"success":true,"data":{"id":5,"name":"N","download_finished":true,"files":[{"id":1,"short_name":"a.mkv","name":"N/a.mkv","size":10}]}}"#,
            "/requestdl": #"{"success":true,"data":"https://cdn.example/a.mkv"}"#,
        ])
        let client = DebridClient(provider: .torbox, token: "t", web: web, pause: {})
        let torrent = try await client.resolve("magnet:?xt=urn:btih:\(sample)")
        XCTAssertEqual(torrent.files.map(\.name), ["a.mkv"])
        let link = try await client.link(torrent, torrent.files[0])
        XCTAssertEqual(link, "https://cdn.example/a.mkv")
        XCTAssertTrue(web.asked[0].body?.contains("name=\"magnet\"") == true)
    }

    func testResolvesARealDebridFile() async throws {
        let web = FakeWeb([
            "/addMagnet": #"{"id":"X"}"#,
            "/torrents/info/X": #"{"id":"X","filename":"N","status":"downloaded","progress":100,"files":[{"id":1,"path":"/a.mkv","bytes":10}],"links":["https://host.example/1"]}"#,
            "/selectFiles/X": "",
            "/unrestrict/link": #"{"download":"https://cdn.example/a.mkv"}"#,
        ])
        let client = DebridClient(provider: .realDebrid, token: "t", web: web, pause: {})
        let torrent = try await client.resolve("magnet:?xt=urn:btih:\(sample)")
        XCTAssertEqual(torrent.files.map(\.path), ["a.mkv"])
        let link = try await client.link(torrent, torrent.files[0])
        XCTAssertEqual(link, "https://cdn.example/a.mkv")
    }

    func testReportsADebridRefusal() async {
        let web = FakeWeb(["/user/me": #"{"success":false,"detail":"Bad token"}"#])
        do {
            _ = try await DebridClient(provider: .torbox, token: "t", web: web, pause: {}).account()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Bad token")
        }
    }
}

final class FollowingTests: XCTestCase {
    func testMatchesWholeWords() {
        XCTAssertTrue(matchesTitle("Camelot.1080p", exclude: "cam"))
        XCTAssertFalse(matchesTitle("Film.CAM.720p", exclude: "cam"))
        XCTAssertTrue(matchesTitle("Film.720p", quality: "1080p, 720p"))
        XCTAssertFalse(matchesTitle("Film.720p", include: "film web-dl"))
    }

    func testPicksTheBestOfEachNewEpisode() {
        func result(_ name: String, _ seeders: Int) -> TorrentResult {
            TorrentResult(infoHash: name, name: name, seeders: seeders, source: .eztv, magnet: "m")
        }
        let picked = pickNewEpisodes(
            [
                result("Show.S01E01", 50), result("Show.S01E02.a", 5), result("Show.S01E02.b", 9),
                result("Show.S01E03", 1), result("Other.S01E04", 99), result("Show.S01", 99),
            ],
            seriesKey: "show", after: episodeOrder(1, 1), taken: [episodeMarker(episodeOrder(1, 3))]
        )
        XCTAssertEqual(picked.map(\.result.name), ["Show.S01E02.b"])
        XCTAssertEqual(episodeLabel(1, 2), "S01E02")
    }

    func testReadsMagnetsFromAFeed() {
        let xml = "<rss><item><title><![CDATA[A &amp; B]]></title><link>magnet:?xt=urn:btih:\(sample)&amp;dn=x</link></item><item><title>No link</title></item></rss>"
        let items = parseFeed(xml)
        XCTAssertEqual(items.map(\.title), ["A & B"])
        XCTAssertEqual(items.first?.infoHash, sample)
    }

    func testWaitsBetweenChecks() {
        var rule = WatchRule(id: "1", name: "r")
        rule.lastChecked = 1000
        rule.intervalMinutes = 1
        XCTAssertFalse(rule.isDue(1000 + 600))
        XCTAssertTrue(rule.isDue(1000 + 900))
    }

    func testKeepsThirtyDaysOfStatistics() {
        var statistics = Statistics(since: "2026-01-01")
        for day in 1...31 { statistics.add(Traffic(downloaded: 1), on: String(format: "2026-01-%02d", day)) }
        XCTAssertEqual(statistics.days.count, 30)
        XCTAssertEqual(statistics.total.downloaded, 31)
        XCTAssertEqual(statistics.since(day: "2026-01-30").downloaded, 2)
    }
}
