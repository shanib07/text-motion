# Current state

Last updated December 12, 2026. The direct iPhone workflow and the Paired Mac service are available.

## Background generation and relaunch

On iPhone 17 Pro Simulator, HyperMotion received a delayed fixture response while the Home Screen was open and showed a playable preview after reopening Text Motion. The Paired Mac relaunch test retrieved the MP4 from the original project after terminating the app in Preview. The mock service recorded one storyboard, one build, and one export. Direct Qwen storyboard and animation generation and HyperMotion cancellation also passed with the local fixtures.

The iPhone build contains the iOS 26 continuous background task registration. Long runs on a locked physical iPhone still need verification. [Background generation checks](testing.md#hypermotion-on-iphone)

## Direct iPhone workflow and token usage

Create and Playground send a storyboard request, show numbered stills, and wait for **Approve & Build** before submitting the approved storyboard for full HTML generation. Each step has its own request, response, provider reasoning when available, and raw events. The token panel shows reported usage per request and totals across the current generation, including revisions and retries.

The direct workflow passed seven iPhone Simulator tests with a local provider fixture. Those checks covered the approval gate, revised boards, separate traces, generated and pasted HTML playback, partial responses, and provider response formats. The token update passed four targeted simulator tests covering streamed usage, Moonshot-style JSON, a missing usage report, and usage arriving after a `length` finish reason. The verified token build was installed on the connected development iPhone. The tests used no provider credits. [Reproduce the simulator checks](testing.md#direct-iphone-workflow)

The iPhone now validates storyboard times and SVG stills before approval. It compiles required Forma geometry and samples animation frames in an offline WebView before enabling preview or sharing. Retry requests carry the failure diagnostic and the prior output when it fits the repair request. The Forma compiler accepts the reported `metalness` spelling in generated material calls by translating it to `metallic`. Playground exposes the full storyboard and animation system prompts for editing, with independent save/reset controls and the approved storyboard passed into animation requests.

On December 8, all 22 service tests passed. Four targeted iPhone 17 Pro Simulator tests passed with a local provider fixture across separate runs, covering a storyboard timing repair, a Canvas gradient error at 2.5 seconds, Forma recovery, uncapped Qwen request fields, editable Playground prompts, and approval of a revised storyboard. The original NOIR answer compiled and passed the offline Chrome scene check at 1080 × 1920, 25 fps and 10 seconds. Qwen4 Max sends `enable_thinking: true` without app-set `thinking_budget`, `max_completion_tokens`, or `max_tokens`; provider/account defaults and the documented timeouts still apply. [Reproduce the generation repair checks](testing.md#direct-iphone-workflow)

## HyperMotion output settings

Playground sends the selected 16:9, 1:1, or 9:16 canvas and 6–40 second duration in the system prompt. The preview follows the returned composition. **Export MP4** uses the requested ratio at 1080p or 4K and keeps the composition's runtime. The artwork fits inside the export canvas and its edge colors fill any extra space. Exports save directly to Photos with add-only permission. [HyperMotion simulator setup](testing.md#hypermotion-on-iphone)

Export uses a separate WebView with iOS scroll-edge effects hidden. The encoder checks the finished MP4 dimensions before it can be saved. The iPhone Simulator saved and verified all three ratios at both qualities, including a 1920 × 960 source fitted into square output. On the connected iPhone 17 Pro Max, six local fixture MP4s passed dimension and decoded-frame checks. The landscape and square probes used 1920 × 960 source artwork. Frames near the start, middle, and end preserved all four corners and the expected edge colors.

## Workspace

- `saas-animation v2.skill` is the original ZIP archive. Its skill instructions, storyboard template, style rules, and renderer informed the approval flow and frame-by-frame export.
- `service/` contains the Paired Mac API, file-based project store, provider adapters, mock workflow, templates, Chrome and FFmpeg worker, and test fixtures. Generated projects and installed dependencies are ignored by version control.
- `app/` contains the SwiftUI app, its Xcode project, and XCTest UI workflows. The Debug target can connect to the paired mock service on `127.0.0.1:8787` or to the direct-provider test fixture. The Mac service persists revisions, approvals, and builds for paired projects.
- Mock mode uses a deterministic five-beat plan and a known-good Canvas scene. It records revision notes and lengthens the final hold in a reference revision. Claude mode uses the same screens and API.

## Milestone 1 — Mac service

The test ran with Claude and OpenAI key variables unset, using Node 26.4.0, Playwright Core 1.65.1, Google Chrome 158.0.8127.37, and FFmpeg/ffprobe 8.1.1. It submitted the note-taking fixture with exact copy and verified five static cards, the original board's immutability, and preservation of copy including repeated spaces and an accent. The fixture revision moved the title start from 7.5 to 7.0 seconds. The service rejected the old revision and a mismatched storyboard hash, persisted the valid approval, and published the validated animation from that revision.

The retained run exported the same animation bytes served by the API. Export completed in 4.8 seconds. Independent `ffprobe` verification found one H.264 `yuv420p` video stream at 1080 × 1920, 30 fps, and 300 decoded frames over 10.0 seconds. FFmpeg decoded the full file with no errors. A repeated export returned the original completed result.

Opened the revised storyboard in Chrome at a phone-sized viewport, checked the animation's `?t=` and `?scale=2` behavior and seek control, and played the exported MP4 to the end in Chrome. Reviewed sampled MP4 stills for all five beats.

### Reproduce the run

From the workspace root, install the pinned dependency and run the test. The `MOTION_TEST_DATA_DIR` setting keeps the generated project on disk and the test prints the MP4 path.

```sh
cd service
npm install --ignore-scripts
env -u ANTHROPIC_API_KEY -u OPENAI_API_KEY MOTION_TEST_DATA_DIR=data npm test
```

From the exported file's directory, run the independent checks.

```sh
ffprobe -v error -count_frames -show_streams -show_format -of json output.mp4
ffmpeg -v error -xerror -i output.mp4 -f null -
```

The reviewed artifacts are the [approved storyboard](../service/data/40ffcdff-51e3-43b6-a516-ba5a2180d058/revisions/352f55a4-ee60-4492-a8b4-baf592da1337/storyboard.html), [validated animation](../service/data/40ffcdff-51e3-43b6-a516-ba5a2180d058/revisions/352f55a4-ee60-4492-a8b4-baf592da1337/builds/710fd898-d9a7-4a8e-a298-06a2aebac9de/animation.html), and [exported MP4](../service/data/40ffcdff-51e3-43b6-a516-ba5a2180d058/revisions/352f55a4-ee60-4492-a8b4-baf592da1337/builds/710fd898-d9a7-4a8e-a298-06a2aebac9de/output.mp4).

## Milestone 2 — SwiftUI Simulator app

Built and tested with Xcode 27.2 on an iPhone 17 Pro Simulator running iOS 26.5. The UI test entered a brief and multiline exact copy, opened the static storyboard in `WKWebView`, requested a longer title hold, and approved revision 2 after the revised page loaded. The service metadata contained a single approval for revision 2. The stored copy preserved the line breaks and doubled space.

The animation started paused, then played, paused, scrubbed past the 7-second beat boundary, and resumed to the 10-second end. The Mac service exported the approved build and the app downloaded the MP4. AVKit played the local download to 10 seconds. The iOS share sheet identified it as a video, and **Save to Files** saved a copy under **On My iPhone**. The service export, app download, and local Files copy had identical SHA-256 hashes. The verified format was a silent 1080 × 1920 H.264 MP4 with 300 frames over 10 seconds at 30 fps.

Both provider key variables were unset. The app talks to the loopback API through native `URLSession`, with a Debug HTTP exception for `127.0.0.1`. The two WebViews load the downloaded HTML from memory, with requests to network and file URLs blocked. The storyboard opens with JavaScript disabled.

The final UI test passed in 63.5 seconds. The Simulator's Files copy is named `-UI-BDCC922F.mp4`. The service retains the [approved storyboard](../service/data/588b8a1f-5194-48ca-8f75-f4c6bfcacc4d/revisions/25e0f767-abb7-40a6-8bdb-0a480bfa968c/storyboard.html) and [verified MP4](../service/data/588b8a1f-5194-48ca-8f75-f4c6bfcacc4d/revisions/25e0f767-abb7-40a6-8bdb-0a480bfa968c/builds/50997536-de63-4c45-b1cf-a6112f45ca2d/output.mp4).

### Reproduce the Simulator run

From `service/`, start the mock API.

```sh
env -u ANTHROPIC_API_KEY -u OPENAI_API_KEY npm start
```

From the workspace root, run the shared scheme's UI test on the installed iPhone Simulator. The test saves one uniquely named MP4 on that Simulator.

```sh
env -u ANTHROPIC_API_KEY -u OPENAI_API_KEY xcodebuild \
  -project app/TextMotion.xcodeproj -scheme TextMotion \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' \
  -parallel-testing-enabled NO test
```

## Claude setup and verification

Run `npm run setup:claude` from `service/` and paste the Claude Console API key at the hidden Terminal prompt. The setup script writes `service/.env.local` with permissions `0600`. `npm run check:claude` checks model access, and `npm run start:claude` starts the service using `claude-opus-5-5`. Open a new project in the Simulator to use this mode. Setup and the example brief are in the [README](../README.md).

The service validates structured Claude storyboards, preserves supplied copy, and calls Claude for scene-specific accent motion only after recording approval. The accepted code is limited to numeric calculations and the trusted renderer draws the approved copy. The worker draws the full export timeline before publishing the animation. A failed generated scene gets up to one repair request for the same approved revision. [Storyboard instructions](../service/prompts/storyboard.md), [animation instructions](../service/prompts/animation.md)

Verified the hidden Terminal prompt and file mode with an isolated test credential. The Node tests passed with API keys unset. The mock HTTP flow and a stubbed Claude flow both produced real MP4s through Chrome and FFmpeg. The tests covered exact copy, approval recorded before generation, one repair after Chrome rejected invalid geometry, refusal to publish two invalid candidates, and a successful export retry after an encoder failure. Direct Claude API verification requires a Claude Console key.

## OpusTokens setup and verification

Text Motion has a separate gateway mode that uses the OpusTokens endpoint from the setup guide. `npm run setup:opustokens` saves the bearer token in ignored `service/.env.opustokens` with permissions `0600`. `npm run check:opustokens` checks model access and `npm run start:opustokens` opens the gateway-backed service on `127.0.0.1:8787`. The app uses this mode when the user creates a new project while that service is running. [OpusTokens setup](../README.md#run-with-opustokens)

The supplied token passed authenticated model discovery. The gateway listed `claude-opus-5-5` and completed a streaming Messages probe. Initial storyboard runs returned a `429` retry message inside an HTTP `200` stream. Text Motion surfaces this as a retryable rate-limit error. The credential-free suite passed six tests, including gateway stream parsing and wrapped rate limits. The gateway service and the Simulator app launched successfully.

The later live test through the Mac service generated a five-beat storyboard with the supplied copy intact. Claude declined the first revision and the previous board stayed available. A second revision moved the final title from 7.5 to 6.8 seconds. The service recorded approval of that revision's storyboard hash, generated and validated the scene, then exported the same animation bytes. Independent `ffprobe` and a full FFmpeg decode verified one silent H.264 video stream at 1080 × 1920, 30 fps, and 300 frames over 10.0 seconds. The test also inspected stills from all five beats. [Approved live storyboard](../service/data/c7ec589a-c2f5-4144-87a8-f2c7e946c407/revisions/bddfa97c-7c8e-4cce-844a-123b7e37c88d/storyboard.html), [verified live MP4](../service/data/c7ec589a-c2f5-4144-87a8-f2c7e946c407/revisions/bddfa97c-7c8e-4cce-844a-123b7e37c88d/builds/16ca747e-9679-4556-a9fa-c5ebe5fd28af/output.mp4)

## Next task

Run the remaining copy-fit, browser isolation, interruption, and timeout cases in the [testing matrix](testing.md).

## Recovery when Claude declines an animation build

An approved storyboard remains buildable if Claude declines to write the animation. The service switches to its built-in motion renderer and keeps the approved copy, timing, layout, and colors. Retrying a saved refusal for the same revision immediately uses local motion. The build records that source, and the updated Preview screen labels it **Local motion**.

Verified the fix on the original failed project in the iPhone 17 Pro Simulator. Approve & Build recovered the same storyboard revision, and Export MP4 finished in the app. The export matched the validated animation source. `ffprobe` and a full FFmpeg decode verified a silent H.264 MP4 at 1080 × 1920, 30 fps, and 300 frames over 10 seconds. All seven Node tests passed and the updated SwiftUI target compiled.

After each milestone, record the commands used, the observed results, and the next concrete task here.
