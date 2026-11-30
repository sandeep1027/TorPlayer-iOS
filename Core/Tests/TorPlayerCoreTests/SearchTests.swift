import XCTest

@testable import TorPlayerCore

private struct FakeSource: Source {
    let id: SourceId
    var label: String { id.key }
    var groups: Set<SourceGroup> = [.movies]
    var results: [TorrentResult] = []
    var delay: Double = 0
    var failure: HttpError?
    let reportsHealth = true

    func search(_ query: String) async throws -> [TorrentResult] {
        if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        if let failure { throw failure }
        return results
    }
}

private func result(
    _ hash: String,
    seeders: Int,
    size: Int64 = 0,
    source: SourceId = .yts,
    name: String? = nil,
    added: Int64? = nil,
    trackers: [String] = []
) -> TorrentResult {
    let full = String(repeating: hash, count: 40)
    return TorrentResult(
        infoHash: full, name: name ?? full, sizeBytes: size, seeders: seeders, source: source,
        magnet: buildMagnet(full, name: name ?? full, extraTrackers: trackers), added: added
    )
}

final class MagnetTests: XCTestCase {
    private let sample = "0123456789abcdef0123456789abcdef01234567"

    func testBuildCarriesNameAndDefaultTrackers() {
        let magnet = buildMagnet(sample, name: "Some Movie (2024)")
        XCTAssertTrue(magnet.hasPrefix("magnet:?xt=urn:btih:\(sample)"))
        XCTAssertTrue(magnet.contains("dn=Some%20Movie%20%282024%29"))
        XCTAssertEqual(trackersOf(magnet), defaultTrackers)
    }

    func testExtraTrackersComeFirstWithoutRepeats() {
        let magnet = buildMagnet(sample, name: "x", extraTrackers: ["udp://custom:1/announce", defaultTrackers[0]])
        XCTAssertEqual(trackersOf(magnet).first, "udp://custom:1/announce")
        XCTAssertEqual(trackersOf(magnet).count, defaultTrackers.count + 1)
    }

    func testParseAndInput() {
        XCTAssertEqual(parseMagnet(buildMagnet(sample, name: "Hello & World"))?.name, "Hello & World")
        XCTAssertEqual(parseInput(sample)?.infoHash, sample)
        XCTAssertEqual(normalizeInfoHash(String(repeating: "A", count: 32)), String(repeating: "0", count: 40))
        XCTAssertNil(parseInput("the matrix"))
        XCTAssertNil(parseMagnet("magnet:?dn=nothing"))
    }

    func testMergeAppendsOnlyMissingTrackers() {
        let primary = buildMagnet(sample, name: "a", extraTrackers: ["udp://one:1/announce"])
        let other = buildMagnet(sample, name: "b", extraTrackers: ["udp://two:2/announce", "udp://one:1/announce"])
        let merged = mergeMagnetTrackers(primary, others: [other])
        XCTAssertTrue(merged.hasPrefix(primary))
        XCTAssertTrue(trackersOf(merged).contains("udp://two:2/announce"))
        XCTAssertEqual(trackersOf(merged).filter { $0 == "udp://one:1/announce" }.count, 1)
    }
}

final class SortAndFilterTests: XCTestCase {
    func testDedupeKeepsHealthiestRowAndFoldsTrackers() {
        let merged = dedupeResults([
            result("a", seeders: 5, trackers: ["udp://one:1/announce"]),
            result("a", seeders: 50, trackers: ["udp://two:2/announce"]),
        ])
        XCTAssertEqual(merged.map(\.seeders), [50])
        XCTAssertTrue(trackersOf(merged[0].magnet).contains("udp://one:1/announce"))
        XCTAssertTrue(trackersOf(merged[0].magnet).contains("udp://two:2/announce"))
    }

    func testOrders() {
        let old = result("a", seeders: 10, size: 10, added: 100)
        let new = result("b", seeders: 10, size: 1000, added: 200)
        let dead = result("c", seeders: 0, size: 5, added: 300)
        XCTAssertEqual(defaultOrder([old, dead, new]), [new, old, dead])
        XCTAssertEqual(sortResults([old, new, dead], by: SortState(.size, ascending: false)), [new, old, dead])
        XCTAssertEqual(sortResults([old, new, dead], by: SortState(.added, ascending: true)), [old, new, dead])
        var sort: SortState?
        for _ in sortCycle { sort = nextSort(sort) }
        XCTAssertNil(sort)
    }

    func testHideDeadOnlyJudgesSourcesThatReportHealth() {
        let filtered = filterResults(
            [
                result("a", seeders: 0),
                result("b", seeders: 0, source: .fitgirl),
                result("c", seeders: 1),
            ],
            hideDead: true,
            reportsHealth: { $0 != .fitgirl }
        )
        XCTAssertEqual(filtered.map { String($0.infoHash.prefix(1)) }, ["b", "c"])
    }

    func testTextFilterNeedsEveryWordAndPrefersThePhrase() {
        let filtered = filterResults(
            [
                result("b", seeders: 1, name: "Matrix Reloaded The"),
                result("c", seeders: 1, name: "Unrelated"),
                result("a", seeders: 1, name: "The Matrix 1999"),
            ],
            hideDead: false,
            textFilter: "the matrix"
        )
        XCTAssertEqual(filtered.map { String($0.infoHash.prefix(1)) }, ["a", "b"])
    }
}

final class SearchServiceTests: XCTestCase {
    func testMergesSourcesByInfoHash() async {
        let service = SearchService(sources: [
            FakeSource(id: .yts, results: [result("a", seeders: 5, trackers: ["udp://one:1/announce"])]),
            FakeSource(id: .bittorrented, results: [result("a", seeders: 50, trackers: ["udp://two:2/announce"])]),
        ])
        let execution = await service.search("movie")
        XCTAssertEqual(execution.document.count, 1)
        XCTAssertEqual(execution.document.results[0].seeders, 50)
        XCTAssertTrue(execution.document.results[0].magnet.contains("one"))
        XCTAssertTrue(execution.document.results[0].magnet.contains("two"))
        XCTAssertEqual(execution.exitCode, 0)
    }

