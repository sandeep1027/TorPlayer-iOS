import Foundation
import XCTest
@testable import TorPlayerCore

final class StreamTests: XCTestCase {
    func testReadsARequestOnceItsHeadersAreComplete() {
        let half = Data("GET /token/abc/film.mkv?x=1 HTTP/1.1\r\nHost: 127.0.0.1\r\n".utf8)
        XCTAssertNil(parseStreamRequest(half))
        let whole = half + Data("range: bytes=10-\r\n\r\n".utf8)
        XCTAssertEqual(
            parseStreamRequest(whole),
            StreamRequest(method: "GET", segments: ["token", "abc", "film.mkv"], range: "bytes=10-")
        )
    }

    func testUnderstandsRanges() {
        XCTAssertEqual(rangeAnswer(nil, size: 100), .whole)
        XCTAssertEqual(rangeAnswer("bytes=0-", size: 100), .part(0, 99))
        XCTAssertEqual(rangeAnswer("bytes=10-19", size: 100), .part(10, 19))
        XCTAssertEqual(rangeAnswer("bytes=90-500", size: 100), .part(90, 99))
        XCTAssertEqual(rangeAnswer("bytes=-30", size: 100), .part(70, 99))
        XCTAssertEqual(rangeAnswer("bytes=-500", size: 100), .part(0, 99))
        XCTAssertEqual(rangeAnswer("bytes=100-", size: 100), .unsatisfiable)
        XCTAssertEqual(rangeAnswer("bytes=-0", size: 100), .unsatisfiable)
        XCTAssertEqual(rangeAnswer("bytes=20-10", size: 100), .whole)
        XCTAssertEqual(rangeAnswer("items=1-2", size: 100), .whole)
    }

    func testWritesPartialHeaders() {
        let text = String(decoding: streamHeaders(.part(10, 19), size: 100, type: "video/mp4"), as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 206 Partial Content\r\n"))
        XCTAssertTrue(text.contains("Content-Length: 10\r\n"))
        XCTAssertTrue(text.contains("Content-Range: bytes 10-19/100\r\n"))
        XCTAssertTrue(text.hasSuffix("\r\n\r\n"))
    }
}

final class LibraryTests: XCTestCase {
    func testOffersVideosInOrderWithoutSamples() {
        let files = [
            VideoEntry(index: 0, path: "Show/Show.S01E10.mkv", size: 900),
            VideoEntry(index: 1, path: "Show/Show.S01E2.mkv", size: 800),
            VideoEntry(index: 2, path: "Show/sample.mkv", size: 20),
            VideoEntry(index: 3, path: "Show/info.txt", size: 1),
        ]
        XCTAssertEqual(videosToOffer(files).map(\.index), [1, 0])
        XCTAssertEqual(videosToOffer([files[2]]).map(\.index), [2])
    }

    func testRemembersWhereToResume() {
        XCTAssertEqual(WatchProgress(seconds: 10, length: 1000, updated: 0).resumeAt, 0)
        XCTAssertEqual(WatchProgress(seconds: 400, length: 1000, updated: 0).resumeAt, 400)
        XCTAssertTrue(WatchProgress(seconds: 950, length: 1000, updated: 0).watched)
        XCTAssertEqual(WatchProgress(seconds: 950, length: 1000, updated: 0).resumeAt, 0)
        XCTAssertEqual(WatchProgress(seconds: 5, length: 0, updated: 0).fraction, 0)
    }

    func testGroupsEpisodesByShow() {
        let names = ["My.Show.S01E02.720p", "A.Film.2020.1080p", "my show S01E01 1080p"]
        let grouped = shelves(names) { $0 }
        XCTAssertEqual(grouped.count, 2)
        XCTAssertTrue(grouped[0].series)
        XCTAssertEqual(grouped[0].items, [names[2], names[0]])
        XCTAssertEqual(grouped[1].title, "A Film")
    }

    func testKeepsSearchHistoryShortAndUnique() {
        XCTAssertEqual(remembered(" Dune ", in: ["alien", "dune"]), ["Dune", "alien"])
        XCTAssertEqual(remembered("", in: ["alien"]), ["alien"])
        XCTAssertEqual(remembered("c", in: ["b", "a"], limit: 2), ["c", "b"])
    }
}
