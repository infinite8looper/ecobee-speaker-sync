import XCTest
@testable import EcobeeCore

final class UnitTests: XCTestCase {
    func testTimelineProducesTheLeadThenKeepsPace() {
        var t = Timeline(originUnixMs: 10_000)
        XCTAssertEqual(t.blocksDue(nowMs: 8_500, leadMs: 1500), 0)
        XCTAssertEqual(t.blocksDue(nowMs: 8_600, leadMs: 1500), 10)
        t.advance(blocks: 10)
        XCTAssertEqual(t.nextBlockUnixMs, 10_100)
        XCTAssertEqual(t.blocksDue(nowMs: 8_609, leadMs: 1500), 0)
        XCTAssertEqual(t.blocksDue(nowMs: 8_610, leadMs: 1500), 1)
    }

    func testStatusLines() {
        XCTAssertEqual(SenderStatus(line: "[STATUS] connected"), .connected)
        XCTAssertEqual(SenderStatus(line: "[STATUS] clock_ready mode=ptp state=ready streak_ms=1386 exchanges=9"),
                       .clock(mode: "ptp", state: "ready"))
        XCTAssertEqual(SenderStatus(line: "[STATUS] started requested_unix_ms=100 at_unix_ms=350"),
                       .started(requestedMs: 100, actualMs: 350))
        XCTAssertEqual(SenderStatus(line: "[STATUS] flushed head_unix_ms=5"), .flushed)
        XCTAssertEqual(SenderStatus(line: "[STATUS] receiver_closed"), .receiverClosed)
        XCTAssertEqual(SenderStatus(line: "[STATUS] error code=connect_failed detail=x"),
                       .error("code=connect_failed detail=x"))
        XCTAssertNil(SenderStatus(line: "[STATUS] playing elapsed_ms=495"))
        XCTAssertNil(SenderStatus(line: "ordinary log line"))
    }

    func testEcobeeRecord() {
        let txt = ["manufacturer": "ecobee Inc.", "model": "ECB601", "features": "0x445F8A00,0x4001C340"]
        let s = Speaker(id: "a", name: "A", address: "127.0.0.1", port: 7000, txt: txt)
        XCTAssertTrue(s.isEcobee)
        XCTAssertTrue(s.usesSharedClock)
        XCTAssertTrue(s.senderArguments.contains("features=0x445F8A00,0x4001C340 manufacturer=ecobee_Inc. model=ECB601"))
        XCTAssertFalse(Speaker.isEcobee(txt: ["manufacturer": "Sonos"]))
        XCTAssertFalse(Speaker(id: "b", name: "B", address: "", port: 1, txt: ["features": "0x445F8A00,0x0"]).usesSharedClock)
    }

    /// Publishes a real Bonjour record on this Mac and finds it.
    func testBrowserFindsAPublishedService() {
        let name = "BrowserTest-\(getpid())"
        let service = NetService(domain: "local.", type: "_airplay._tcp.", name: name, port: 47_123)
        service.setTXTRecord(NetService.data(fromTXTRecord: ["testid": Data(name.utf8), "deviceid": Data("test-id".utf8)]))
        service.publish()
        defer { service.stop() }
        let found = expectation(description: "found")
        found.assertForOverFulfill = false
        var speakers: [Speaker] = []
        let browser = SpeakerBrowser(accept: { $0["testid"] == name }) { speakers = $0; if !$0.isEmpty { found.fulfill() } }
        browser.start()
        wait(for: [found], timeout: 10)
        XCTAssertEqual(speakers.first?.id, "test-id")
        XCTAssertEqual(speakers.first?.port, 47_123)
        XCTAssertFalse(speakers.first?.address.isEmpty ?? true)
    }
}
