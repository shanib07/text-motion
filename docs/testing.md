# Testing

Use the direct-provider simulator fixture for the iPhone storyboard and HTML workflow. The Paired Mac checks below use temporary project folders, Chrome, and FFmpeg. Record observed results in [current state](current-state.md).

## Direct iPhone workflow

From the workspace root, start the fixture in one terminal. It uses local mock replies and never contacts a live provider.

```sh
node service/test/fixtures/playground.mjs
```

In another terminal, run the checks on an installed iPhone 17 Pro Simulator. Adjust the destination to match your simulator.

```sh
TEST_RUNNER_TEXT_MOTION_SCENE_TEST_PORT=18893 \
TEST_RUNNER_TEXT_MOTION_PLAYGROUND_TEST_PORT=18893 \
xcodebuild -project app/TextMotion.xcodeproj -scheme TextMotion \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' \
  -parallel-testing-enabled NO \
  -only-testing:TextMotionUITests/MockFlowTests/testPlaygroundShowsLiveKimiAnswerAndCopiesRawHTML \
  -only-testing:TextMotionUITests/MockFlowTests/testPlaygroundReportsTokenUsageAfterLengthFinish \
  -only-testing:TextMotionUITests/MockFlowTests/testPlaygroundRetainsKimiErrorsAndPartialAnswer \
  -only-testing:TextMotionUITests/MockFlowTests/testPhoneRunsCloudSceneWithItsOwnPlayback test
```

The tests check that approval sends the revised board, that storyboard and animation keep separate diagnostics, and that counts are retained from both complete JSON responses and streamed usage events. They also check that a truncated stream can report usage after `finish_reason: length` and that an interrupted response without usage shows counts as unavailable.

For generation repair, use the same fixture with these simulator tests:

- `testPhoneRepairsStoryboardTimingAndGradientError` checks that a storyboard with an invalid starting time cannot be approved, that a later Canvas gradient error is caught before Share HTML is offered, and that each retry sends the failed output and its diagnostic.
- `testPhoneRetriesMissingFormaProgramAndPreviewsEmbeddedModel` checks that Retry Build carries the Forma error and the approved board. The replacement uses `metalness` in a Forma material call so the test also exercises local normalization before preview.
- `testPhoneRunsQwenScene` checks that Qwen4 Max storyboard and animation requests enable thinking without app-injected `thinking_budget`, `max_completion_tokens`, or `max_tokens` fields, then verifies normal playback through the approval flow.
- `testPlaygroundEditsAndResetsSeparateStagePrompts` checks that each edited system prompt reaches the provider at its own stage and that resetting the animation prompt allows a rebuild from the same approved board.

The uncapped Qwen assertion means only that Text Motion does not add a token budget. It does not bypass Model Studio quota, model limits, network/request timeouts, or the 1 MiB complete-HTML safety check.

## HyperMotion on iPhone

Use the same loopback fixture and simulator test environment above. The HyperMotion tests verify the bundled authoring context, the omitted desktop setup sections, verbatim user copy, one-call generation, local playback and seeking, validation failures, repair, and cancellation. To run `testHyperMotionUsesOrderedReferenceImages`, put two different PNGs named `hyper-motion-first.png` and `hyper-motion-second.png` in the simulator's **On My iPhone → Downloads** folder and set `TEST_RUNNER_TEXT_MOTION_HYPERMOTION_IMAGE_TEST=1`.

`testHyperMotionRevisesTheFullPlayableHTMLAndRepairsTheRevision` checks that successive edit requests carry the full latest playable HTML and notes. It also checks preview and audio retention after an edit, and repair after an invalid response.

`testHyperMotionReceivesResponseWhileAppIsBackgrounded` switches to the Home Screen during a delayed provider response, then returns and checks for a playable preview from that request. Use a physical iPhone on iOS 26 or later to verify the system-controlled background task during a longer request with the screen locked.

`testHyperMotionGeneratesEditsAndExportsAudio` and `testHyperMotionGeneratesVoiceoverFromPreviewAfterEmptyDraft` use the Alibaba Cloud selection. The fixture checks that composition uses `qwen4-max` and that sound-effect and narration requests use `qwen3.8-max` with thinking disabled.

The fixture at `service/test/fixtures/hypermotion/index.html` expects the host to load GSAP. For an official CLI check, copy the fixture into a temporary project, add `<script src="lib/gsap.min.js"></script>` to the document head, and copy `service/node_modules/gsap/dist/gsap.min.js` to that path in the temporary project. Run `npx hyperframes@0.10.30 check --json <project-directory>` with Chrome and Node 22.19 or later.

Run `node --test service/test/hypermotion-capture.test.mjs` from the workspace root to verify the browser capture geometry. `testHyperMotionPlaysReturnedFormatAndExportsBothQualities` exports 16:9, 1:1, and 9:16 in 1080p and 4K. `testHyperMotionFitsWideCompositionIntoSquareExport` returns a 1920 × 960 composition for a square request and exercises both quality options. The fixtures place a different color in each corner so decoded frames reveal black bands, cropping, and shifts.

## Known-good fixture

Use the brief “Make a bold launch teaser for a note-taking app. Start calmly, emphasize the word ‘focus,’ and finish on a clean title card.” The deterministic mock uses a restrained word rise, a shared accent shape that moves between beats, and a final centered title. Store the brief and expected plan with the service tests. Keep the scene template in one place for both runtime and tests.

