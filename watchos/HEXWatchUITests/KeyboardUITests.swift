import XCTest

final class KeyboardUITests: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        if !app.buttons["draft"].exists && app.buttons["enable"].waitForExistence(timeout: 3) {
            capture("Labs", app)
            app.buttons["enable"].tap()
        }
        XCTAssertTrue(app.buttons["draft"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    func testEnglishAndKhmerismInOneDraft() {
        let app = launch()
        let keys = app.buttons
        let draft = keys["draft"]
        XCTAssertFalse(keys["share"].isEnabled)
        capture("English", app)
        keys["H"].tap()
        keys["i"].tap()
        keys["Space"].tap()
        XCTAssertEqual(draft.value as? String, "Hi ")
        keys["Switch to Khmerism"].tap()
        capture("Khmerism", app)
        keys["ស"].tap()
        keys["◌្"].tap()
        let promoted = keys["key-16"]
        XCTAssertEqual(promoted.label, "ថ")
        capture("Coeng", app)
        promoted.tap()
        XCTAssertEqual(draft.value as? String, "Hi ស្ថ")
        XCTAssertEqual(promoted.label, "◌ោ")
        keys["Delete"].tap()
        XCTAssertEqual(draft.value as? String, "Hi ស្")
        XCTAssertEqual(promoted.label, "ថ")
        promoted.tap()
        keys["◌ា"].tap()
        keys["ន"].tap()
        XCTAssertEqual(draft.value as? String, "Hi ស្ថាន")
        XCTAssertTrue(keys["share"].isEnabled)
        capture("Mixed draft", app)
        draft.tap()
        XCTAssertTrue(app.staticTexts["fullDraft"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["fullDraft"].label, "Hi ស្ថាន")
        capture("Review", app)
        keys["clear"].tap()
        keys["Clear"].tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 3))
        XCTAssertFalse(keys["share"].isEnabled)
        XCTAssertTrue(keys["Switch to English"].exists)
    }

    @MainActor
    func testHoldShiftSlideAndDelete() {
        let app = launch()
        let keys = app.buttons
        let draft = keys["draft"]
        keys["E"].press(forDuration: 0.12, thenDragTo: draft)
        XCTAssertFalse(keys["share"].isEnabled)
        keys["Q"].press(forDuration: 0.12, thenDragTo: keys["T"])
        XCTAssertEqual(draft.value as? String, "T")
        keys["Switch to Khmerism"].tap()
        keys["ហ"].press(forDuration: 0.7)
        XCTAssertEqual(draft.value as? String, "T១")
        keys["Shift"].tap()
        capture("Shift", app)
        keys["២"].tap()
        XCTAssertEqual(draft.value as? String, "T១២")
        XCTAssertTrue(keys["ណ"].exists)
        keys["123"].tap()
        capture("Numbers", app)
        keys["#+="].tap()
        capture("Symbols", app)
        keys["៖"].press(forDuration: 0.7)
        XCTAssertEqual(draft.value as? String, "T១២៚")
        keys["Delete"].press(forDuration: 1.1)
        XCTAssertFalse(keys["share"].isEnabled)
    }

    @MainActor
    func testCrownCanInsertAtEitherEnd() {
        let app = launch()
        let keys = app.buttons
        keys["I"].tap()
        XCUIDevice.shared.rotateDigitalCrown(delta: -0.5)
        capture("Cursor at start", app)
        keys["H"].tap()
        XCTAssertEqual(keys["draft"].value as? String, "HI")
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
        keys["Space"].tap()
        XCTAssertEqual(keys["draft"].value as? String, "HI ")
    }

    @MainActor
    func testOnlyTheLabsPreferenceSurvivesRelaunch() {
        let app = launch()
        app.buttons["H"].tap()
        XCTAssertTrue(app.buttons["share"].isEnabled)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["draft"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["share"].isEnabled)
        app.buttons["draft"].tap()
        let lab = app.switches["lab"]
        if !lab.isHittable { app.swipeUp() }
        XCTAssertTrue(lab.waitForExistence(timeout: 3))
        lab.tap()
        XCTAssertTrue(app.buttons["enable"].waitForExistence(timeout: 5))
        capture("Labs disabled", app)
        app.buttons["enable"].tap()
        XCTAssertTrue(app.buttons["draft"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSharePresentsSystemChoices() {
        let app = launch()
        app.buttons["H"].tap()
        app.buttons["i"].tap()
        app.buttons["Space"].tap()
        app.buttons["Switch to Khmerism"].tap()
        app.buttons["ស"].tap()
        app.buttons["◌្"].tap()
        app.buttons["ថ"].tap()
        app.buttons["share"].tap()
        // watchOS keeps the underlying controls in its accessibility tree during sharing.
        XCTAssertTrue(app.links["Hi ស្ថ"].waitForExistence(timeout: 5))
        capture("Share", app)
        app.buttons["Close"].tap()
        XCTAssertEqual(app.buttons["draft"].value as? String, "Hi ស្ថ")
    }
}
