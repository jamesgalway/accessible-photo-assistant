import XCTest

final class AlbumToolbarUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }
    private func selectOne() {
        let select = app.buttons["album.test.select"]
        XCTAssertTrue(select.waitForExistence(timeout:10))
        select.tap()
        app.buttons["album.test.row.0"].tap()
    }
    private func attachBar() {
        let attachment = XCTAttachment(screenshot:app.screenshot())
        attachment.name = "Batch actions in NavigationStack and TabView"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    func testControlsExistWithoutSelectionAndBecomeHittableAtBottom() {
        app.buttons["album.test.select"].tap()
        for id in ["album.batch.share","album.batch.more","album.batch.delete"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout:5),id)
            XCTAssertFalse(button.isEnabled,id)
        }
        app.buttons["album.test.row.0"].tap()
        let share = app.buttons["album.batch.share"], more = app.buttons["album.batch.more"], delete = app.buttons["album.batch.delete"]
        XCTAssertEqual(share.label,"批量分享")
        XCTAssertEqual(more.label,"更多批量操作")
        XCTAssertEqual(delete.label,"批量删除")
        for button in [share,more,delete] {
            XCTAssertTrue(button.isEnabled)
            XCTAssertTrue(button.isHittable)
        }
        let screen = app.windows.firstMatch.frame
        XCTAssertLessThan(share.frame.midX,screen.width * 0.25)
        XCTAssertGreaterThan(delete.frame.midX,screen.width * 0.75)
        XCTAssertGreaterThan(delete.frame.midY,screen.height * 0.8)
        XCTAssertLessThanOrEqual(delete.frame.maxY,screen.maxY)
        print("Album batch frames: share=\(share.frame), more=\(more.frame), delete=\(delete.frame), window=\(screen)")
        attachBar()
    }
    func testBarStaysHittableAfterScrollingAndDeleteReturnsToBrowsing() {
        selectOne()
        app.swipeUp(); app.swipeUp()
        let delete = app.buttons["album.batch.delete"]
        XCTAssertTrue(delete.isHittable)
        attachBar()
        delete.tap() // Test host changes state; it never calls PhotoKit.
        XCTAssertFalse(delete.waitForExistence(timeout:1))
        XCTAssertTrue(app.tabBars.buttons["手机相册"].waitForExistence(timeout:5))
    }
    func testMoreMenuMoveAndShareCanCompleteWithoutFinishingSelectionAgain() {
        selectOne()
        app.buttons["album.batch.more"].tap()
        let move = app.buttons["album.batch.move"]
        XCTAssertTrue(move.waitForExistence(timeout:5))
        move.tap()
        XCTAssertTrue(app.buttons["album.test.select"].waitForExistence(timeout:5))
        XCTAssertEqual(app.buttons["album.test.select"].label,"多选")
        XCTAssertFalse(app.buttons["album.batch.delete"].exists)
        selectOne()
        app.buttons["album.batch.share"].tap()
        XCTAssertEqual(app.buttons["album.test.select"].label,"多选")
        XCTAssertFalse(app.buttons["album.batch.share"].exists)
    }
}
