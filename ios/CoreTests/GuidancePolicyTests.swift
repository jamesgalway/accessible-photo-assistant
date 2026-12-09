import XCTest
@testable import FamilyPhotoCore

final class GuidancePolicyTests: XCTestCase {
    func testAimingDirectionFollowsSubjectOnUnmirroredRearCamera() {
        for (position,expected) in [("left","向左转"),("right","向右转"),("top","向上抬"),("bottom","向下压")] {
            let spoken = GuidancePolicy.instruction(position:position,issue:"aim",missingEdges:[],fallback:"错误方向")
            XCTAssertTrue(spoken.contains(expected),spoken)
        }
    }
    func testActualClippingMovesTowardsMissingEdgeAndMultipleEdgesWidenView() {
        XCTAssertTrue(GuidancePolicy.instruction(position:"center",issue:"clipped",missingEdges:["top"],fallback:"").contains("向上抬"))
        XCTAssertTrue(GuidancePolicy.instruction(position:"center",issue:"clipped",missingEdges:["left","right"],fallback:"").contains("往后移"))
    }
    func testUnknownPositionDoesNotInventTargetDirection() {
        let spoken = GuidancePolicy.instruction(position:"unknown",issue:"not_visible",missingEdges:[],fallback:"")
        XCTAssertTrue(spoken.contains("方向暂时不能确定")); XCTAssertTrue(spoken.contains("缓慢"))
    }
}
