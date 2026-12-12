# Flow Motion

Flow Motion turns a written brief into motion graphics on iPhone. **Generate motion** sends the brief to Qwen4 Max and opens a playable HyperMotion composition after checking it with the bundled HyperFrames player. Create and Projects show generation status and saved previews.

## Run on iPhone

1. Run `npm ci --ignore-scripts` from `service/` to install the pinned HyperFrames player, GSAP, and bundled rendering dependencies. Build and run the **TextMotion** scheme in `app/TextMotion.xcodeproj`.
2. Set the `EDITRR_GENERATION_URL` Xcode build setting to the studio's hosted HTTPS endpoint to enable generation on fresh installs. A Debug build also offers local development setup when the endpoint is absent. Existing devices can reuse their saved Qwen4 Max credentials when running without the hosted service.
3. Describe a motion video and choose the duration and aspect ratio. The composer defaults to 15 seconds and 9:16. It supports 6 to 40 seconds and 9:16, 1:1, and 16:9. Use **+** to attach up to four images or enter exact on-screen copy.
4. Tap **Generate motion**. The progress screen shows the current generation stage. Go back at any point to see it in Recent generations or Projects. On iOS 26 and later, Flow Motion can ask iOS to continue generation when you switch apps. If generation is interrupted, reopen the project to retry.
5. In **Your motion**, play or scrub the preview. Enter a change to revise the latest playable composition. Failed revisions keep the previous preview available. The **SFX** and **Voiceover** buttons generate tracks on first use and toggle them in the preview and export mix after that. Tap the trash icon and confirm to delete the project. Choose 1080p or 4K under **Export video**. The export screen shows render progress, then offers the MP4 to share and reports when it saves to Photos.

Projects and their audio mix are saved on the iPhone. Saved motions play offline. Qwen4 Max writes the composition and revisions. Qwen3.8 Max plans sound effects and narration using the same workspace, and Cartesia or ElevenLabs records the narration using its own key. Set up the speech provider when you first tap **Voiceover**. [HyperFrames v0.10.30](https://github.com/heygen-com/hyperframes/releases/tag/v0.10.30)

## Shared generation service

Run `npm run start:studio` from `service/` on a Node host. Set `DASHSCOPE_API_KEY` and `DASHSCOPE_WORKSPACE_ID` in the host's secret settings. For local development, `npm run setup:qwen` writes those values to the ignored `service/.env.qwen` file.

Publish `/editrr/generate` behind HTTPS and set `EDITRR_GENERATION_URL` in the app build to the full route URL, such as `https://generation.example.com/editrr/generate`. An `.xcconfig` URL uses `https:/$()/generation.example.com/editrr/generate` so Xcode preserves both slashes. The URL is public app configuration. The iPhone sends the requested operation and motion inputs. The service chooses the model, attaches its own credential, and streams the reply.

The listener defaults to `127.0.0.1:8789`. Use `PORT` and `EDITRR_HOST` to match the host's ingress. Configure ingress to stream responses and limit requests per client. `EDITRR_DAILY_REQUEST_LIMIT` and `EDITRR_MAX_CONCURRENT_REQUESTS` default to 80 requests per UTC day and four in flight per process. Use shared ingress limits when running multiple instances.

## Project structure

| Folder | Contents |
| --- | --- |
| `app/` | Xcode project, Flow Motion studio, Qwen and audio clients, HyperFrames playback, and Simulator UI tests |
| `service/` | Qwen generation relay and local test fixtures |
| `docs/` | Architecture, test instructions, and earlier project milestones |

See [architecture](docs/architecture.md), [current state](docs/current-state.md), and [testing](docs/testing.md).
