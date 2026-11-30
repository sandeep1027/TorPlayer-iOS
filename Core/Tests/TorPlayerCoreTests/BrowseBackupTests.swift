import Foundation
import XCTest
@testable import TorPlayerCore

final class BrowseSitesTests: XCTestCase {
    func testBuildsSearchAddresses() {
        XCTAssertEqual(
            BrowseSite.leet.searchAddress(" the bear/s01 "),
            "https://1337x.st/search/the%20bear%2Fs01/1/"
        )
        XCTAssertEqual(BrowseSite.ext.searchAddress("a&b"), "https://ext.to/browse/?q=a%26b")
        XCTAssertEqual(BrowseSite.leet.searchAddress(""), "https://1337x.st/")
    }

    func testFollowsOnlyTheSiteItself() {
        let hosts: Set = ["ext.to"]
        XCTAssertTrue(isOnHosts("https://ext.to/browse/?q=x", hosts))
        XCTAssertTrue(isOnHosts("https://www.EXT.to:443/a b", hosts))
        XCTAssertFalse(isOnHosts("https://ext.to.example.com/", hosts))
        XCTAssertFalse(isOnHosts("https://notext.to/", hosts))
        XCTAssertFalse(isOnHosts("https://ext.to@evil.example/", hosts))
        XCTAssertFalse(isOnHosts("https://evil.example\\@ext.to/", hosts))
        XCTAssertFalse(isOnHosts("intent://ext.to/#Intent;end", hosts))
        XCTAssertNil(webHost("market://details?id=x"))
    }

    func testRecognisesTorrentFiles() {
        XCTAssertTrue(isTorrentFile("https://a.example/x/Film.torrent?title=1"))
        XCTAssertTrue(isTorrentFile("https://a.example/get", mimeType: "application/x-bittorrent"))
        XCTAssertTrue(isTorrentFile("https://a.example/get", disposition: "attachment; filename=a.torrent"))
        XCTAssertFalse(isTorrentFile("https://a.example/app.apk", mimeType: "application/zip"))
    }

    func testRecognisesVideoNames() {
        XCTAssertTrue(looksLikeVideo("Sintel 2010 1080p"))
        XCTAssertTrue(looksLikeVideo("The.Bear.S01E01"))
        XCTAssertFalse(looksLikeVideo("Some Game v1.2 Repack"))
    }
}

final class BackupAndQueueTests: XCTestCase {
    func testBackupSurvivesWritingAndReading() throws {
        let backup = Backup(
            downloads: [BackupDownload(magnet: "magnet:?x", name: "A", paused: true, skipped: [1], added: 5)],
            saved: SavedContents(favourites: ["a"], searches: ["b"]),
            numbers: ["limit": 2],
            switches: ["wifi": true]
        )
        XCTAssertEqual(Backup.read(try backup.encoded()), backup)
        XCTAssertNil(Backup.read(Data("{}".utf8)))
        var later = backup
        later.version = 2
        XCTAssertNil(Backup.read(try later.encoded()))
    }

    func testQueuesWhatIsBeyondTheLimit() {
        XCTAssertEqual(beyondLimit(["a", "b", "c"], limit: 2), ["c"])
        XCTAssertEqual(beyondLimit(["a"], limit: 3), [])
        XCTAssertEqual(beyondLimit(["a", "b"], limit: 0), [])
    }
}
