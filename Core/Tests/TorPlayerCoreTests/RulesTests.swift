import XCTest
@testable import TorPlayerCore

final class RulesTests: XCTestCase {
    func testFollowsTheSchedulePastMidnight() {
        XCTAssertTrue(scheduleAllows(600, from: 540, to: 720))
        XCTAssertFalse(scheduleAllows(720, from: 540, to: 720))
        XCTAssertTrue(scheduleAllows(30, from: 1380, to: 360))
        XCTAssertFalse(scheduleAllows(600, from: 1380, to: 360))
        XCTAssertTrue(scheduleAllows(600, from: 60, to: 60))
    }

    func testStopsSharingAtEitherLimit() {
        XCTAssertFalse(sharingDone(uploaded: 100, size: 100, seedingSeconds: 10, ratioTenths: 0, minutes: 0))
        XCTAssertTrue(sharingDone(uploaded: 150, size: 100, seedingSeconds: 0, ratioTenths: 15, minutes: 0))
        XCTAssertFalse(sharingDone(uploaded: 149, size: 100, seedingSeconds: 0, ratioTenths: 15, minutes: 0))
        XCTAssertTrue(sharingDone(uploaded: 0, size: 100, seedingSeconds: 3600, ratioTenths: 20, minutes: 60))
    }

    func testClearsOnlyWhatIsOldEnough() {
        XCTAssertFalse(olderThan(nil, days: 1, now: 1_000_000))
        XCTAssertFalse(olderThan(0, days: 0, now: 1_000_000))
        XCTAssertTrue(olderThan(0, days: 2, now: 172_800))
        XCTAssertFalse(olderThan(0, days: 2, now: 172_799))
    }

    func testFindsAVpnInterface() {
        XCTAssertEqual(vpnDevice(["en0", "utun3"]), "utun3")
        XCTAssertNil(vpnDevice(["en0", "pdp_ip0"]))
    }

    func testRemovesWhatCouldIdentifySomeone() {
        let report = """
        magnet:?xt=urn:btih:abc&dn=Secret
        GET https://user@api.example.com/search?q=secret failed
        open /var/mobile/Containers/Data/Secret Film.mkv: denied
        peer 192.168.1.20 key abcdefabcdefabcdefabcdef12 me@example.com
        """
        let clean = redactReport(report)
        XCTAssertFalse(clean.lowercased().contains("secret"))
        XCTAssertTrue(clean.contains("https://api.example.com/<removed>"))
        XCTAssertTrue(clean.contains(": denied"))
        XCTAssertFalse(clean.contains("192.168"))
        XCTAssertFalse(clean.contains("abcdefabcdef"))
        XCTAssertFalse(clean.contains("me@"))
        XCTAssertEqual(withoutName("Secret Film: file error"), "torrent: file error")
    }

    func testNamesTheTypeOfAVideo() {
        XCTAssertEqual(videoContentType("a.MKV"), "video/x-matroska")
        XCTAssertEqual(videoContentType("noending"), "application/octet-stream")
    }
}
