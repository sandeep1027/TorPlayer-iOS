import XCTest

@testable import TorPlayerCore

private struct FakeFetcher: HttpFetcher {
    let answer: @Sendable (String) -> String
    func get(_ url: String, headers: [String: String]) async throws -> HttpResponse {
        HttpResponse(status: 200, body: answer(url))
    }
}

private func fixed(_ body: String) -> FakeFetcher { FakeFetcher { _ in body } }

private let h1 = String(repeating: "1", count: 40)
private let h2 = String(repeating: "2", count: 40)

final class SourceParsersTests: XCTestCase {
    func testYtsMapsQualityVariants() async throws {
        let json = """
        {"data":{"movies":[{"title_long":"Movie (2020)","date_uploaded_unix":1600000000,
        "torrents":[{"hash":"\(h1)","quality":"1080p","type":"bluray",
        "size_bytes":123456,"seeds":42,"peers":7}]}]}}
        """
        let results = try await YtsSource(fetcher: fixed(json)).search("movie")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].infoHash, h1)
        XCTAssertEqual(results[0].name, "Movie (2020) [1080p bluray]")
        XCTAssertEqual(results[0].sizeBytes, 123456)
        XCTAssertEqual(results[0].seeders, 42)
        XCTAssertEqual(results[0].added, 1_600_000_000)
    }

    func testPirateBayFiltersCategoryAndSkipsSentinel() async throws {
        let json = """
        [{"id":"1","name":"A Movie","info_hash":"\(h1)","seeders":"12","leechers":"3",
        "num_files":"4","size":"1000","added":"1600000000","category":"207"},
        {"id":"2","name":"A Show","info_hash":"\(h2)","seeders":"9","leechers":"1",
        "num_files":"2","size":"2000","added":"1600000000","category":"205"}]
        """
        let results = try await PirateBaySource.movies(fixed(json)).search("movie")
        XCTAssertEqual(results.map(\.name), ["A Movie"])
        XCTAssertEqual(results[0].seeders, 12)

        let sentinel = FakeFetcher { $0.contains("cat=0") ? "[]" : "[{\"id\":\"0\"}]" }
        let none = try await PirateBaySource.movies(sentinel).search("nothing")
        XCTAssertTrue(none.isEmpty)
    }

    private let eztvPage = """
    {"torrents":[{"title":"Show S01E01 1080p","hash":"HASH",
    "magnet_url":"magnet:?xt=urn:btih:HASH","seeds":30,"peers":2,"imdb_id":"123",
    "size_bytes":"1500000000","date_released_unix":1600000000}]}
    """

    func testEztvEmptyQueryReadsLatestPage() async throws {
        let page = eztvPage.replacingOccurrences(of: "HASH", with: h1)
        let results = try await EztvSource(fetcher: fixed(page)).search("")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].seeders, 30)
        XCTAssertEqual(results[0].sizeBytes, 1_500_000_000)
    }

    func testEztvSearchMatchesTheIndexAndKeepsOneCopy() async throws {
        let page = eztvPage.replacingOccurrences(of: "HASH", with: h1)
        let source = EztvSource(fetcher: fixed(page))
        let found = try await source.search("show s01e01")
        XCTAssertEqual(found.map(\.infoHash), [h1])
        let missing = try await source.search("other")
        XCTAssertTrue(missing.isEmpty)
    }

    func testNyaaParsesRss() async throws {
        let xml = """
        <rss><channel><item>
        <title>Anime - 01 [1080p]</title>
        <nyaa:infoHash>\(h1)</nyaa:infoHash>
        <nyaa:seeders>15</nyaa:seeders>
        <nyaa:leechers>2</nyaa:leechers>
        <nyaa:size>1.5 GiB</nyaa:size>
        <nyaa:categoryId>1_2</nyaa:categoryId>
        <pubDate>Mon, 01 Jan 2024 00:00:00 +0000</pubDate>
        </item></channel></rss>
        """
        let results = try await NyaaSource(fetcher: fixed(xml)).search("anime")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].seeders, 15)
        XCTAssertTrue((1_600_000_000...1_620_000_000).contains(results[0].sizeBytes))
        XCTAssertEqual(results[0].added, 1_704_067_200)
        XCTAssertEqual(results[0].videoCategory, true)
    }

    func testSubsPleasePicksHighestAvailableResolution() async throws {
        let json = """
        {"show1":{"show":"Anime","episode":"01","release_date":"2024-01-02 03:04:05",
        "downloads":[
          {"res":"720","magnet":"magnet:?xt=urn:btih:\(h1)&xl=100"},
          {"res":"1080","magnet":"magnet:?xt=urn:btih:\(h2)&xl=200"}
        ]}}
        """
        let results = try await SubsPleaseSource(fetcher: fixed(json)).search("anime")
        XCTAssertEqual(results.map(\.infoHash), [h2])
        XCTAssertEqual(results[0].sizeBytes, 200)
        XCTAssertTrue(results[0].name.hasSuffix("[1080p]"))
    }

    func testBitTorrentedMapsResultsAndRejectsShortQueries() async throws {
        let json = """
        {"results":[{"torrent_infohash":"\(h1)","torrent_name":"Movie 2024",
        "torrent_total_size":999,"torrent_seeders":8,"torrent_leechers":1,
        "torrent_file_count":3,"torrent_created_at":"2024-01-01T00:00:00Z"}]}
        """
        let source = BitTorrentedSource(fetcher: fixed(json))
        let short = try await source.search("ab")
        XCTAssertTrue(short.isEmpty)
        let results = try await source.search("movie")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].seeders, 8)
        XCTAssertEqual(results[0].numFiles, 3)
        XCTAssertEqual(results[0].added, 1_704_067_200)
    }

    func testFitGirlParsesWordpressFeed() async throws {
        let xml = """
        <rss><channel><item>
        <title>Game Repack &#8211; Deluxe</title>
        <link>https://fitgirl-repacks.site/game/</link>
        <pubDate>Mon, 01 Jan 2024 00:00:00 +0000</pubDate>
        <description><a href="magnet:?xt=urn:btih:\(h1)&#038;dn=game">magnet</a></description>
        </item></channel></rss>
        """
        let results = try await FitGirlSource(fetcher: fixed(xml)).search("game")
        XCTAssertEqual(results.map(\.infoHash), [h1])
        XCTAssertEqual(results[0].name, "Game Repack - Deluxe")
        XCTAssertEqual(results[0].magnet, "magnet:?xt=urn:btih:\(h1)&dn=game")
        XCTAssertEqual(results[0].source, .fitgirl)
    }
}
