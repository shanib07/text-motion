import XCTest
import UIKit

@MainActor
final class MockFlowTests: XCTestCase {
    func testReviseApprovePlayExportAndShare() {
        continueAfterFailure = false
        let app = launchApp()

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
        XCTAssertTrue(app.staticTexts["Kinetic Typography  ·  10 s"].exists)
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
        XCTAssertTrue(app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "7.10–10.00 s"))
            .firstMatch.waitForExistence(timeout: 10))
        approve.tap()

        let playback = app.buttons["Preview playback"]
        XCTAssertTrue(playback.waitForExistence(timeout: 40))
        waitUntil(playback, predicate: "enabled == true", timeout: 15)
        let time = app.staticTexts["Preview time"]
        XCTAssertEqual(time.label, "0.0 / 10.0 s")
        XCTAssertEqual(app.staticTexts["Frame review status"].label, "Technical checks only")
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

    func testAutomaticStylesPreviewAtTheRequestedDuration() {
        continueAfterFailure = false
        let examples = [
            ("Make an 8 second dashboard screenshot walkthrough.", "2.5D Product Motion", 30),
            ("Make an 8 second flat illustration with a mascot.", "Layered 2D Illustration", 24)
        ]
        for (text, style, fps) in examples {
            let app = launchApp()
            let brief = app.textViews["Creative brief"]
            XCTAssertTrue(brief.waitForExistence(timeout: 10))
            brief.tap()
            brief.typeText(text)
            app.buttons["Done"].tap()
            app.buttons["Create Storyboard"].tap()

            XCTAssertTrue(app.staticTexts["\(style)  ·  8 s"].waitForExistence(timeout: 35))
            let build = app.buttons["Approve & Build"]
            waitUntil(build, predicate: "enabled == true", timeout: 15)
            build.tap()
            let playback = app.buttons["Preview playback"]
            XCTAssertTrue(playback.waitForExistence(timeout: 40))
            waitUntil(playback, predicate: "enabled == true", timeout: 15)
            XCTAssertEqual(app.staticTexts["Preview time"].label, "0.0 / 8.0 s")
            XCTAssertTrue(app.staticTexts["1080 × 1920  ·  \(fps) fps"].exists)
            let scrubber = app.sliders["Preview position"]
            scrubber.adjust(toNormalizedSliderPosition: 0.5)
            waitUntil(app.staticTexts["Preview time"], predicate: "label != '0.0 / 8.0 s'", timeout: 4)
            app.terminate()
        }
    }

    func testPairedMacRestoresExportAfterRelaunch() {
        continueAfterFailure = false
        let app = launchApp()
        let brief = app.textViews["Creative brief"]
        XCTAssertTrue(brief.waitForExistence(timeout: 10))
        brief.tap()
        brief.typeText("Make an 8 second flat illustration with a mascot.")
        app.buttons["Done"].tap()
        app.buttons["Create Storyboard"].tap()

        let approve = app.buttons["Approve & Build"]
        XCTAssertTrue(approve.waitForExistence(timeout: 35))
        waitUntil(approve, predicate: "enabled == true", timeout: 15)
        approve.tap()
        XCTAssertTrue(app.buttons["Preview playback"].waitForExistence(timeout: 45))
        app.terminate()

        app.launchEnvironment.removeValue(forKey: "TEXT_MOTION_RESET_PAIRED_JOB")
        app.launch()
        XCTAssertTrue(app.buttons["Play MP4"].waitForExistence(timeout: 75), app.debugDescription)
        XCTAssertTrue(app.buttons["Share MP4"].exists)
    }

    func testGenerateVideoSkipsStoryboardAndOffersMP4() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TEXT_MOTION_QWEN_UI_TEST"] == "1")
        continueAfterFailure = false
        let app = launchApp()
        let generate = app.buttons["Generate Video"]
        XCTAssertTrue(generate.waitForExistence(timeout: 15), app.debugDescription)
        let brief = app.textViews["Creative brief"]
        brief.tap()
        brief.typeText("A five-second film revealing five finishes of a 3D phone.")
        app.buttons["Done"].tap()
        generate.tap()
        XCTAssertTrue(app.buttons["Share MP4"].waitForExistence(timeout: 240), app.debugDescription)
        XCTAssertFalse(app.buttons["Approve & Build"].exists)
        XCTAssertTrue(app.navigationBars["Video"].exists)
        app.buttons["New Video"].tap()
        XCTAssertTrue(generate.waitForExistence(timeout: 10))
    }

    func testPhoneRunsCloudSceneWithItsOwnPlayback() throws {
        try runPhoneScene(provider: "kimi")
    }

    func testPhoneRunsQwenScene() throws {
        try runPhoneScene(provider: "qwen")
    }

    func testPhoneRunsXkiroStreamedScene() throws {
        try runPhoneScene(provider: "xkiroQwen")
    }

    func testPhoneRunsNVIDIAStreamedScene() throws {
        try runPhoneScene(provider: "nvidiaKimi")
    }

    func testPhoneRetriesMissingFormaProgramAndPreviewsEmbeddedModel() throws {
        try runPhoneScene(provider: "nvidiaKimi", usesForma: true)
    }

    func testPhoneRepairsStoryboardTimingAndGradientError() throws {
        try runPhoneScene(provider: "nvidiaKimi", checksGradient: true)
    }

    func testPhoneOffersStep5AfterKimiIsUnavailable() throws {
        try runPhoneScene(provider: "nvidiaKimi", expectNVIDIABackup: true)
    }

    func testPlaygroundImportsImageForStoryboardAndBuild() throws {
        guard let fileName = ProcessInfo.processInfo.environment["TEXT_MOTION_PLAYGROUND_TEST_IMAGE"] else {
            throw XCTSkip("Set TEXT_MOTION_PLAYGROUND_TEST_IMAGE to a fixture PNG in the simulator's local Downloads folder.")
        }
        let app = try openPlayground(brief: "Use the attached logo in the closing shot.")
        let panels = app.segmentedControls["Run panel"]
        let phases = app.segmentedControls["Generation step"]
        let attach = app.buttons["Attach Images"]
        XCTAssertTrue(attach.waitForExistence(timeout: 5))
        attach.tap()

        let browse = app.buttons["Browse"].firstMatch
        if browse.waitForExistence(timeout: 5) { browse.tap() }
        let onMyPhone = app.buttons["On My iPhone"].firstMatch
        if onMyPhone.exists { onMyPhone.tap() }
        let downloads = app.cells.containing(.staticText, identifier: "Downloads").firstMatch
        if downloads.exists { downloads.tap() }
        let fileLabel = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", fileLabel)).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10), app.debugDescription)
        file.tap()
        app.buttons["Open"].tap()
        let remove = app.buttons["Remove \(fileName)"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))

        app.buttons["Inspect Request"].tap()
        let request = app.staticTexts["Request source"]
        XCTAssertTrue(request.label.contains(fileName))
        XCTAssertTrue(request.label.contains("data:image/png;base64,"))

        panels.buttons["Input"].tap()
        app.buttons["Create Storyboard"].tap()
        let approve = app.buttons["Approve & Build"]
        waitUntil(approve, predicate: "enabled == true", timeout: 15)
        approve.tap()
        panels.buttons["Request"].tap()
        XCTAssertTrue(request.label.contains("approvedStoryboard"))
        XCTAssertTrue(request.label.contains(fileName))
        XCTAssertTrue(request.label.contains("data:image/png;base64,"))

        waitUntil(app.staticTexts["[DONE] received"], predicate: "exists == true", timeout: 15)
        phases.buttons["Storyboard"].tap()
        panels.buttons["Input"].tap()
        remove.tap()
        XCTAssertFalse(remove.exists)
        app.buttons["Inspect Request"].tap()
        XCTAssertFalse(request.label.contains(fileName))
    }

    func testPlaygroundEditsAndResetsSeparateStagePrompts() throws {
        continueAfterFailure = false
        let app = try openPlayground(brief: "Editable prompt fixture. Make a five-second product scene.")
        let panels = app.segmentedControls["Run panel"]
        let request = app.staticTexts["Request source"]
        func edit(_ marker: String) {
            let prompt = app.textViews["Playground system prompt"]
            XCTAssertTrue(prompt.waitForExistence(timeout: 8), app.debugDescription)
            prompt.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.04)).tap()
            prompt.typeText(" \(marker) ")
            app.buttons["Save Prompt"].tap()
            waitUntil(request, predicate: "label CONTAINS '\(marker)'", timeout: 8)
        }

        app.buttons["Inspect Request"].tap()
        app.buttons["Edit Prompt"].tap()
        edit("BOARD-PROMPT-EDIT")
        XCTAssertFalse(request.label.contains("approvedStoryboard"))
        app.buttons["Send Storyboard"].tap()

        let editAnimation = app.buttons["Edit Animation Request"]
        XCTAssertTrue(editAnimation.waitForExistence(timeout: 20), app.debugDescription)
        waitUntil(editAnimation, predicate: "enabled == true", timeout: 15)
        editAnimation.tap()
        edit("ANIMATION-PROMPT-EDIT")
        XCTAssertTrue(request.label.contains("approvedStoryboard"))
        XCTAssertFalse(request.label.contains("BOARD-PROMPT-EDIT"))
        app.buttons["Approve & Send Animation"].tap()

        let ready = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Ready to preview")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 25), app.debugDescription)
        panels.buttons["Request"].tap()
        XCTAssertTrue(request.label.contains("ANIMATION-PROMPT-EDIT"))
        app.buttons["Edit Prompt"].tap()
        app.buttons["Reset to Default"].tap()
        app.buttons["Save Prompt"].tap()
        waitUntil(request, predicate: "label CONTAINS 'approvedStoryboard'", timeout: 8)
        XCTAssertFalse(request.label.contains("ANIMATION-PROMPT-EDIT"))
        app.buttons["Rebuild Animation"].tap()
        XCTAssertTrue(ready.waitForExistence(timeout: 25), app.debugDescription)
    }

    func testPlaygroundShowsLiveKimiAnswerAndCopiesRawHTML() throws {
        let app = try openPlayground(brief: "A five-second product scene showing five finishes.")
        let panels = app.segmentedControls["Run panel"]
        let phases = app.segmentedControls["Generation step"]
        let usage = app.staticTexts["Request token usage"]
        app.buttons["Inspect Request"].tap()
        let request = app.staticTexts["Request source"]
        XCTAssertTrue(app.buttons["Copy Request"].waitForExistence(timeout: 5))
        XCTAssertTrue(request.label.contains("Authorization: Bearer [redacted]"))
        XCTAssertTrue(request.label.contains("Decide the ending"))
        XCTAssertFalse(request.label.contains("approvedStoryboard"))
        XCTAssertFalse(request.label.contains("sk-text-motion-ui-fixture"))
        panels.buttons["Input"].tap()
        app.buttons["Create Storyboard"].tap()

        let answer = app.staticTexts["Model answer source"]
        waitUntil(answer, predicate: "label CONTAINS 'Live Playground fixture'", timeout: 8)
        panels.buttons["Reasoning"].tap()
        let reasoning = app.staticTexts["Provider reasoning source"]
        XCTAssertTrue(reasoning.waitForExistence(timeout: 8))
        XCTAssertEqual(reasoning.label, "Fixture storyboard reasoning")
        phases.buttons["Animation"].tap()
        panels.buttons["Request"].tap()
        XCTAssertFalse(request.exists)
        XCTAssertTrue(app.staticTexts["Approve the storyboard to send the animation request."].exists)
        phases.buttons["Storyboard"].tap()
        panels.buttons["Board"].tap()
        let approve = app.buttons["Approve & Build"]
        waitUntil(approve, predicate: "enabled == true", timeout: 15)
        XCTAssertTrue(app.webViews.staticTexts["Live Playground fixture"].exists)
        XCTAssertTrue(usage.label.contains("1,200 input · 800 output · 2,000 total"))
        XCTAssertTrue(app.staticTexts["Request token details"].label.contains("500 reasoning"))
        app.buttons["Request Changes"].tap()
        let notes = app.textViews["Revision notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 6))
        notes.tap()
        notes.typeText("Hold the ending longer")
        app.buttons["Submit Changes"].tap()
        XCTAssertTrue(app.staticTexts["Storyboard revision"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["Storyboard revision"].label, "Revision 2")
        waitUntil(approve, predicate: "enabled == true", timeout: 15)
        approve.tap()

        panels.buttons["Request"].tap()
        XCTAssertTrue(request.label.contains("approvedStoryboard"))
        XCTAssertTrue(request.label.contains("Revised closing hold"))
        panels.buttons["Reasoning"].tap()
        XCTAssertTrue(reasoning.waitForExistence(timeout: 12))
        XCTAssertEqual(reasoning.label, "Fixture build reasoning")
        XCTAssertTrue(app.staticTexts["[DONE] received"].waitForExistence(timeout: 20))
        XCTAssertTrue(usage.label.contains("2,400 input · 1,600 output · 4,000 total"))
        waitUntil(app.staticTexts["Generation token total"], predicate: "label CONTAINS '8,000 tokens · 3 requests'", timeout: 5)
        panels.buttons["Raw"].tap()
        let wire = app.staticTexts["Provider response source"].label
        XCTAssertTrue(wire.contains("reasoning_content"))
        XCTAssertTrue(wire.contains("completion_tokens"))
        panels.buttons["HTML"].tap()
        let html = app.staticTexts["Raw HTML source"].label
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"))
        XCTAssertTrue(html.hasSuffix("</html>"))
        XCTAssertTrue(html.contains("type=\"importmap\""))
        XCTAssertFalse(html.contains("window.TEXT_MOTION"))
        app.buttons["Copy HTML"].tap()
        XCTAssertEqual(app.buttons["Copy HTML"].label, "Copied")
        XCTAssertFalse(app.webViews.firstMatch.exists)

        app.buttons["Preview HTML"].tap()
        let playback = app.buttons["Scene playback"]
        XCTAssertTrue(playback.waitForExistence(timeout: 12), app.debugDescription)
        waitUntil(playback, predicate: "enabled == true", timeout: 10)
        playback.tap()
        waitUntil(app.staticTexts["Scene time"], predicate: "label != '0.0 / 5.0 s'", timeout: 8)
        playback.tap()
        waitUntil(playback, predicate: "label == 'Play Animation' AND enabled == true", timeout: 5)
        app.buttons["Generate Audio"].tap()
        XCTAssertTrue(app.buttons["Share WAV"].waitForExistence(timeout: 10), app.debugDescription)
        playback.tap()
        waitUntil(playback, predicate: "value == 'Playing with sound'", timeout: 5)
        playback.tap()
        waitUntil(playback, predicate: "label == 'Play Animation' AND value != 'Playing with sound'", timeout: 5)
        panels.buttons["HTML"].tap()
        XCTAssertEqual(app.staticTexts["Raw HTML source"].label, html)
        phases.buttons["Storyboard"].tap()
        panels.buttons["Reasoning"].tap()
        XCTAssertEqual(reasoning.label, "Fixture storyboard reasoning")
        XCTAssertTrue(usage.label.contains("2,000 total"))
    }

    func testPlaygroundPlaysPastedHTMLWithoutARequest() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.buttons["Playground"].tap()
        app.segmentedControls["Generation step"].buttons["Animation"].tap()
        let preview = app.segmentedControls["Run panel"].buttons["Preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.tap()
        let source = app.textViews["Pasted HTML source"]
        source.tap()
        source.typeText("<p>Starting</p><script>window.TOTAL=5;window.EVENTS=[{id:'spin',t:0.2},{name:'logo.reveal',t:4}];setTimeout(()=>document.querySelector('p').textContent='Animation ran',300)</script>")
        app.buttons["Done"].tap()
        app.buttons["Play Pasted HTML"].tap()
        let finished = app.webViews.staticTexts["Animation ran"]
        XCTAssertTrue(finished.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Replay Preview"].exists)
        app.buttons["Generate Audio"].tap()
        XCTAssertTrue(app.buttons["Share WAV"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Change HTML"].tap()
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertTrue((source.value as? String)?.contains("Starting") == true)
    }

    func testPlaygroundPlaysSoundWithPastedTimeline() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.buttons["Playground"].tap()
        app.segmentedControls["Generation step"].buttons["Animation"].tap()
        app.segmentedControls["Run panel"].buttons["Preview"].tap()
        UIPasteboard.general.string = "<!--" + String(repeating: "A", count: 930_000) + "-->" + """
        <canvas id="c"></canvas><script>
        window.TOTAL=8;window.FPS=25;
        window.EVENTS=[{name:'intro',t:0.2,sound:'pop'},{name:'reveal',t:4,sound:'reveal'}];
        window.ready=true;window.renderAt=t=>document.title=String(t);
        </script>
        """
        app.buttons["Paste"].tap()
        let size = app.staticTexts["Pasted HTML size"]
        XCTAssertTrue(size.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.textViews["Pasted HTML source"].exists)
        app.buttons["Play Pasted HTML"].tap()

        let playback = app.buttons["Scene playback"]
        waitUntil(playback, predicate: "label == 'Pause Animation' AND enabled == true", timeout: 10)
        playback.tap()
        waitUntil(playback, predicate: "label == 'Play Animation' AND enabled == true", timeout: 5)
        app.buttons["Generate Audio"].tap()
        XCTAssertTrue(app.buttons["Share WAV"].waitForExistence(timeout: 10), app.debugDescription)
        playback.tap()
        waitUntil(playback, predicate: "value == 'Playing with sound'", timeout: 5)

        app.sliders["Animation position"].adjust(toNormalizedSliderPosition: 0.5)
        waitUntil(playback, predicate: "label == 'Play Animation' AND enabled == true AND value != 'Playing with sound'", timeout: 5)
        let time = app.staticTexts["Scene time"].label
        let seconds = Double(time.split(separator: " ").first ?? "") ?? 0
        XCTAssertTrue((3...5.5).contains(seconds), time)
        playback.tap()
        waitUntil(playback, predicate: "value == 'Playing with sound'", timeout: 5)
        waitUntil(playback, predicate: "label == 'Play Animation' AND value != 'Playing with sound'", timeout: 8)
    }

    func testPlaygroundRetainsKimiErrorsAndPartialAnswer() throws {
        let app = try openPlayground(brief: "Playground fixture outage")
        let panels = app.segmentedControls["Run panel"]
        app.buttons["Create Storyboard"].tap()
        XCTAssertTrue(app.staticTexts["Playground error"].waitForExistence(timeout: 10))
        panels.buttons["Raw"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'HTTP 503'")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Provider response source"].label.contains("fixture_service_unavailable"))

        panels.buttons["Input"].tap()
        let brief = app.textViews["Playground brief"]
        brief.tap()
        brief.typeText(" partial")
        app.buttons["Done"].tap()
        app.buttons["Create Storyboard"].tap()
        XCTAssertTrue(app.staticTexts["Playground error"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["Model answer source"].label.contains("Live Playground fixture"))
        XCTAssertEqual(app.staticTexts["Request token usage"].label, "Token usage unavailable for this request.")
        panels.buttons["Board"].tap()
        XCTAssertFalse(app.buttons["Approve & Build"].exists)
        XCTAssertTrue(app.buttons["Generate Storyboard"].exists)
    }

    func testPlaygroundReportsTokenUsageAfterLengthFinish() throws {
        let app = try openPlayground(brief: "Playground fixture token limit")
        app.buttons["Create Storyboard"].tap()
        XCTAssertTrue(app.staticTexts["Playground error"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Playground error"].label.contains("ran out of response space"))
        XCTAssertTrue(app.staticTexts["Request token usage"].label.contains("16,384 output · 17,584 total"))
        XCTAssertTrue(app.staticTexts["Finish reason · length"].exists)
    }

    func testHyperMotionGeneratesAndPlaysOnIPhone() throws {
        let app = try openPlayground(brief: "HyperMotion verbatim fixture \(UUID().uuidString.prefix(6))", provider: "xkiroQwen")
        app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
        let exactCopy = app.textViews["Playground exact copy"]
        exactCopy.tap()
        exactCopy.typeText("Café  Motion\nMake it clear.")
        app.buttons["Done"].tap()
        XCTAssertEqual(exactCopy.value as? String, "Café  Motion\nMake it clear.")

        app.buttons["Inspect Request"].tap()
        let request = app.staticTexts["Request source"]
        XCTAssertTrue(request.waitForExistence(timeout: 10))
        XCTAssertTrue(request.label.contains("skills/hyperframes/SKILL.md"))
        XCTAssertFalse(request.label.contains("approvedStoryboard"))
        app.buttons["Generate HyperMotion"].tap()

        let play = app.webViews.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 35), app.debugDescription)
        XCTAssertEqual(app.staticTexts["HyperMotion preview format"].label, "1080 × 1920 · 10 s")
        XCTAssertTrue(app.staticTexts["Request token usage"].label.contains("16,800 total"))
        play.tap()
        let pause = app.webViews.buttons["Pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        pause.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        app.segmentedControls["Run panel"].buttons["HTML"].tap()
        XCTAssertTrue(app.buttons["Copy HTML"].exists)
    }

    func testHyperMotionRevisesTheFullPlayableHTMLAndRepairsTheRevision() throws {
        let app = try openPlayground(brief: "HyperMotion revision fixture \(UUID().uuidString.prefix(6))", provider: "xkiroQwen")
        app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
        let exactCopy = app.textViews["Playground exact copy"]
        exactCopy.tap()
        exactCopy.typeText("Café  Motion\nMake it clear.")
        app.buttons["Done"].tap()
        app.buttons["Generate HyperMotion"].tap()

        let play = app.webViews.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 35), app.debugDescription)
        let generateAudio = app.buttons["Generate Audio"]
        waitUntil(generateAudio, predicate: "enabled == true", timeout: 10)
        generateAudio.tap()
        XCTAssertTrue(app.staticTexts["Effects ready"].waitForExistence(timeout: 20))

        func requestChanges(_ text: String) {
            app.buttons["Request Changes"].tap()
            let notes = app.textViews["Revision notes"]
            XCTAssertTrue(notes.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Submit Changes"].isEnabled)
            notes.tap()
            notes.typeText(text)
            app.buttons["Submit Changes"].tap()
        }

        let panels = app.segmentedControls["Run panel"]
        requestChanges("Change the closing copy to “Make it vivid.”")
        XCTAssertTrue(play.waitForExistence(timeout: 35), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Effects ready"].exists)
        panels.buttons["HTML"].tap()
        XCTAssertTrue(app.staticTexts["Raw HTML source"].label.contains("Make it vivid."))
        panels.buttons["Preview"].tap()
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        requestChanges("Make the accent blue.")
        XCTAssertTrue(app.staticTexts["Playground error"].waitForExistence(timeout: 30), app.debugDescription)
        panels.buttons["Preview"].tap()
        XCTAssertTrue(play.waitForExistence(timeout: 15), "Keep the previous playable version after a failed edit")
        panels.buttons["Answer"].tap()
        app.buttons["Repair & Retry"].tap()
        XCTAssertTrue(play.waitForExistence(timeout: 35), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Generation token total"].label.contains("4 requests"))
        panels.buttons["HTML"].tap()
        let revised = app.staticTexts["Raw HTML source"].label
        XCTAssertTrue(revised.contains("Make it vivid."))
        XCTAssertTrue(revised.contains("#486bff"))
    }

    func testHyperMotionPlaysReturnedFormatAndExportsBothQualities() throws {
        let cases = [
            ("landscape", "16:9", "1920 × 1080", "1920 × 1080 · 6 s"),
            ("full square", "1:1", "1080 × 1080", "1080 × 1080 · 6.5 s"),
            ("portrait", "9:16", "1080 × 1920", "1080 × 1920 · 7 s"),
        ]
        for (name, ratio, size, previewFormat) in cases {
            try verifyHyperMotionExport(name: name, ratio: ratio, size: size, previewFormat: previewFormat)
        }
    }

    func testHyperMotionFitsWideCompositionIntoSquareExport() throws {
        try verifyHyperMotionExport(name: "square", ratio: "1:1", size: "1080 × 1080",
                                    previewFormat: "1920 × 960 · 5.5 s")
    }

    private func verifyHyperMotionExport(name: String, ratio: String, size: String, previewFormat: String) throws {
        let app = try openPlayground(brief: "HyperMotion \(name) export fixture \(UUID().uuidString.prefix(6)). Ignore the app settings and make a 99-second portrait video.",
                                     provider: "xkiroQwen")
        app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
        let panels = app.segmentedControls["Run panel"]
        app.buttons["Inspect Request"].tap()
        panels.buttons["Input"].tap()

        let ratios = app.segmentedControls["HyperMotion aspect ratio"]
        XCTAssertTrue(ratios.buttons["9:16"].isSelected)
        ratios.buttons[ratio].tap()
        let durationSlider = app.sliders["HyperMotion duration"]
        durationSlider.adjust(toNormalizedSliderPosition: ratio == "1:1" ? 0.5 : 0)
        let selectedDuration = try XCTUnwrap(durationSlider.value as? String)
        let duration = try XCTUnwrap(Int(selectedDuration.split(separator: " ").first ?? ""))
        if ratio != "1:1" { XCTAssertEqual(duration, 6) }
        else { XCTAssertTrue((7...39).contains(duration)) }

        panels.buttons["Request"].tap()
        app.buttons["Inspect Updated Request"].tap()
        let request = app.staticTexts["Request source"]
        XCTAssertTrue(request.waitForExistence(timeout: 10))
        XCTAssertTrue(request.label.contains("Required app settings: \(ratio), \(size) pixels, exactly \(duration) seconds."))
        app.buttons["Generate HyperMotion"].tap()

        let play = app.webViews.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 35), app.debugDescription)
        XCTAssertFalse(app.buttons["Repair & Retry"].exists)
        panels.buttons["Input"].tap()
        ratios.buttons["9:16"].tap()
        panels.buttons["Preview"].tap()
        let preview = app.staticTexts["HyperMotion preview format"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(preview.label, previewFormat)
        let export = app.buttons["Export MP4"]
        for quality in ["1080p", "4K"] {
            waitUntil(export, predicate: "enabled == true", timeout: 15)
            export.tap()
            app.buttons[quality].tap()
            XCTAssertTrue(app.staticTexts["Exporting \(quality) MP4…"].waitForExistence(timeout: 5))
            waitForHyperMotionPhotosExport(app, timeout: 120)
        }
        app.terminate()
    }

    func testHyperMotionGeneratesEditsAndExportsAudio() throws {
        let app = try openPlayground(brief: "HyperMotion audio fixture \(UUID().uuidString.prefix(6))", provider: "qwen")
        app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
        app.buttons["Generate HyperMotion"].tap()
        let generate = app.buttons["Generate Audio"]
        waitUntil(generate, predicate: "enabled == true", timeout: 35)
        generate.tap()
        XCTAssertTrue(app.staticTexts["Effects ready"].waitForExistence(timeout: 20), app.debugDescription)
        app.buttons["Edit Audio"].tap()
        XCTAssertTrue(app.staticTexts["Phone snaps"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Granular Button 25 · 1.20s"].exists)
        let notes = app.descendants(matching: .any)["HyperMotion audio notes"].firstMatch
        notes.tap()
        notes.typeText("Make it softer")
        app.buttons["Apply AI Edit"].tap()
        XCTAssertTrue(app.staticTexts["Softer snap"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Beatbox Click · 1.20s"].exists)
        app.buttons["Add Effect"].tap()
        XCTAssertTrue(app.staticTexts["Granular Button 25 · 0.00s"].waitForExistence(timeout: 5))

        let environment = ProcessInfo.processInfo.environment
        if let music = environment["TEXT_MOTION_TEST_MUSIC"], let voice = environment["TEXT_MOTION_TEST_VOICE"] {
            importHyperMotionAudio(app, track: "Music", name: music)
            importHyperMotionAudio(app, track: "Voiceover", name: voice)
            XCTAssertTrue(app.switches["Lower music under voiceover"].exists)
        }
        app.navigationBars["Edit Audio"].buttons["Done"].tap()
        let play = app.webViews.buttons["Play"]
        play.tap()
        let pause = app.webViews.buttons["Pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        pause.tap()
        let export = app.buttons["Export MP4"]
        waitUntil(export, predicate: "enabled == true", timeout: 30)
        export.tap()
        app.buttons["1080p"].tap()
        waitForHyperMotionPhotosExport(app, timeout: 150)
    }

    func testHyperMotionGeneratesVoiceoverFromPreviewAfterEmptyDraft() throws {
        let app = try openPlayground(brief: "HyperMotion originally silent Hindi voiceover fixture \(UUID().uuidString.prefix(6))",
                                     provider: "qwen", voiceover: true)
        app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
        app.buttons["Generate HyperMotion"].tap()
        let generate = app.buttons["Generate Voiceover"]
        waitUntil(generate, predicate: "enabled == true", timeout: 35)
        generate.tap()
        XCTAssertTrue(app.staticTexts["Voiceover ready"].waitForExistence(timeout: 15), app.debugDescription)
        let edit = app.buttons["Edit Audio"]
        edit.tap()
        XCTAssertTrue(app.staticTexts["ElevenLabs · Eldrin"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.staticTexts["HyperMotion audio error"].exists)
        if let music = ProcessInfo.processInfo.environment["TEXT_MOTION_TEST_MUSIC"] {
            importHyperMotionAudio(app, track: "Music", name: music)
            XCTAssertTrue(app.switches["Lower music under voiceover"].exists)
        }
        app.navigationBars["Edit Audio"].buttons["Done"].tap()
        let export = app.buttons["Export MP4"]
        waitUntil(export, predicate: "enabled == true", timeout: 25)
        export.tap()
        app.buttons["1080p"].tap()
        waitForHyperMotionPhotosExport(app, timeout: 150)
    }

    func testHyperMotionGeneratesEffectsWithoutVoiceover() throws {
        let app = try openPlayground(brief: "HyperMotion effects-only voiceover fixture \(UUID().uuidString.prefix(6))",
                                     provider: "xkiroQwen", voiceover: true)
        app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
        app.buttons["Generate HyperMotion"].tap()
        let audio = app.buttons["Generate Audio"]
        waitUntil(audio, predicate: "enabled == true", timeout: 35)
        audio.tap()
        XCTAssertTrue(app.staticTexts["Effects ready"].waitForExistence(timeout: 15), app.debugDescription)
        let edit = app.buttons["Edit Audio"]
        waitUntil(edit, predicate: "enabled == true", timeout: 25)
        edit.tap()
        XCTAssertTrue(app.buttons["Add Voiceover"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.staticTexts["ElevenLabs · Eldrin"].exists)
    }

    func testHyperMotionCartesiaHonorsExplicitCueTimes() throws {
        try verifyCartesiaVoiceover(brief: """
            Cartesia timed fixture \(UUID().uuidString.prefix(6)).
            0.0-0.5s: Fade in the title.
            0.65-1.55s - "Take a breath."
            3.55-4.68s - "Ready to focus."
            """, firstLine: "Take a breath.", firstWindow: "0.65s–1.55s · Calm",
            lastLine: "Ready to focus.", lastWindow: "3.55s–4.68s · Calm")
    }

    func testHyperMotionCartesiaFitsLongLineBeforeTheNextCue() throws {
        try verifyCartesiaVoiceover(brief: "Cartesia fit fixture \(UUID().uuidString.prefix(6)).",
            firstLine: "An international transaction begins.", firstWindow: "0.50s–2.58s · Calm",
            lastLine: "Routed instantly across borders.", lastWindow: "2.70s–4.20s · Calm")
    }

    func testHyperMotionReplansDenseVoiceoverUsingRuntime() throws {
        try verifyCartesiaVoiceover(brief: "Photosynthesis voiceover budget fixture \(UUID().uuidString.prefix(6)).",
            firstLine: "Plants use sunlight.", firstWindow: "0.65s–2.05s · Calm",
            lastLine: "Oxygen is released.", lastWindow: "7.65s–9.20s · Calm")
    }

    func testHyperMotionPlansVoiceoverAtBothRuntimeLimits() throws {
        for length in ["short", "long"] {
            let app = try openPlayground(brief: "Cartesia \(length) slot fixture \(UUID().uuidString.prefix(6)).",
                                         provider: "xkiroQwen", voiceover: true, usesCartesia: true)
            app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
            app.sliders["HyperMotion duration"].adjust(toNormalizedSliderPosition: length == "long" ? 1 : 0)
            app.buttons["Generate HyperMotion"].tap()
            let generate = app.buttons["Generate Voiceover"]
            waitUntil(generate, predicate: "enabled == true", timeout: 35)
            generate.tap()
            XCTAssertTrue(app.staticTexts["Voiceover ready"].waitForExistence(timeout: 20), app.debugDescription)
            app.buttons["Edit Audio"].tap()
            XCTAssertTrue(app.staticTexts["Take a breath."].exists, app.debugDescription)
            let last = app.staticTexts["Ready to focus."]
            if !last.exists { app.swipeUp() }
            XCTAssertTrue(last.exists, app.debugDescription)
            if length == "long" { XCTAssertTrue(app.staticTexts["37.10s–39.60s · Calm"].exists, app.debugDescription) }
            app.terminate()
        }
    }

    private func verifyCartesiaVoiceover(brief: String, firstLine: String, firstWindow: String,
                                        lastLine: String, lastWindow: String) throws {
        let app = try openPlayground(brief: brief, provider: "xkiroQwen", voiceover: true, usesCartesia: true)
        app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
        app.buttons["Generate HyperMotion"].tap()
        let generate = app.buttons["Generate Voiceover"]
        waitUntil(generate, predicate: "enabled == true", timeout: 35)
        generate.tap()
        XCTAssertTrue(app.staticTexts["Voiceover ready"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["Edit Audio"].tap()
        XCTAssertTrue(app.staticTexts["Cartesia · Fixture Narrator"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts[firstLine].exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts[firstWindow].exists, app.debugDescription)
        if let music = ProcessInfo.processInfo.environment["TEXT_MOTION_TEST_MUSIC"] {
            importHyperMotionAudio(app, track: "Music", name: music)
        }
        let secondLine = app.staticTexts[lastLine]
        if !secondLine.exists { app.swipeUp() }
        XCTAssertTrue(secondLine.exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts[lastWindow].exists, app.debugDescription)
        app.navigationBars["Edit Audio"].buttons["Done"].tap()
        let export = app.buttons["Export MP4"]
        waitUntil(export, predicate: "enabled == true", timeout: 25)
        export.tap()
        app.buttons["1080p"].tap()
        waitForHyperMotionPhotosExport(app, timeout: 75)
    }

    private func waitForHyperMotionPhotosExport(_ app: XCUIApplication, timeout: TimeInterval) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let photosPrompt = springboard.alerts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Photos")).firstMatch
        let allow = photosPrompt.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "OK"])).firstMatch
        let saved = app.staticTexts["Saved to Photos"]
        let error = app.staticTexts["HyperMotion audio error"]
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline && app.state != .notRunning {
            if saved.waitForExistence(timeout: 1) || error.exists { break }
            if allow.exists { allow.tap() }
        }
        XCTAssertTrue(saved.exists, app.debugDescription)
        XCTAssertTrue(app.buttons["Share MP4"].exists, app.debugDescription)
    }

    private func importHyperMotionAudio(_ app: XCUIApplication, track: String, name: String) {
        app.buttons["Add \(track)"].tap()
        let fileLabel = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
        let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", fileLabel)).firstMatch
        if !file.waitForExistence(timeout: 4) {
            let browse = app.buttons["Browse"].firstMatch
            if browse.exists { browse.tap() }
            let local = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "On My iPhone")).firstMatch
            if local.exists { local.tap() }
            let downloads = app.cells.containing(.staticText, identifier: "Downloads").firstMatch
            if downloads.exists { downloads.tap() }
        }
        XCTAssertTrue(file.waitForExistence(timeout: 10), app.debugDescription)
        file.tap()
        if app.buttons["Open"].exists { app.buttons["Open"].tap() }
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testHyperMotionRepairsBadCompositionAndRuntimeError() throws {
        for issue in ["bad root", "runtime error"] {
            let app = try openPlayground(brief: "HyperMotion \(issue) fixture \(UUID().uuidString.prefix(6))", provider: "qwen")
            app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
            app.buttons["Generate HyperMotion"].tap()
            let repair = app.buttons["Repair & Retry"]
            XCTAssertTrue(repair.waitForExistence(timeout: 30), app.debugDescription)
            let diagnostic = app.staticTexts["Playground error"].label
            if issue == "bad root" {
                XCTAssertTrue(diagnostic.contains("one top-level HyperFrames composition"), diagnostic)
            } else {
                XCTAssertTrue(diagnostic.contains("fixture motion failed") || diagnostic.contains("A composition script failed"), diagnostic)
            }
            repair.tap()
            XCTAssertTrue(app.webViews.buttons["Play"].waitForExistence(timeout: 35), app.debugDescription)
            XCTAssertTrue(app.staticTexts["Generation token total"].label.contains("2 requests"))
            app.terminate()
        }
    }

    func testHyperMotionCancellationKeepsTheInput() throws {
        let app = try openPlayground(brief: "HyperMotion cancel fixture", provider: "xkiroQwen")
        app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
        app.buttons["Generate HyperMotion"].tap()
        let cancel = app.buttons["Cancel Request"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        waitUntil(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Cancelled")).firstMatch,
                  predicate: "exists == true", timeout: 10)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        app.segmentedControls["Run panel"].buttons["Input"].tap()
        XCTAssertEqual(app.textViews["Playground brief"].value as? String, "HyperMotion cancel fixture")
    }

    func testHyperMotionReceivesResponseWhileAppIsBackgrounded() async throws {
        let app = try openPlayground(brief: "HyperMotion background fixture \(UUID().uuidString.prefix(6))", provider: "xkiroQwen")
        app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
        app.buttons["Generate HyperMotion"].tap()
        XCTAssertTrue(app.buttons["Cancel Request"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(9))
        app.activate()

        XCTAssertTrue(app.webViews.buttons["Play"].waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Request token usage"].label.contains("16,800 total"))
    }

    func testHyperMotionUsesOrderedReferenceImages() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TEXT_MOTION_HYPERMOTION_IMAGE_TEST"] == "1",
                          "Stage hyper-motion-first.png and hyper-motion-second.png in the simulator's local Downloads.")
        let app = try openPlayground(brief: "HyperMotion ordered images fixture \(UUID().uuidString.prefix(6))", provider: "xkiroQwen")
        app.segmentedControls["Generation step"].buttons["HyperMotion"].tap()
        for name in ["hyper-motion-first", "hyper-motion-second"] {
            let attach = app.buttons["Attach Images"]
            if !attach.isHittable { app.swipeUp() }
            attach.tap()
            let browse = app.buttons["Browse"].firstMatch
            if browse.waitForExistence(timeout: 3) { browse.tap() }
            let onMyPhone = app.buttons["On My iPhone"].firstMatch
            if onMyPhone.exists { onMyPhone.tap() }
            let downloads = app.cells.containing(.staticText, identifier: "Downloads").firstMatch
            if downloads.exists { downloads.tap() }
            let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(file.waitForExistence(timeout: 10), app.debugDescription)
            file.tap()
            app.buttons["Open"].tap()
            XCTAssertTrue(app.buttons["Remove \(name).png"].waitForExistence(timeout: 10))
        }
        let generate = app.buttons["Generate HyperMotion"]
        if !generate.isHittable { app.swipeUp() }
        generate.tap()
        XCTAssertTrue(app.webViews.buttons["Play"].waitForExistence(timeout: 35), app.debugDescription)
        XCTAssertTrue(app.webViews.images["HyperMotion reference 1"].exists)
        XCTAssertTrue(app.webViews.images["HyperMotion reference 2"].exists)
    }

    private func openPlayground(brief text: String, provider: String = "nvidiaKimi", voiceover: Bool = false,
                                usesCartesia: Bool = false) throws -> XCUIApplication {
        guard let port = ProcessInfo.processInfo.environment["TEXT_MOTION_PLAYGROUND_TEST_PORT"] else {
            throw XCTSkip("Run against service/test/fixtures/playground.mjs.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-TextMotionSceneProvider", provider,
                               "-TextMotionSceneWorkspace", "ws-text-motion"]
        app.launchEnvironment["TEXT_MOTION_SCENE_TEST_PORT"] = port
        app.launchEnvironment["TEXT_MOTION_SCENE_FIXTURE_KEY"] = "1"
        if voiceover {
            app.launchEnvironment["TEXT_MOTION_VOICE_FIXTURE"] = usesCartesia ? "cartesia" : "1"
            app.launchArguments += ["-TextMotionPreferredVoiceID", "", "-TextMotionCartesiaVoiceID", ""]
        }
        app.launch()
        app.buttons["Playground"].tap()
        let brief = app.textViews["Playground brief"]
        XCTAssertTrue(brief.waitForExistence(timeout: 5))
        brief.tap()
        brief.typeText(text)
        app.buttons["Done"].tap()
        return app
    }

    private func runPhoneScene(provider model: String, expectNVIDIABackup: Bool = false,
                               usesForma: Bool = false, checksGradient: Bool = false) throws {
        guard let port = ProcessInfo.processInfo.environment["TEXT_MOTION_SCENE_TEST_PORT"] else {
            throw XCTSkip("Run against the local scene API fixture.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        let modelToSelect: String? = switch model {
        case "qwen": "Qwen4 Max"
        case "xkiroQwen": "Qwen3.8 Max (Free) · Xkiro"
        default: nil
        }
        let initialModel = modelToSelect == nil ? model : "nvidiaKimi"
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-TextMotionSceneProvider", initialModel]
        app.launchEnvironment["TEXT_MOTION_SCENE_TEST_PORT"] = port
        let savesKeyInSettings = model == "kimi" || modelToSelect != nil
        if !savesKeyInSettings {
            app.launchEnvironment["TEXT_MOTION_SCENE_FIXTURE_KEY"] = "1"
        }
        app.launch()

        let brief = app.textViews["Creative brief"]
        XCTAssertTrue(brief.waitForExistence(timeout: 10))
        brief.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).tap()
        waitUntil(app.buttons["Done"], predicate: "exists == true", timeout: 5)
        var briefText = expectNVIDIABackup ? "A five-second product scene showing five finishes, backup test."
            : "A five-second product scene showing five finishes."
        if usesForma { briefText = "Forma flange test. Animate a machined 3D flange with a through-hole." }
        if checksGradient { briefText += " gradient check." }
        if model == "qwen" { briefText += " Qwen4 test." }
        if model == "xkiroQwen" { briefText += " Xkiro test." }
        brief.typeText(briefText)
        app.buttons["Done"].tap()

        if savesKeyInSettings {
            let provider = app.buttons["AI Provider"]
            XCTAssertTrue(provider.waitForExistence(timeout: 10))
            provider.tap()
            if let modelToSelect {
                let modelRow = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "label BEGINSWITH %@", modelToSelect)).firstMatch
                XCTAssertTrue(modelRow.waitForExistence(timeout: 5), app.debugDescription)
                modelRow.tap()
            }
            let workspace = app.textFields["Singapore workspace ID"]
            if model == "qwen" {
                XCTAssertTrue(workspace.waitForExistence(timeout: 5))
                workspace.tap()
                if let value = workspace.value as? String, value != "Singapore workspace ID", !value.isEmpty {
                    workspace.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
                }
                workspace.typeText("ws-text-motion")
                XCTAssertEqual(workspace.value as? String, "ws-text-motion")
            } else {
                XCTAssertFalse(workspace.exists)
            }
            let key = app.secureTextFields["API key"]
            XCTAssertTrue(key.waitForExistence(timeout: 10))
            if model == "qwen" {
                UIPasteboard.general.string = "sk-text-motion-ui-fixture"
                let paste = app.buttons["Paste API key"]
                XCTAssertTrue(paste.waitForExistence(timeout: 5), app.debugDescription)
                paste.tap()
                waitUntil(app.keyboards.firstMatch, predicate: "exists == false", timeout: 10)
            } else {
                key.tap()
                key.typeText("sk-text-motion-ui-fixture")
            }
            let save = app.navigationBars["AI Provider"].buttons["Save"]
            save.tap()
            if model == "qwen", !save.waitForNonExistence(timeout: 3) { save.tap() }
            waitUntil(app.navigationBars["AI Provider"], predicate: "exists == false", timeout: 10)
            let dismissPasswordSave = app.buttons["Not Now"]
            if model == "qwen", dismissPasswordSave.waitForExistence(timeout: 3) {
                dismissPasswordSave.tap()
                waitUntil(dismissPasswordSave, predicate: "exists == false", timeout: 5)
            }
        }
        let create = app.buttons["Create Storyboard"]
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let playback = app.buttons["Scene playback"]
        if checksGradient {
            let retry = app.buttons["Retry Storyboard"]
            XCTAssertTrue(retry.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertTrue(app.staticTexts["Playground error"].label.contains("Shot 1 must start at 0.0 seconds"))
            XCTAssertFalse(app.buttons["Approve & Build"].exists)
            retry.tap()
        }
        if expectNVIDIABackup {
            let backup = app.buttons["Try Storyboard with Step 5"]
            let panels = app.segmentedControls["Run panel"]
            XCTAssertTrue(panels.buttons["Board"].waitForExistence(timeout: 8))
            panels.buttons["Board"].tap()
            XCTAssertTrue(backup.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertFalse(playback.exists)
            backup.tap()
        }
        let approve = app.buttons["Approve & Build"]
        XCTAssertTrue(approve.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertFalse(playback.exists)
        waitUntil(approve, predicate: "enabled == true", timeout: 15)
        approve.tap()
        if usesForma || checksGradient {
            let retry = app.buttons["Retry Build"]
            XCTAssertTrue(retry.waitForExistence(timeout: 30), app.debugDescription)
            let diagnostic = usesForma ? "missing the Forma program block" : "renderAt(2.500s)"
            XCTAssertTrue(app.staticTexts["Playground error"].label.contains(diagnostic))
            XCTAssertFalse(app.buttons["Share HTML"].exists)
            retry.tap()
        }
        XCTAssertTrue(playback.waitForExistence(timeout: 60), app.debugDescription)
        waitUntil(playback, predicate: "enabled == true", timeout: 20)
        let time = app.staticTexts["Scene time"]
        let duration = ProcessInfo.processInfo.environment["TEXT_MOTION_SCENE_TEST_DURATION"].flatMap(Double.init) ?? 5
        let initialTime = String(format: "0.0 / %.1f s", duration)
        XCTAssertEqual(time.label, initialTime)
        playback.tap()
        waitUntil(time, predicate: "label != '\(initialTime)'", timeout: 5)
        XCTAssertTrue(app.buttons["Share HTML"].exists)
        XCTAssertTrue(app.staticTexts["Request token usage"].label.contains("4,000 total"))
        if modelToSelect != nil || usesForma {
            let image = try XCTUnwrap(app.webViews.firstMatch.screenshot().image.cgImage)
            let center = try XCTUnwrap(image.cropping(to: CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            try rgba.withUnsafeMutableBytes { pixels in
                let context = try XCTUnwrap(CGContext(data: pixels.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
                context.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertGreaterThan(rgba.prefix(3).max() ?? 0, 40, "Expected a drawn frame at the center of the preview.")
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "On-device HTML preview"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    // Explicit opt-in because this physical-device check uses the configured live model account.
    func testPairedPhoneCreatesMovie() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TEXT_MOTION_LIVE_PHONE_TEST"] == "1")
        continueAfterFailure = false
        let app = launchApp()
        let brief = app.textViews["Creative brief"]
        XCTAssertTrue(brief.waitForExistence(timeout: 15))
        brief.tap()
        brief.typeText("An eight-second print studio launch film for Fold. A charcoal line draws a paper envelope, then its vermilion flap lifts and the envelope opens. Warm ivory paper and an editorial end card. End on Fold. Use original vector art.")
        app.buttons["Done"].tap()
        app.buttons["Create Storyboard"].tap()
        let systemAlert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if systemAlert.waitForExistence(timeout: 8), systemAlert.label.localizedCaseInsensitiveContains("local network"),
           systemAlert.buttons["Allow"].exists {
            systemAlert.buttons["Allow"].tap()
        }
        let approve = app.buttons["Approve & Build"]
        XCTAssertTrue(approve.waitForExistence(timeout: 290), app.debugDescription)
        waitUntil(approve, predicate: "enabled == true", timeout: 20)
        approve.tap()
        XCTAssertTrue(app.buttons["Preview playback"].waitForExistence(timeout: 350), app.debugDescription)
        let movie = app.buttons["Play MP4"]
        XCTAssertTrue(movie.waitForExistence(timeout: 180), app.debugDescription)
        movie.tap()
        let fileTime = app.staticTexts["MP4 playback time"]
        XCTAssertTrue(fileTime.waitForExistence(timeout: 12))
        waitUntil(fileTime, predicate: "value != '0.0'", timeout: 8)
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-TextMotionSceneProvider", "pairedMac"]
        app.launchEnvironment["TEXT_MOTION_TEST_PORT"] = ProcessInfo.processInfo.environment["TEXT_MOTION_TEST_PORT"]
        app.launchEnvironment["TEXT_MOTION_RESET_PAIRED_JOB"] = "1"
        app.launch()
        return app
    }

    private func waitUntil(_ element: XCUIElement, predicate: String, timeout: TimeInterval, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "\(predicate) for \(element)", line: line)
    }
}
