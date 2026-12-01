import Foundation
import XCTest
@testable import TorPlayerCore

private final class CountingWeb: WebClient, @unchecked Sendable {
    private let answers: [String: String]
    private(set) var asked: [WebRequest] = []

    init(_ answers: [String: String]) { self.answers = answers }

    func send(_ request: WebRequest) async throws -> HttpResponse {
        asked.append(request)
        for (part, body) in answers where request.url.contains(part) {
            return HttpResponse(status: 200, body: body)
        }
        return HttpResponse(status: 404, body: "{}")
    }
}

final class UpdatesTests: XCTestCase {
    func testReadsARelease() {
        let body = #"{"tag_name":"v1.2","body":"Notes","assets":[{"name":"a.txt","browser_download_url":"https://github.com/x"},{"name":"T.ipa","browser_download_url":"https://github.com/o/r/T.ipa","size":5,"digest":"sha256:ABC"}]}"#
        let release = parseRelease(body)
        XCTAssertEqual(release?.version, "1.2")
        XCTAssertEqual(release?.sha256, "abc")
        XCTAssertEqual(release?.size, 5)
        XCTAssertNil(parseRelease(body.replacingOccurrences(of: "https://github.com/o", with: "https://evil.example/o")))
    }

    func testComparesVersions() {
        XCTAssertTrue(isNewer("1.10", than: "1.9"))
        XCTAssertTrue(isNewer("1.0.1", than: "1.0"))
        XCTAssertFalse(isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(isNewer("0.9", than: "1.0"))
    }

    func testShapesThePicture() {
        XCTAssertNil(PictureFit.fit.geometry(width: 19, height: 9).aspect)
        XCTAssertEqual(PictureFit.fill.geometry(width: 19, height: 9).crop, "19:9")
        XCTAssertEqual(PictureFit.stretch.geometry(width: 19, height: 9).aspect, "19:9")
        XCTAssertNil(PictureFit.fill.geometry(width: 0, height: 0).crop)
    }

    func testLinksToOtherPlayers() {
        XCTAssertEqual(
            externalPlayerLink("vlc", video: "https://a.example/f.mkv?t=1"),
            "vlc-x-callback://x-callback-url/stream?url=https%3A%2F%2Fa.example%2Ff.mkv%3Ft%3D1"
        )
        XCTAssertTrue(externalPlayerLink("infuse", video: "http://a.example/f")?.hasPrefix("infuse://") == true)
        XCTAssertNil(externalPlayerLink("vlc", video: "file:///var/f.mkv"))
        XCTAssertNil(externalPlayerLink("share", video: "https://a.example/f"))
    }

    func testAsksOnlyForCachedTorrents() async {
        let magnet = "magnet:?xt=urn:btih:" + String(repeating: "b", count: 40)
        let torbox = CountingWeb(["/createtorrent": #"{"success":false,"detail":"Not cached"}"#])
        _ = try? await DebridClient(provider: .torbox, token: "t", web: torbox, pause: {})
            .resolve(magnet, cachedOnly: true)
        XCTAssertTrue(torbox.asked.first?.body?.contains("add_only_if_cached\"\r\n\r\ntrue") == true)

        let other = CountingWeb(["/instantAvailability/": "{}"])
        do {
            _ = try await DebridClient(provider: .realDebrid, token: "t", web: other, pause: {})
                .resolve(magnet, cachedOnly: true)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error.localizedDescription, "This torrent is not cached on Real-Debrid.")
        }
        XCTAssertEqual(other.asked.count, 1)
    }
}
