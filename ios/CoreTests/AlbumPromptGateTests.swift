import XCTest
@testable import FamilyPhotoCore

final class AlbumPromptGateTests: XCTestCase {
    func testSilentUnfinishedObservationReleasesANewPhoto() {
        var gate = AlbumPromptGate(); gate.requested(at:100)
        XCTAssertFalse(gate.canReplace(now:107.99,changed:true,speaking:false))
        XCTAssertTrue(gate.canReplace(now:108,changed:true,speaking:false))
    }
    func testSamePhotoDoesNotCreateRepeatedRequests() {
        var gate = AlbumPromptGate(); gate.requested(at:100)
        XCTAssertFalse(gate.canReplace(now:1000,changed:false,speaking:false))
    }
    func testPlayingAudioOrRecentOutputIsNeverReplaced() {
        var gate = AlbumPromptGate(); gate.requested(at:100)
        XCTAssertFalse(gate.canReplace(now:120,changed:true,speaking:true))
        gate.output(at:119)
        XCTAssertFalse(gate.canReplace(now:120,changed:true,speaking:false))
        XCTAssertTrue(gate.canReplace(now:122,changed:true,speaking:false))
    }
    func testUserQuestionAndCompletedTurnCannotBeReplaced() {
        var gate = AlbumPromptGate(); gate.requested(at:100); gate.clear()
        XCTAssertFalse(gate.canReplace(now:120,changed:true,speaking:false))
    }
    func testNewObservationHasItsOwnWaitWindow() {
        var gate = AlbumPromptGate(); gate.requested(at:100); gate.output(at:110)
        gate.clear(); gate.requested(at:120)
        XCTAssertFalse(gate.canReplace(now:127,changed:true,speaking:false))
        XCTAssertTrue(gate.canReplace(now:128,changed:true,speaking:false))
    }
}
