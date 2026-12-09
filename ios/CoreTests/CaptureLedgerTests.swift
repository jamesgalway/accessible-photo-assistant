import XCTest
@testable import FamilyPhotoCore

final class CaptureLedgerTests: XCTestCase {
    func testPrivateServerPathIsKept() {
        XCTAssertEqual(ServerAddress.endpoint(base:"https://example.com/family-photo",path:"/api/describe")?.absoluteString,"https://example.com/family-photo/api/describe")
        XCTAssertEqual(ServerAddress.endpoint(base:"https://example.com/family-photo/",path:"/api/live-token")?.absoluteString,"https://example.com/family-photo/api/live-token")
        XCTAssertNil(ServerAddress.endpoint(base:"http://example.com",path:"/api/describe"))
        XCTAssertNil(ServerAddress.endpoint(base:"https://example.com/family-photo",path:"../other-project"))
    }
    func testQueryStringIsNotEscapedIntoThePath() {
        XCTAssertEqual(ServerAddress.endpoint(base:"https://example.com/family-photo",path:"/api/family-profiles?revision=abc123")?.absoluteString,
                       "https://example.com/family-photo/api/family-profiles?revision=abc123")
        XCTAssertEqual(ServerAddress.endpoint(base:"https://example.com",path:"/api/family-profiles?revision=abc123")?.absoluteString,
                       "https://example.com/api/family-profiles?revision=abc123")
        XCTAssertEqual(ServerAddress.endpoint(base:"https://example.com",path:"/api/family-profiles")?.absoluteString,
                       "https://example.com/api/family-profiles")
    }
    func testOnlyCommittedSavesCountAndThirdStops() {
        var ledger = CaptureLedger(); ledger.start("contract-a")
        XCTAssertEqual(ledger.count,0)
        XCTAssertTrue(ledger.saved(candidate:"one",owner:"contract-a"))
        XCTAssertFalse(ledger.saved(candidate:"one",owner:"contract-a"))
        XCTAssertTrue(ledger.saved(candidate:"two",owner:"contract-a"))
        XCTAssertTrue(ledger.saved(candidate:"three",owner:"contract-a"))
        XCTAssertTrue(ledger.complete); XCTAssertTrue(ledger.paused)
        XCTAssertFalse(ledger.saved(candidate:"four",owner:"contract-a"))
        XCTAssertEqual(ledger.count,3)
    }
    func testPauseAndNewContractRejectLateResults() {
        var ledger = CaptureLedger(); ledger.start("old")
        ledger.saved(candidate:"one",owner:"old"); ledger.pause()
        XCTAssertFalse(ledger.saved(candidate:"late",owner:"old"))
        ledger.resume(); XCTAssertEqual(ledger.count,1)
        ledger.start("new")
        XCTAssertFalse(ledger.saved(candidate:"old-result",owner:"old"))
        XCTAssertEqual(ledger.count,0)
        XCTAssertTrue(ledger.saved(candidate:"new-result",owner:"new"))
    }
}
