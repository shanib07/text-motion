import XCTest

@MainActor
final class StudioFlowTests: XCTestCase {
    func testComposerExplainsExactCopyAndOffersBothImageSources() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let additions = app.buttons["Add to your prompt"]
        XCTAssertTrue(additions.waitForExistence(timeout: 10))
        app.textViews["Motion prompt"].tap()
        additions.tap()
        app.buttons["Exact on-screen copy"].tap()

        let copy = app.textViews["Exact on-screen copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        copy.typeText("Hello, world!")
        XCTAssertEqual(copy.value as? String, "Hello, world!")
        XCTAssertTrue(app.staticTexts["Type the words you want viewers to see, including capitalization, punctuation, and line breaks."].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Exact copy"].waitForExistence(timeout: 5))

        additions.tap()
        app.buttons["Attach images"].tap()
        XCTAssertTrue(app.buttons["Import from Photos"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Import from Files"].exists)
    }

    func testStudioGeneratesRestoresAudioRevisesAndExports() throws {
        let app = try launchStudio()

        let title = "Editrr studio fixture \(UUID().uuidString.prefix(6))"
        let prompt = app.textViews["Motion prompt"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Qwen4 Max"].exists)
        recordScreen("Create")
        prompt.tap()
        prompt.typeText(title)
        let done = app.buttons["Done"]
        if done.exists { done.tap() }
        app.buttons["Generate motion"].tap()
        XCTAssertTrue(app.staticTexts["Creating motion"].waitForExistence(timeout: 5))
        recordScreen("Creating motion")
        app.buttons["Back"].tap()

        let card = app.buttons["Motion project \(title)"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.label.contains("Generating"), card.label)
        recordScreen("Recent generation")
        app.buttons["Projects"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()

        let play = app.buttons["Play preview"]
        XCTAssertTrue(play.waitForExistence(timeout: 35), app.debugDescription)
        recordScreen("Your motion")
        play.tap()
        XCTAssertTrue(app.buttons["Pause preview"].waitForExistence(timeout: 5))
        app.buttons["Pause preview"].tap()

        let effects = app.buttons["SFX"]
        XCTAssertTrue(effects.waitForExistence(timeout: 5))
        effects.tap()
        waitFor(effects, value: "On", timeout: 20)
        effects.tap()
        waitFor(effects, value: "Off", timeout: 5)

        let voiceover = app.buttons["Voiceover"]
        voiceover.tap()
        waitFor(voiceover, value: "On", timeout: 30)
        voiceover.tap()
        waitFor(voiceover, value: "Off", timeout: 5)
        app.terminate()

        app.launch()
        app.buttons["Projects"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        waitFor(effects, value: "Off", timeout: 5)
        effects.tap()
        waitFor(effects, value: "On", timeout: 5)
        waitFor(voiceover, value: "Off", timeout: 5)
        voiceover.tap()
        waitFor(voiceover, value: "On", timeout: 5)

        let change = app.descendants(matching: .any)["Describe a change"].firstMatch
        app.swipeUp()
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()
        change.typeText("Make the accent blue.")
        app.buttons["Send change"].tap()
        XCTAssertTrue(app.staticTexts["Creating motion"].waitForExistence(timeout: 5))
        XCTAssertTrue(play.waitForExistence(timeout: 35))
        waitFor(effects, value: "On", timeout: 5)
        waitFor(voiceover, value: "On", timeout: 5)

        let export = app.buttons["Export video"]
        let available = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: export)
        XCTAssertEqual(XCTWaiter.wait(for: [available], timeout: 10), .completed)
        export.tap()
        app.buttons["1080p"].tap()
        let cancelExport = app.buttons["Cancel export"]
        XCTAssertTrue(cancelExport.waitForExistence(timeout: 8))
        cancelExport.tap()
        XCTAssertTrue(app.staticTexts["Your motion"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Export cancelled"].exists)
        let readyAgain = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: export)
        XCTAssertEqual(XCTWaiter.wait(for: [readyAgain], timeout: 10), .completed)
        export.tap()
        app.buttons["1080p"].tap()
        XCTAssertTrue(cancelExport.waitForExistence(timeout: 8))
        recordScreen("Exporting")
        let photosPrompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts
            .containing(NSPredicate(format: "label CONTAINS[c] %@", "Photos")).firstMatch
        let allow = photosPrompt.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "OK"])).firstMatch
        let share = app.buttons["Share video"]
        let deadline = Date.now.addingTimeInterval(100)
        while Date.now < deadline && !share.waitForExistence(timeout: 1) {
            if allow.exists { allow.tap() }
        }
        XCTAssertTrue(share.exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["Video ready"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Your motion"].waitForExistence(timeout: 5))
    }

    func testStudioDeletesSavedProjectAfterConfirmation() throws {
        let app = try launchStudio()
        let title = "Delete studio fixture \(UUID().uuidString.prefix(6))"
        generate(title, in: app)

        XCTAssertTrue(app.buttons["Play preview"].waitForExistence(timeout: 35), app.debugDescription)
        app.buttons["Back"].tap()
        app.buttons["Projects"].tap()
        let card = app.buttons["Motion project \(title)"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()

        let trash = app.buttons["Delete project"]
        XCTAssertTrue(trash.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Motion options"].exists)
        trash.tap()
        let prompt = app.alerts["Delete project?"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        prompt.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Your motion"].exists)

        trash.tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        prompt.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Projects"].waitForExistence(timeout: 5))
        XCTAssertFalse(card.exists)

        app.terminate()
        app.launch()
        app.buttons["Projects"].tap()
        XCTAssertFalse(card.exists)
    }

    func testStudioRepairsInvalidComposition() throws {
        let app = try launchStudio(usingRelay: false)
        let brief = "HyperMotion bad root fixture \(UUID().uuidString.prefix(6))"
        generate(brief, in: app)

        let retry = app.buttons["Retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "one top-level HyperFrames composition")).firstMatch.exists)
        retry.tap()
        XCTAssertTrue(app.buttons["Play preview"].waitForExistence(timeout: 25), app.debugDescription)
    }

    func testStudioCancellationKeepsTheBrief() throws {
        let app = try launchStudio()
        let brief = "HyperMotion cancel fixture \(UUID().uuidString.prefix(6))"
        generate(brief, in: app)

        let cancel = app.buttons["Cancel generation"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Your animation is taking shape."].exists)
        let progress = app.descendants(matching: .any)["Generation progress"].firstMatch
        XCTAssertTrue((progress.value as? String)?.contains("%") == true)
        recordScreen("Creating motion")
        cancel.tap()
        XCTAssertTrue(app.staticTexts["Generation cancelled"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts[brief].exists)
    }

    func testStudioReceivesResponseWhileBackgrounded() async throws {
        let app = try launchStudio()
        generate("HyperMotion background fixture \(UUID().uuidString.prefix(6))", in: app)

        XCTAssertTrue(app.staticTexts["Creating motion"].waitForExistence(timeout: 5), app.debugDescription)
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(9))
        app.activate()
        XCTAssertTrue(app.buttons["Play preview"].waitForExistence(timeout: 25), app.debugDescription)
    }

    private func launchStudio(usingRelay: Bool = true) throws -> XCUIApplication {
        guard let port = ProcessInfo.processInfo.environment["TEXT_MOTION_SCENE_TEST_PORT"] else {
            throw XCTSkip("Run against service/test/fixtures/studio.mjs.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["TEXT_MOTION_SCENE_TEST_PORT"] = port
        app.launchEnvironment["TEXT_MOTION_VOICE_FIXTURE"] = "1"
        if usingRelay {
            app.launchEnvironment["TEXT_MOTION_EDITRR_FIXTURE"] = "1"
        } else {
            app.launchArguments += ["-TextMotionSceneWorkspace", "ws-text-motion"]
            app.launchEnvironment["TEXT_MOTION_SCENE_FIXTURE_KEY"] = "1"
        }
        app.launch()
        return app
    }

    private func generate(_ brief: String, in app: XCUIApplication) {
        let prompt = app.textViews["Motion prompt"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10), app.debugDescription)
        prompt.tap()
        prompt.typeText(brief)
        let done = app.buttons["Done"]
        if done.exists { done.tap() }
        app.buttons["Generate motion"].tap()
    }

    private func waitFor(_ element: XCUIElement, value: String, timeout: TimeInterval) {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: timeout), .completed)
    }

    private func recordScreen(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
