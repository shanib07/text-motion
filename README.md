# Text Motion

Text Motion makes short vertical motion graphics from a written brief, with optional reference images and exact on-screen copy. Choose Kimi K3.1 Pro via NVIDIA, Kimi K3, Qwen4 Max, or Qwen3.8 Max (Free) via Xkiro in **AI Provider**, then tap **Create Storyboard**. After approval, the iPhone asks the model to write an HTML scene and plays it locally. The **Paired Mac** option supports the existing MP4 export and storyboard workflows.

## Current phase

The iPhone can generate and preview HTML directly through a model provider. The optional Mac service supports a credential-free mock, Claude and OpusTokens for storyboard-led projects, and Qwen4 Max for one-tap MP4 generation. See [current state](docs/current-state.md) for verification results.

## Project structure

| Folder | Contents |
| --- | --- |
| `app/` | Xcode project, SwiftUI screens, direct provider and Mac clients, WebView playback, and Simulator UI tests |
| `service/` | Paired Mac API, model adapters and mock provider, templates, Chrome and FFmpeg worker, and test fixtures |
| `docs/` | MVP scope, architecture, current state, implementation milestones, and testing |

Generated projects live under `service/data/`. `saas-animation v2.skill` is the source reference. The service bundles the browser-motion guidance it sends to Claude under `service/prompts/saas-animation/`.

## Run directly on iPhone

