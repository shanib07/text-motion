# Text Motion

Text Motion is a planned native SwiftUI iPhone app for making short typography animations from a written brief. Its first style, Clean Typography, turns the brief and optional exact on-screen copy into a five-beat storyboard. The user approves that storyboard before the app builds the animation. The app previews the animation on the iPhone Simulator and asks a local Mac service to export a vertical MP4.

## Current phase

The local Node service supports a credential-free mock mode and a Claude Opus 5.5 mode. The SwiftUI app uses the same flow in both modes to create and revise a storyboard, approve and preview the animation, then download and share the MP4. See the verified runs and remaining work in the [current-state log](docs/current-state.md).

## Project structure

| Folder | Contents |
| --- | --- |
| `app/` | Xcode project, SwiftUI screens, project state, HTTP client, WebView playback, and Simulator UI test |
| `service/` | Local Node API, mock and eventual live provider, templates, Chrome and FFmpeg worker, and tests |
| `docs/` | MVP scope, architecture, current state, implementation milestones, and testing |

Generated projects live under `service/data/`. `saas-animation v2.skill` is the workflow reference.

## Running the project

On the Mac, use Node 22.9 or newer, Google Chrome, and FFmpeg with `libx264` and `ffprobe` on `PATH`. From the workspace root, run the credential-free test with the commands below.

```sh
cd service
npm install --ignore-scripts
env -u ANTHROPIC_API_KEY -u OPENAI_API_KEY npm test
```

Use `npm start` from `service/` to start the mock API at `http://127.0.0.1:8787`. To keep the test's storyboard and MP4, run `MOTION_TEST_DATA_DIR=data npm test`. The test starts its own loopback listener and unsets both provider keys in the service process. Set `CHROME` to the Chrome executable if it is installed outside the default Google Chrome app bundle.

With the service running, open `app/TextMotion.xcodeproj`, select the **TextMotion** scheme and an iPhone Simulator, then choose **Product → Run**. With the mock service running, use **Product → Test** to run the Simulator workflow. The app uses the loopback service in the Debug build.

## Run with Claude Opus 5.5

In Terminal, run the setup command below. Paste the Claude Console API key at the hidden prompt and press Return. Setup saves the key in `service/.env.local` with owner-only file permissions. The service reads it on launch. Run `npm run setup:claude` again to replace the key.

```sh
cd "/Users/shanib/Desktop/motion graphics/service"
npm install --ignore-scripts
npm run setup:claude
npm run check:claude
npm run start:claude
```

`check:claude` checks access to `claude-opus-5-5` without asking the model to generate anything. Stop any running mock service before starting Claude on the same port. Open the Simulator app and create a **new** project. Each project keeps the mode it was created in. Claude receives the brief and optional exact copy at storyboard generation, then the approved shot plan when you tap **Approve & Build**. Those requests use your Claude API credits. MP4 export runs locally. [Claude model access reference](https://platform.claude.com/docs/en/api/models/retrieve), [Claude Opus 5.5 model ID](https://platform.claude.com/docs/en/models/opus-5-5/migration-guide)

Try “Make a vertical launch teaser for a quiet note-taking app. Start calm, build to the word ‘focus,’ and finish with a centered title.” Enter any exact lines in the separate copy field. To revise the storyboard, try “Hold the final title longer and use softer colors.”

The generation instructions are in the [storyboard prompt](service/prompts/storyboard.md) and [animation prompt](service/prompts/animation.md).

## Run with OpusTokens

If your Claude Code setup uses `api-router.opustokens.workers.dev`, use Text Motion’s separate OpusTokens mode. From `service/`, enter the gateway token at the hidden prompt. The setup saves it in the ignored `service/.env.opustokens` file with owner-only permissions. Text Motion uses the gateway’s `claude-opus-5-5` route. [Claude Code gateway compatibility guide](https://code.claude.com/docs/en/llm-gateway-protocol)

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
