# Implementation plan

These milestones describe the original Mac-backed MVP. See [current state](current-state.md) for the direct iPhone storyboard workflow and token usage verification.

## 1. Prove the mock path on the Mac

Create the local Node service, project metadata store, and deterministic fixture. Add the project-owned storyboard template and known-good animation scene. Implement create, revise, approve and build, job polling, artifact retrieval, and export. Record the approval before any animation generation. Adapt the archive's frame sampling approach to the portrait contract and use the basic worker restrictions from the start. Make mock mode the default and add a service-level end-to-end test.

**Acceptance check** — With Claude and OpenAI key variables unset and no iPhone app, submit the fixture, open the five-card `storyboard.html`, and confirm no animation has been generated. Request “Hold the title longer,” approve the newly displayed revision, and poll until its `animation.html` is validated. Export that build and play `output.mp4`. Confirm the recorded revision and animation hash match the build and export, and verify the silent 1080 × 1920, 30 fps, 300-frame H.264 MP4 with `ffprobe`.

## 2. Build the Simulator UI around that service

Create the SwiftUI target and its three screens. Add one shared project model and a typed `URLSession` client. Confirm debug loopback access on the chosen Simulator. Load the static storyboard, wait for navigation to finish before enabling approval, and pass the hash of the displayed HTML when approving. Add the `WKWebView` playback wrapper, native play/pause and scrub controls, MP4 download, AVKit playback, and share sheet. Show the Sample label and actionable loading and error states.

**Acceptance check** — On the iPhone Simulator, enter the note-taking brief and exact copy. Request a change, approve the refreshed storyboard, play and scrub the matching animation, then download, play, and open the share sheet for the exported MP4. Complete the run in mock mode with no credentials.

## 3. Verify render and failure paths

Exercise exact-copy layout, deterministic frame sampling, Chromium and WebKit playback, isolation, timeouts, duplicate requests, stale results, service interruption, and MP4 verification. Inspect frames around each transition and check the readable title hold. Time a full export on the development Mac and use the result to confirm or adjust the provisional export timeout. Test the one-repair policy with an injected stub provider before using any live credentials. See the full [testing matrix](testing.md).

**Acceptance check** — Record passing results for the fixture and failure cases. Show that a bad build stays unpublished, a revision failure leaves the previously displayed board usable, and an encoder failure leaves the current preview usable. Retry the export successfully and record the measured render time and file properties.

## 4. Connect one live AI provider when a key is available

Select Claude or OpenAI based on the supplied key. Add one adapter behind `generateStoryboard` and `generateAnimation`. Send the validated storyboard context and the fixed HTML render contract to the provider. Store the key only in the Node service environment, validate provider results through the same pipeline, and keep mock mode runnable without credentials.

**Acceptance check** — With the selected key configured, submit a new brief, approve its storyboard, and demonstrate that the provider writes scene-specific code from the approved revision. Preview and export the verified MP4 through the same Simulator screens. Re-run the mock workflow with the key unset and confirm that the app and service contract stays the same.

At the end of each milestone, record the commands used, the artifacts checked, and the next concrete task in [current state](current-state.md).
