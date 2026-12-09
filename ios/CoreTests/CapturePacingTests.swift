import XCTest
@testable import FamilyPhotoCore

final class CapturePacingTests: XCTestCase {
    func testTwoSecondsAppliesToEveryPhysicalPhoto() {
        var pacing = CapturePacing()
        XCTAssertTrue(pacing.canCapture(now:100,waiting:0))
        pacing.completed(at:100)
        XCTAssertFalse(pacing.canCapture(now:100.55,waiting:0))
        XCTAssertFalse(pacing.canCapture(now:101.99,waiting:0))
        XCTAssertTrue(pacing.canCapture(now:102,waiting:0))
        pacing.completed(at:102)
        XCTAssertFalse(pacing.canCapture(now:103.99,waiting:0))
        XCTAssertTrue(pacing.canCapture(now:104,waiting:0))
    }
    func testWaitingGroupStopsIntakeAndReleaseKeepsInterval() {
        var pacing = CapturePacing(); pacing.completed(at:10)
        XCTAssertFalse(pacing.canCapture(now:100,waiting:3))
        XCTAssertTrue(pacing.canCapture(now:100,waiting:2))
        XCTAssertFalse(pacing.canCapture(now:11.99,waiting:0))
    }
    func testFinalSaveTargetIsOneAndRejectsASecondSave() {
        var ledger = CaptureLedger(); ledger.start("group",targetCount:1)
        XCTAssertTrue(ledger.saved(candidate:"best",owner:"group"))
        XCTAssertTrue(ledger.complete); XCTAssertEqual(ledger.count,1)
        XCTAssertFalse(ledger.saved(candidate:"other",owner:"group"))
    }
}