    func testCategorySelectsOnlyMatchingSources() async {
        let service = SearchService(sources: [
            FakeSource(id: .yts, results: [result("a", seeders: 1)]),
            FakeSource(id: .nyaa, groups: [.anime], results: [result("b", seeders: 1, source: .nyaa)]),
        ])
        let execution = await service.search("x", category: .anime)
        XCTAssertEqual(Array(execution.document.sources.keys), [.nyaa])
        XCTAssertEqual(execution.document.count, 1)
    }

    func testASlowSourceTimesOutAndTheOthersSurvive() async {
        let service = SearchService(sources: [
            FakeSource(id: .yts, results: [result("a", seeders: 1)]),
            FakeSource(id: .bittorrented, delay: 5),
        ])
        let started = Date()
        let execution = await service.search("x", timeout: 0.2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        XCTAssertEqual(execution.document.sources[.bittorrented]?.code, "timeout")
        XCTAssertEqual(execution.document.count, 1)
        XCTAssertEqual(execution.exitCode, 0)
    }

    func testFailuresCarryTheirStatus() async {
        let service = SearchService(sources: [
            FakeSource(id: .yts, failure: HttpError(503, "down")),
            FakeSource(id: .bittorrented, failure: HttpError(0, "boom")),
        ])
        let execution = await service.search("x")
        XCTAssertEqual(execution.document.sources[.yts]?.code, "HTTP 503")
        XCTAssertEqual(execution.document.sources[.bittorrented]?.code, "no response")
        XCTAssertEqual(execution.exitCode, 1)
    }

    func testRetriesThenSucceeds() async throws {
        actor Counter {
            var calls = 0
            func next() -> Int { calls += 1; return calls }
        }
        struct Flaky: HttpFetcher {
            let counter: Counter
            func get(_ url: String, headers: [String: String]) async throws -> HttpResponse {
                HttpResponse(status: await counter.next() < 3 ? 503 : 200, body: "ok")
            }
        }
        let counter = Counter()
        let fetcher = RetryingHttpFetcher(Flaky(counter: counter), sleep: { _ in })
        let response = try await fetcher.get("https://example.invalid", headers: [:])
        XCTAssertEqual(response.status, 200)
        let calls = await counter.calls
        XCTAssertEqual(calls, 3)
    }
}

final class BestMatchTests: XCTestCase {
    private func release(
        _ name: String,
        _ seeders: Int,
        _ source: SourceId = .tpbMovies,
        video: Bool? = nil
    ) -> TorrentResult {
        TorrentResult(
            infoHash: name, name: name, sizeBytes: 2_000_000_000, seeders: seeders, source: source,
            magnet: "magnet:?xt=urn:btih:x", videoCategory: video
        )
    }

    func testPrefersFullHdWithAHealthySwarm() {
        XCTAssertEqual(
            bestMatch(
                [release("Sintel 2010 720p", 900), release("Sintel 2010 1080p", 40), release("Sintel 2010 2160p", 300)],
                query: "sintel"
            )?.name,
            "Sintel 2010 1080p"
        )
        // A nearly dead 1080p copy loses to a healthy smaller one.
        XCTAssertEqual(
            bestMatch([release("Sintel 2010 720p", 50), release("Sintel 2010 1080p", 2)], query: "sintel")?.name,
            "Sintel 2010 720p"
        )
    }

    func testLeavesOutCinemaCopiesDeadOnesAndOtherTitles() {
        XCTAssertNil(bestMatch(
            [
                release("Sintel 2010 1080p HDCAM", 999),
                release("Sintel.2010.TS.x264", 999),
                release("Sintel 2010 1080p", 0),
                release("Big Buck Bunny 1080p", 999),
                release("Sintel Game 1080p", 999, .fitgirl),
            ],
            query: "sintel"
        ))
        XCTAssertNil(bestMatch([release("Sintel 1080p", 5)], query: "   "))
    }

    func testExactTitleBeatsALongerOne() {
        XCTAssertEqual(
            bestMatch(
                [release("The Bear Facts S01E01 1080p", 500), release("The Bear S01E01 720p", 20)],
                query: "the bear"
            )?.name,
            "The Bear S01E01 720p"
        )
    }

    func testAnimeIsWatchableOnlyInVideoCategories() {
        XCTAssertTrue(release("Show - 01", 1, .subsplease).isWatchable)
        XCTAssertTrue(release("Show - 01", 1, .nyaa, video: true).isWatchable)
        XCTAssertFalse(release("Show vol 1", 1, .nyaa, video: false).isWatchable)
        XCTAssertFalse(release("Show vol 1", 1, .nyaa).isWatchable)
    }

    func testReleaseNamesAndSizes() {
        let name = parseReleaseName("[Group] Some.Show.S02E05.1080p.WEB-DL.x265.mkv")
        XCTAssertEqual(name.title, "Some Show")
        XCTAssertEqual(name.season, 2)
        XCTAssertEqual(name.episode, 5)
        XCTAssertEqual(name.resolution, "1080p")
        XCTAssertTrue(name.hevc)
        XCTAssertEqual(parseReleaseName("1917 2019 720p").title, "1917")
        XCTAssertEqual(formatBytes(1_500_000), "1.43 MB")
        XCTAssertEqual(parseSize("1 KiB"), 1024)
        XCTAssertEqual(percentDecode("a+b%20c%C3%A9"), "a b cé")
    }
}
