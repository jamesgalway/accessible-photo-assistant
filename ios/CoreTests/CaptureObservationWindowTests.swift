import XCTest
@testable import FamilyPhotoCore

final class CaptureObservationWindowTests: XCTestCase {
    let scene = [UInt8](repeating:120,count:256)
    func testAReadyFrameCannotAuthorizeAnotherShutter() {
        var state = CaptureObservationWindow()
        state.request(id:"one",signature:scene,now:10)
        XCTAssertTrue(state.observe(id:"one",signature:scene,ready:true,now:11))
        XCTAssertTrue(state.permitsCapture(signature:scene,now:12))
        state.consume()
        XCTAssertFalse(state.permitsCapture(signature:scene,now:13))
        XCTAssertFalse(state.observe(id:"one",signature:scene,ready:true,now:13))
        state.request(id:"two",signature:scene,now:14)
        XCTAssertTrue(state.observe(id:"two",signature:scene,ready:true,now:15))
        XCTAssertTrue(state.permitsCapture(signature:scene,now:15))
    }
    func testOldAndInventedFrameIDsCannotChangeCurrentObservation() {
        var state = CaptureObservationWindow()
        state.request(id:"old",signature:scene,now:10)
        state.request(id:"current",signature:scene,now:11)
        XCTAssertFalse(state.observe(id:"old",signature:scene,ready:true,now:12))
        XCTAssertFalse(state.observe(id:"invented.jpg",signature:scene,ready:true,now:12))
        XCTAssertFalse(state.permitsCapture(signature:scene,now:12))
    }
    func testExpiryAppliesFromFrameTimeToBothSpeechAndShutter() {
        var state = CaptureObservationWindow()
        state.request(id:"one",signature:scene,now:10)
        XCTAssertTrue(state.observe(id:"one",signature:scene,ready:true,now:11))
        XCTAssertTrue(state.permitsGuidance(id:"one",signature:scene,now:12))
        XCTAssertFalse(state.permitsCapture(signature:scene,now:17))
        XCTAssertFalse(state.permitsGuidance(id:"one",signature:scene,now:17))
        XCTAssertFalse(state.observe(id:"one",signature:scene,ready:true,now:17))
    }
    func testNewNegativeObservationAndUserInterruptionWithdrawPermission() {
        var state = CaptureObservationWindow()
        state.request(id:"one",signature:scene,now:10)
        XCTAssertTrue(state.observe(id:"one",signature:scene,ready:true,now:11))
        state.request(id:"two",signature:scene,now:12)
        XCTAssertTrue(state.observe(id:"two",signature:scene,ready:false,now:13))
        XCTAssertFalse(state.permitsCapture(signature:scene,now:13))
        XCTAssertFalse(state.permitsGuidance(id:"one",signature:scene,now:13))
        state.invalidate()
        XCTAssertFalse(state.permitsGuidance(id:"two",signature:scene,now:13))
    }
    func testUnsolicitedOrInterruptedTranscriptionIsSilentButRealAnswersRemain() {
        XCTAssertNil(CaptureSpeechPolicy.response("把手机向左转",requested:false,heard:"",interrupted:false))
        XCTAssertNil(CaptureSpeechPolicy.response("把手机向左转",requested:true,heard:"",interrupted:true))
        XCTAssertNil(CaptureSpeechPolicy.response("<no speech>{pause}",requested:true,heard:"",interrupted:false))
        XCTAssertEqual(CaptureSpeechPolicy.response("已准备好",requested:true,heard:"",interrupted:false),"已准备好")
        XCTAssertEqual(CaptureSpeechPolicy.response("当前还偏暗",requested:false,heard:"现在看清了吗",interrupted:false),"当前还偏暗")
    }
}
