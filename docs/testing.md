# Testing

## Flow Motion studio

From the workspace root, start the local fixture. It uses stub provider responses.

```sh
node service/test/fixtures/studio.mjs
```

With the simulator booted, run the shared scheme in a second Terminal. Adjust the destination to match your simulator.

```sh
TEST_RUNNER_TEXT_MOTION_SCENE_TEST_PORT=18893 \
xcodebuild -project app/TextMotion.xcodeproj -scheme TextMotion \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' \
  -parallel-testing-enabled NO \
  -only-testing:TextMotionUITests/StudioFlowTests test
```

The suite covers Qwen generation through the relay, direct Qwen repair after an invalid composition, cancellation with the saved prompt, and a response that arrives while the app is backgrounded. It also plays a saved project, restores SFX and voiceover after relaunch, revises the composition, and checks export cancellation followed by a successful 1080p export. FFmpeg supplies fixture speech.

## HyperFrames capture

Run `npm test` from `service/` to verify landscape, square, and portrait capture geometry in Chrome. Set `CHROME` to the Chrome executable if it is installed outside the default Google Chrome app bundle.