1. Run `npm ci --ignore-scripts` from `service/` before building in Xcode. The iPhone app bundles the skill prompts, Three.js, and the pinned MIT-licensed Forma 0.4.1 WebAssembly build from this folder.
2. Build and run Text Motion on the iPhone. Open **AI Provider**, choose your model, and enter its API key. **Kimi K3.1 Pro · NVIDIA** uses a key from NVIDIA Build. **Kimi K3** uses a Moonshot Platform key. **Qwen4 Max** uses an Alibaba Model Studio key and your Singapore workspace ID. **Qwen3.8 Max (Free) · Xkiro** needs only an Xkiro API key and uses the free model within Xkiro’s daily allowance. The app keeps the key in the iPhone Keychain. [Xkiro model and pricing](https://xkiro.com/models/qwen/qwen3.8-max:free)
3. Enter a brief and tap **Create Storyboard**. Review the numbered stills in **Board**. Tap **Request Changes** to revise the storyboard or **Approve & Build** to send the approved version to the provider for HTML generation. Use **Share HTML** to save the animation with its assets and playback code. The Mac service is only needed when **Paired Mac** is selected.

For a character gesture such as a wave, attach a transparent PNG cutout and describe what should move in the brief. Text Motion can use a 2D puppet rig in the approved shots that need the character to bend.

If NVIDIA’s Kimi endpoint is unavailable, return to **Board** and choose the Step 5 backup for the failed step. Both NVIDIA models use the same key already saved in Keychain.

Open **Playground** from Create to test a model request. Edit the brief in **Input**, then tap **Inspect Request** to see the storyboard payload before sending. Use **Edit Prompt** to edit the complete stage system prompt, **Save Prompt** to apply it to that Playground run, or **Reset to Default** to restore the bundled strict prompt. After a storyboard is approved, edit the animation prompt from the board before tapping **Approve & Send Animation**. Playground uses the same approval flow as Create. Switch between **Storyboard** and **Animation** to inspect each step’s **Request**, **Answer**, **Reasoning**, and **Raw** provider events. The token panel shows the provider’s usage for the selected request and adds reported totals across both steps, including revisions and retries. Tap **Cancel Request** to stop an active run.

The brief and approved storyboard set the duration, with a 10-second default and a 1–20 second range. Qwen4 Max requests enable thinking without an app-supplied reasoning or completion-token cap, so Model Studio applies its current account/model defaults. The token panel displays actual provider-reported input, output, and total usage. It shows reasoning and cached input when the provider includes those details. Other providers retain their own request caps. Direct scene generation allows up to 20 minutes without a response and 25 minutes total. Provider quota, provider-side timeouts, the paired Qwen request timeout (four minutes), and the 1 MiB complete-HTML limit still apply.

On iOS 26 and later, Text Motion asks iOS to continue direct storyboard, animation, and HyperMotion requests when you switch apps or lock the phone. Open Text Motion again for the preview check. iOS can end the background task, and swiping Text Motion away in the app switcher cancels direct generation. [Apple’s background task documentation](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados)

Use **Animation → HTML → Copy HTML** to copy the model’s source, or tap **Preview HTML** to open the scene player. In **Animation → Preview**, paste self-contained HTML and tap **Play Pasted HTML** to view it locally without sending a model request.

### Generate directly with HyperMotion

Open **Playground → HyperMotion**, choose Qwen4 Max or Qwen3.8 Max through Xkiro, and enter your brief, exact copy, and optional images. **Generate HyperMotion** sends one composition request with the bundled HyperFrames authoring guidance and selected references. **Inspect Request** shows the context sent to Qwen. The app opens the generated HTML in the bundled HyperFrames player after checking that it loads and seeks. A failed composition can be sent back with **Repair & Retry**. **HTML → Copy HTML** copies the generated composition source.

In **Preview**, tap **Request Changes**, describe the edit, and tap **Submit Changes**. The app sends the full HTML of the latest playable composition and your notes to the same Qwen model, along with the original settings and reference images. Qwen returns a complete revised document. The preview updates after the new HTML passes playback checks. If a revision fails, the previous preview stays available and **Repair & Retry** includes the requested changes.

Choose **16:9** (1920 × 1080), **1:1** (1080 × 1080), or **9:16** (1080 × 1920) and set the **Duration** slider from 6 to 40 seconds in one-second steps. HyperMotion defaults to 9:16 and 10 seconds. The system prompt requires the selected dimensions and exact duration even if the creative brief asks for different settings. The preview uses the dimensions and duration of the playable composition Qwen returns. **Repair & Retry** keeps the original request settings.

Use **Attach Images** to add up to four photos. HyperMotion sends the imported PNGs to Qwen in the order shown. In **Inspect Request**, each image has an `image_url` and a path such as `assets/reference-1.png`. If the photos should appear on screen, say so in the brief and assign each one a role, such as the hero photo or a supporting frame. Qwen can use those paths in HTML `<img src>` or SVG `<image href>`, and the app supplies the matching images locally for playback.

Run `npm ci --ignore-scripts` in `service/` before building the app to install the pinned player and GSAP resources. Generation uses the iPhone's connection to Qwen. Once the preview has loaded, playback works offline in Playground. [HyperFrames v0.10.30](https://github.com/heygen-com/hyperframes/releases/tag/v0.10.30)

In **HyperMotion → Preview**, tap **Generate Audio** to place effects from the 34 bundled Rensei sounds. Open **Edit Audio** to audition or replace an effect, adjust its start and volume, or ask the AI to revise the effects. When you choose **Qwen4 Max** for the composition, sound-effect planning and narration writing use Alibaba Cloud's Qwen3.8 Max (`qwen3.8-max`) with your saved Model Studio API key and Singapore workspace. Choose **Add Music** and **Add Voiceover** to import audio from Files. When both are present, the mix lowers music under the voiceover by default. Tap **Export MP4** and choose **1080p** or **4K**. The MP4 uses the requested aspect ratio and the playable composition's runtime. If the ratios differ, the full artwork fits inside the export canvas and its edge colors fill the extra space. Text Motion saves the finished video to Photos and asks for permission to add to your library on the first export. **Share MP4** opens the share sheet. [Alibaba Cloud model reference](https://www.alibabacloud.com/help/en/model-studio/qwen3-8-max)

In **Playground → HyperMotion → Preview**, tap **Generate Voiceover** to add narration to the finished animation. Choose Cartesia or ElevenLabs in **Edit Audio → Voiceover Settings**. Text Motion stores each provider's API key in the iPhone Keychain. An ElevenLabs key with **Voices Read** access can browse account voices. [Cartesia API keys](https://play.cartesia.ai/keys) · [ElevenLabs API keys](https://elevenlabs.io/app/developers/api-keys)

Text Motion sends Qwen the finished runtime, visual cues, and available time windows. Qwen writes a short explainer with a one-sentence opener when the opening visuals need context. Each phrase has a concise alternative. Text Motion checks the draft and measures the recording before mixing it. Add quoted lines on separate rows in your brief, such as `0.6–2.0s — “Take a breath.”`, to use those words and times exactly. In **Edit Audio**, choose the **Voice Actor** or adjust any line’s text, start, end, and **Delivery**. Tap **Generate Voiceover** to apply the edits.

### Transfer an NVIDIA key once without typing it on the iPhone

For a personal development build, connect the iPhone to Xcode and run `npm run setup:nvidia-phone` in `service/` to stage the key privately. With the Debug build installed, copy `service/data/iphone/nvidia-key-handoff.json` into `Library/nvidia-key-handoff.json` in the app’s data container using `xcrun devicectl device copy to`.

Open Text Motion to save the key in the iPhone Keychain and select **Kimi K3.1 Pro · NVIDIA**. The app removes the temporary file from the iPhone. Once it confirms the import, remove the staged Mac copy. Future NVIDIA generations use the stored key directly, with the Mac off.

## Running the Mac service

On the Mac, use Node 22.9 or newer, Google Chrome, and FFmpeg with `libx264` and `ffprobe` on `PATH`. From the workspace root, run the credential-free test with the commands below.

```sh
cd service
npm install --ignore-scripts
env -u ANTHROPIC_API_KEY -u OPENAI_API_KEY npm test
```

Use `npm start` from `service/` to start the mock API at `http://127.0.0.1:8787`. To keep the test's storyboard and MP4, run `MOTION_TEST_DATA_DIR=data npm test`. The test starts its own loopback listener and unsets both provider keys in the service process. Set `CHROME` to the Chrome executable if it is installed outside the default Google Chrome app bundle.

With the service running, open `app/TextMotion.xcodeproj`, select the **TextMotion** scheme and an iPhone Simulator, then choose **Product → Run**. Choose **Paired Mac** in **AI Provider** to connect to the loopback service. With the mock service running, use **Product → Test** to run the Simulator workflow.

## Personal iPhone build

Select **Paired Mac** in **AI Provider** for this workflow.

Start the renderer on your Mac in the provider mode you use. In a second terminal in `service/`, run `npm run iphone`. This starts the paired HTTPS listener on port 8788 and prepares the local Xcode configuration. Build the TextMotion scheme for your phone. Keep the phone and Mac on the same local network and allow Text Motion to connect when iOS asks. The Simulator continues to use port 8787. Keep both Mac processes running while generating and exporting.

Once a Paired Mac job is submitted, generation and export continue on the Mac if the iPhone disconnects or closes the app. Reopen Text Motion with the Mac reachable to see progress or retrieve the result.

The personal device build pins the Mac's TLS certificate and includes a private pairing credential. The Claude API key stays on the Mac. Keep the generated phone build personal. The pairing configuration and private key are excluded from Git.

## From brief to video

1. Send a brief, optional exact copy, and up to four images. Claude selects a treatment, designs the ending, and sketches each shot using editable vector paths, timing, and a role for each attachment.
2. The storyboard request sends the complete original `SKILL.md` and the relevant browser references. Claude designs the artwork, camera framing, and motion for the brief. It can write numeric scene functions for layer gestures, changing vector contours, and the path of a shared object between shots. Claude chooses a representative moment for each shot. The Mac draws numbered frames with the saved assets. Claude reviews the contact sheet when available, with one chance to refine visible problems before the board is shown. If detailed layout is unavailable, the board is labeled as an outline. Request changes or use **Approve & Build**.
3. Approval records that revision and starts choreography. The Mac executes the approved artwork and timed movements. Claude can write custom movement between the approved frames using the storyboard artwork and rendered contact sheets. The service checks that the build preserves those stills. If the build request fails, the approved scene still plays.
4. The Mac checks the timeline and samples signature moves, holds, and transition boundaries. Claude reviews the sheets when available. When Claude requests a motion repair, it gets the rendered frames and its previous scene for one revision. A suggested layout change is shown with the preview and can be requested through the storyboard.
5. The preview opens while the Mac encodes H.264. The service checks decoded frames against the preview before the phone offers **Play MP4** and **Share MP4**. Export retries reuse the validated animation.

## Run Qwen4 Max with the paired Mac

Use a Singapore workspace in Alibaba Cloud Model Studio. Setup stores the workspace ID and API key in the ignored `service/.env.qwen` file with owner-only permissions.

```sh
cd service
npm install --ignore-scripts
npm run setup:qwen
npm run start:qwen
```

Stop any other Text Motion service on port 8787 before starting Qwen mode. Build or reopen the iPhone app, enter a brief, and tap **Generate Video**. For a physical iPhone, run `npm run iphone` in a second Terminal as described above.

The service sends the brief and reference images to Qwen4 Max with the bundled strict SaaS Animation guidance and thinking enabled. It does not send `thinking_budget`, `max_completion_tokens`, or `max_tokens` for Qwen4 Max; Model Studio chooses the available budget. Qwen writes the complete HTML, CSS, and JavaScript. The Mac runs the page with local Three.js and checks its frame output. A fixable rendering error can trigger one additional Qwen request. The service keeps the validated source and renders the silent 1080 × 1920 MP4 in the background. **Share MP4** saves or sends the finished file. Retrying an interrupted export uses the saved scene. If a response ends with `finish_reason: length`, the model or provider ran out of response space; reduce secondary effects or split the scene rather than weakening the validation contract.

Scenes that need a custom rigid mesh can use Forma-Pipe to describe it. With a direct provider, this is enabled by the approved storyboard. In Qwen's **Generate Video** flow, the brief controls whether the model receives Forma guidance. When the scene includes a Forma program, the iPhone or Mac evaluates it locally and embeds the exported GLB in the scene HTML. Three.js loads the mesh from the embedded bytes, and replay and video export reuse it.

## Run with Claude

In Terminal, run the setup command below. Paste the Claude Console API key at the hidden prompt and press Return. Setup saves the key in `service/.env.local` with owner-only file permissions. The service reads it on launch. Run `npm run setup:claude` again to replace the key.

```sh
cd "/Users/shanib/Desktop/motion graphics/service"
npm install --ignore-scripts
npm run setup:claude
npm run check:claude
npm run start:claude
```

`check:claude` checks access to `claude-opus-5-5` and displays the automatic motion routes without generating anything. Automatic motion defaults to Haiku 5.5 for style selection, Sonnet 5.5 for storyboards and image review, and Opus 5.5 for choreography. Stop any running mock service before starting Claude on the same port. Open the Simulator app and create a **new** project. Each project keeps the mode it was created in. Claude receives the brief, optional exact copy, and any attached image previews when choosing a direction and planning the storyboard. **Approve & Build** sends the approved shot plan for choreography. The service renders the frames locally and sends labeled stills for visual review when the provider supports image input. Those requests use your Claude API credits. MP4 export runs locally. [Claude model access reference](https://platform.claude.com/docs/en/api/models/retrieve), [Claude Opus 5.5 model ID](https://platform.claude.com/docs/en/models/opus-5-5/migration-guide)

Try “Make a vertical launch teaser for a quiet note-taking app. Start calm, build to the word ‘focus,’ and finish with a centered title.” Enter any exact lines in the separate copy field. To revise the storyboard, try “Hold the final title longer and use softer colors.”

The automatic workflow uses the [stage prompts and schemas](service/motion-provider.mjs) and [SaaS Animation references](service/prompts/saas-animation/). Existing Clean Typography projects use the legacy [storyboard](service/prompts/storyboard.md) and [animation](service/prompts/animation.md) prompts.

## Run with OpusTokens

If your Claude Code setup uses `api-router.opustokens.workers.dev`, use Text Motion’s separate OpusTokens mode. From `service/`, enter the gateway token at the hidden prompt. The setup saves it in the ignored `service/.env.opustokens` file with owner-only permissions. Text Motion selects its stage routes from the models listed by the gateway. It prefers Haiku 4.5 for style selection in this mode. `check:opustokens` shows the selected routes. [Claude Code gateway compatibility guide](https://code.claude.com/docs/en/llm-gateway-protocol)

```sh
npm run setup:opustokens
npm run check:opustokens && npm run start:opustokens
```

Run the setup command again when you replace the token. Stop any other Text Motion service before starting this one on port `8787`. Create a new project in the Simulator for this mode. The Mac sends the brief and approved plan through OpusTokens, then validates and exports the animation locally. The setup lives entirely inside the Text Motion service.

## Documentation

- [MVP scope](docs/mvp-scope.md)
- [Architecture and API](docs/architecture.md)
- [Current state](docs/current-state.md)
- [Implementation plan](docs/implementation-plan.md)
- [Testing](docs/testing.md)