| Beat | Time | Expected copy without exact input |
| --- | --- | --- |
| 1 | 0.0–1.5 s | A place to think. |
| 2 | 1.5–3.5 s | Less noise. |
| 3 | 3.5–5.5 s | More focus. |
| 4 | 5.5–7.5 s | Find your next idea. |
| 5 | 7.5–10.0 s | Make it clear. |

For the fixture revision “Hold the title longer,” expect beat 4 to end at 7.0 seconds and beat 5 to start at 7.0 seconds. The revised storyboard and built animation should show the new boundary while preserving the five beats and 10-second total.

## Service and renderer checks

| Case | Pass condition |
| --- | --- |
| Mock without credentials | Start with `ANTHROPIC_API_KEY` and `OPENAI_API_KEY` unset. Create, revise, approve, build, and export. The project reports `mock`, no external provider calls occur, and the MP4 plays. |
| Approval gate | Spy on `generateAnimation`. Creating a storyboard and requesting changes both leave the call count at zero and return no animation artifact. Export before a validated build is rejected. Approval carrying the current displayed revision and hash persists an approval record before the first call. |
| Revision and stale responses | Keep the original storyboard, approve the revised one, and reject approval with the old revision ID or a mismatched hash. A new revision after a build requires fresh approval. Simulate a late worker completion or app poll and verify that it cannot replace a newer active revision or project. |
| Duplicate requests and interruption | Replay the same `Idempotency-Key` and verify that a single job exists. Submit a conflicting mutation while busy and expect `409`. Restart the service mid-job and confirm it reports interruption, serves only committed artifacts, and supports the appropriate retry. |
| Exact copy | Submit mixed case, accented or composed/decomposed characters, emoji, curly punctuation, repeated spaces, line breaks, and text containing HTML delimiters. Check byte-for-byte reconstruction from beat ranges and the strings handed to the animation text painter. Check the storyboard and rendered holds visually for the same wording and explicit line breaks. Include a one-word case with non-text beats. |
| Long copy and clipping | Use a long line that can wrap, a long unbroken token, and copy that cannot fit. Check the 8% safe area, minimum type size, word reveal, and readability during holds and transitions. The fit case preserves all copy. The overflow case reports that the copy needs editing while retaining the original input. |
| Deterministic frame contract | Check `#c`, `ready`, `TOTAL`, initial `?t=`, and scale 1 and 2 backing sizes. Sample the five `stillAtMs` timestamps and the start, middle, and end of every transition. Hash frames at the same time before and after seeking elsewhere in the same browser. Inspect the frame sequence for continuity, line breaks, readable holds, and clipping. |
| Browser and project boundaries | Give a fixture benign requests to a test URL, a loopback canary, a WebSocket, or a path outside its job. Verify that none reaches the destination or reads a sibling artifact. Verify that the worker and its children receive no provider credentials. Confirm that untested candidate HTML is unavailable through the artifact routes. |
| Bad build and bounded repair | Use candidates with a missing canvas, wrong duration, runtime exception, or rejected or nonresolving `ready`. Confirm the build deadline tears down the worker and the storyboard remains available. With a stub live provider, a bad candidate gets one repair. Verify both the repaired success path and the second failure path without publication. |
| Export failure and retry | Simulate an unavailable encoder, write failure, export timeout, and invalid probe result. Check the failed job, worker cleanup, and absence of a downloadable partial file. Retry on the same validated build after restoring the dependency. Verify the animation source hash remains the same. |
| MP4 format | Use `ffprobe` to check for one video stream and zero audio streams. Expect `h264`, `yuv420p`, 1080 × 1920, 30/1 fps, 300 decoded frames, and 10.0 seconds within one frame of container reporting. Compare decoded stills with the validated canvas at several matching timestamps, allowing for H.264 compression. [ffprobe documentation](https://ffmpeg.org/ffprobe.html) |

Once the service creates `output.mp4`, inspect it with this command from its directory.

```sh
ffprobe -v error -count_frames -show_streams -show_format -of json output.mp4
```

## Simulator walkthrough

With the mock service running, `testPairedMacRestoresExportAfterRelaunch` closes the app after an approved build opens Preview, then relaunches and checks that the MP4 from the existing job is playable and shareable.

1. Run the service in mock mode. Enter the fixture brief and confirm Create shows progress and the Storyboard loads `storyboard.html` with five readable portrait cards and the Sample label.
2. Request a revision. Check that the visible revision changes only after it loads, and that approval targets the updated board. Verify a failed revision leaves the previously displayed board usable.
3. Approve and build. Wait for `animation.html` to load paused, then play, pause, seek backward and forward, and scrub across beat boundaries and to 10 seconds. Check that time and picture agree, playback stops at the final frame, and the final title is held. Compare paused WebKit frames with Chrome stills for composition, text, and key positions.
4. Export, wait for the download, play the local MP4 to its end, and open the share sheet. Check that the artwork contains only the animation and that the file can be shared from the local download.
5. Stop the service during a request and verify the app keeps the brief or last usable artifact, shows an actionable error, and recovers after reconnecting. Verify a WebView load or playback failure provides a reload path without altering the approved version.
