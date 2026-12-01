import XCTest

@MainActor
final class MockFlowTests: XCTestCase {
    func testReviseApprovePlayExportAndShare() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let brief = app.textViews["Creative brief"]
        XCTAssertTrue(brief.waitForExistence(timeout: 10))
        brief.tap()
        brief.typeText("Launch a quiet note app. Make focus the payoff.")
        app.buttons["Done"].tap()

        let copy = app.textViews["Exact on-screen copy"]
        copy.tap()
        copy.typeText("A place to think.\nLess noise.\nMore  focus.\nFind your next idea.\nMake it clear.")
        app.buttons["Done"].tap()
        app.buttons["Create Storyboard"].tap()

        let revision = app.staticTexts["Storyboard revision"]
        XCTAssertTrue(revision.waitForExistence(timeout: 35))
        XCTAssertEqual(revision.label, "Revision 1")
        let approve = app.buttons["Approve & Build"]
        waitUntil(approve, predicate: "enabled == true", timeout: 15)
        XCTAssertTrue(app.staticTexts["Sample"].exists)
        XCTAssertTrue(app.webViews.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "A place to think."))
            .firstMatch.waitForExistence(timeout: 10))

        app.buttons["Request Changes"].tap()
        let notes = app.textViews["Revision notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.tap()
        notes.typeText("Hold the title longer")
        app.buttons["Submit Changes"].tap()
        waitUntil(revision, predicate: "label == 'Revision 2'", timeout: 35)
        waitUntil(approve, predicate: "enabled == true", timeout: 15)
        XCTAssertTrue(app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "7.0–10.0 s"))
            .firstMatch.waitForExistence(timeout: 10))
        approve.tap()

        let playback = app.buttons["Preview playback"]
        XCTAssertTrue(playback.waitForExistence(timeout: 40))
        waitUntil(playback, predicate: "enabled == true", timeout: 15)
        let time = app.staticTexts["Preview time"]
        XCTAssertEqual(time.label, "0.0 / 10.0 s")
        playback.tap()
        waitUntil(playback, predicate: "label == 'Pause Preview'", timeout: 5)
        waitUntil(time, predicate: "label != '0.0 / 10.0 s'", timeout: 5)
        playback.tap()
        let scrubber = app.sliders["Preview position"]
        scrubber.adjust(toNormalizedSliderPosition: 0.78)
        let position = Double(time.label.split(separator: " ").first ?? "") ?? 0
        XCTAssertGreaterThan(position, 6.5)
        XCTAssertLessThan(position, 9)
        playback.tap()
        waitUntil(time, predicate: "label == '10.0 / 10.0 s'", timeout: 10)
        XCTAssertEqual(playback.label, "Play Preview")

        app.buttons["Export MP4"].tap()
        let playFile = app.buttons["Play MP4"]
        XCTAssertTrue(playFile.waitForExistence(timeout: 60))
        playFile.tap()
        let fileTime = app.staticTexts["MP4 playback time"]
        XCTAssertTrue(fileTime.waitForExistence(timeout: 10))
        waitUntil(fileTime, predicate: "value == '10.0'", timeout: 18)
        app.buttons["Done"].tap()

        app.buttons["Share MP4"].tap()
        let videoCaption = app.otherElements["LP.CaptionBar.BottomCaption"]
        XCTAssertTrue(videoCaption.waitForExistence(timeout: 10))
        XCTAssertTrue(videoCaption.label.contains("Video"))
        let save = app.cells.containing(NSPredicate(format: "label == %@", "Save to Files")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
        let localLocation = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "On My iPhone")).firstMatch
        if !app.navigationBars["On My iPhone"].exists {
            if !localLocation.exists {
                let browse = app.navigationBars.buttons["Browse"].firstMatch
                if browse.exists { browse.tap() }
            }
            XCTAssertTrue(localLocation.waitForExistence(timeout: 8), app.debugDescription)
            localLocation.tap()
        }
        let filename = app.textFields.firstMatch
        XCTAssertTrue(filename.waitForExistence(timeout: 8))
        filename.tap()
        let suffix = "-UI-\(UUID().uuidString.prefix(8))"
        filename.typeText(suffix)
        print("Local share filename suffix \(suffix)")
        let saveButton = app.buttons["Save"].firstMatch
        XCTAssertTrue(saveButton.waitForExistence(timeout: 15))
        XCTAssertTrue(saveButton.isEnabled)
        saveButton.tap()
        XCTAssertTrue(app.buttons["Share MP4"].waitForExistence(timeout: 15))
    }

    private func waitUntil(_ element: XCUIElement, predicate: String, timeout: TimeInterval, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "\(predicate) for \(element)", line: line)
    }
}
