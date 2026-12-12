# Architecture

Text Motion uses one SwiftUI target with direct provider access and an optional Paired Mac service.

## Direct iPhone workflow

- `SceneAPI` builds storyboard, revision, and animation requests and reads full JSON or server-sent events. The workflow reads provider keys from Keychain at send time. Request inspection redacts the authorization header.
- `SceneWorkflow` holds the project inputs, displayed storyboard revision, and the separate storyboard and animation run records in memory. **Create Storyboard** requests structured shots and static SVG stills. **Approve & Build** is enabled after the current board loads. The build request includes the original inputs and that approved storyboard.
- Create and Playground share the workflow and display the **Request**, **Answer**, **Reasoning**, and **Raw** views for each step. Token usage comes from the provider's `usage` response. The app requests a final usage event for NVIDIA Kimi, retains reported usage after a token-limit finish, and adds reported totals across requests in the current generation. Reasoning tokens are part of output usage when the provider reports them.
- Qwen4 Max requests set `enable_thinking: true` but omit app-level `thinking_budget`, `max_completion_tokens`, and `max_tokens` fields. Model Studio and the account apply the available budget. The iPhone and paired service still enforce connection/request timeouts and reject complete HTML larger than 1 MiB.
- Playground keeps separate editable system-prompt overrides for storyboard and animation. Overrides are scoped to the open Playground session; resetting one stage restores its bundled prompt. Animation requests include the approved storyboard and any repair diagnostic.
- The app renders storyboard stills with JavaScript disabled. It packages the complete animation HTML with local assets and playback code, and plays it in an offline WebView. The approved storyboard sets the 1–20 second playback duration. Sharing the packaged HTML and previewing pasted HTML are local operations.
- Storyboard, animation, and HyperMotion generation request continuous background execution on iOS 26 and later. A short UIKit background assertion covers the handoff and older iOS versions. If the response finishes while the app is in the background, animation validation waits for the foreground. Direct generation still needs its original provider connection and a running app process.

## Paired Mac service

Node owns persisted project state, approval, generation, and export for paired projects. A separate worker process runs Chrome and FFmpeg for validation and export. The sections below describe the original storyboard-led Mac workflow.

### Project structure

```text
app/
  TextMotion.xcodeproj
  TextMotion/
    CreateView.swift
    StoryboardView.swift
    PreviewExportView.swift
    ProjectModel.swift       # Shared screen state and job polling
    ServiceClient.swift      # JSON API and artifact downloads
    ArtifactWebView.swift    # Storyboard display and animation controls
service/
  package.json
  server.mjs                 # Loopback HTTP routes and job dispatch
  projects.mjs               # Validation, state transitions, and disk writes
  provider.mjs               # Two generation operations and mock implementation
  claude.mjs                 # Claude Opus 5.5 Messages adapter
  scene-code.mjs             # Validates the model's drawing function
  render.mjs                 # Canvas validation and MP4 worker entry point
  prompts/                   # Storyboard and scene-specific generation instructions
  templates/
    storyboard.html          # Static portrait storyboard template
    animation-runtime.js     # Trusted copy drawing, readiness, and playback
    mock-animation.html      # Known-good scene code for the mock provider
  test/                      # Fixtures and service integration tests
  data/                      # Generated local projects, ignored by version control
docs/
README.md
```

Use Node's built-in HTTP server, a small Chromium automation dependency (`playwright-core` with installed Google Chrome), and the local FFmpeg tools. Store metadata and jobs together in one JSON file per project. A single service process and polling cover this local workflow.

## Workflow

```mermaid
flowchart TD
    A[SwiftUI Create] --> B[Node requests a shot plan from the provider]
    B --> C[Node saves the shot plan and static storyboard HTML]
    C --> D[SwiftUI Storyboard in WKWebView]
    D -->|Request changes| B
    D -->|Approve and build| E[Node records approval for the displayed revision]
    E --> F[Provider writes animation HTML and JavaScript]
    F --> G[Chrome validates the candidate]
    G -->|Pass| H[Node publishes immutable animation HTML]
    H --> I[SwiftUI Preview in WKWebView]
    I -->|Export| J[Chrome samples the same HTML and FFmpeg encodes MP4]
    J --> K[SwiftUI downloads and plays or shares MP4]
```

The Simulator app uses `URLSession` against `http://127.0.0.1:8787`. Verify loopback on the selected Simulator in milestone 2 and scope any required App Transport Security exception to loopback in the debug build. Node binds to `127.0.0.1` only. Native code downloads artifacts and hands the HTML to its WebView. The app downloads the MP4 to a local file for AVKit playback and the share sheet. [Apple's App Transport Security guidance](https://developer.apple.com/documentation/security/preventing-insecure-network-connections)

## Provider and shot plan

| Operation | Input | Result |
| --- | --- | --- |
| `generateStoryboard` | `brief`, `style`, optional `exactCopy`, and optional `revisionNotes` plus `previousPlan` | Structured shot plan |
| `generateAnimation` | Immutable approved shot plan, render contract, and optional repair diagnostics | Scene-specific `animation.html` including JavaScript |

Validate the shot plan before publishing it. It contains exactly five beats numbered 1–5, with contiguous integer millisecond intervals covering `0` through `10000`. Each beat has `startMs`, `endMs`, `stillAtMs` inside the beat, resolved `copy`, an approximate `layout` and text anchor, `motion` with a note, and a `transition` with a note for the next beat. The last beat has a title hold and no outgoing transition. Use supported layout and motion values so the static template and animation can interpret the same plan.

For exact copy, store the source string as submitted. Make each beat reference an ordered, contiguous slice of that string with validated UTF-8 byte offsets at grapheme boundaries. Empty slices support non-text beats. Node derives `copy` from the ranges and verifies that joining the slices reproduces the input byte for byte. Use the resolved copy in both the escaped static storyboard and the service-owned animation text painter. Preserve spaces and explicit line breaks in the layout while allowing visual wrapping. Reject a plan with invalid ranges or copy that cannot fit within readable layout and timing limits. Without exact copy, `copy` comes from the plan itself.

Default to mock mode. The mock uses fixed timings and motion, populates the beats from exact copy when supplied, and has a repeatable revision for a note such as “Hold the title longer.” The direct Claude adapter uses the Messages API with structured outputs and the `claude-opus-5-5` model. The Node service reads the key in Claude mode. A project records its mode at creation. Its files can be read and exported in any service mode. The app's request and response formats stay the same. [Claude Messages API](https://platform.claude.com/docs/en/api/messages/create)

OpusTokens mode pins the gateway URL from its setup guide and uses a separate bearer token. The gateway streams Messages responses. The service supplies the JSON shape in the prompt, assembles the text deltas, and checks the parsed plan or drawing function through the same validation path. Generation stays pinned to the mode where the project was created, so a project can be revised or built only through its original provider. [Claude Code gateway protocol](https://code.claude.com/docs/en/llm-gateway-protocol)

## Storage and state

```text
service/data/<projectId>/
  project.json                              # Original inputs, mode, pointers, jobs, approvals
  revisions/<revisionId>/
    shot-plan.json                          # Immutable structured plan
    storyboard.html                         # Immutable static board the user sees
    builds/<buildId>/
      animation.html                        # Immutable published source after validation
      output.mp4                            # Published after export verification
```

Use separate server-issued IDs for the project, revision, build, and job. Record approval in `project.json` with `revisionId`, the SHA-256 of the displayed storyboard, and `approvedAt`. Save it before calling `generateAnimation`. Bind each build to that approved revision and record the SHA-256 of the validated animation source at publication. Scope candidates and temporary render files to the project and job. Move validated artifacts into place before publishing their metadata pointers. Persist metadata with a temporary file and atomic rename, serialize changes per project, and serve only committed artifacts.

| Project state | Behavior |
| --- | --- |
| `storyboarding` | Creating the first storyboard. Success enters `awaiting_approval`. Failure enters `storyboard_failed`, with the original inputs available to retry Create. |
| `awaiting_approval` | A current storyboard is visible and can be approved or revised. |
| `revising` | The previous storyboard remains visible while generation runs. Success makes the new revision current and enters `awaiting_approval`. Failure restores the prior state. |
| `building` | The recorded revision is being built and checked. Success enters `preview_ready`. Failure enters `build_failed`. |
| `build_failed` | The storyboard and its approval remain available. Retry the same revision with a new build ID, or request a new revision. |
| `preview_ready` | The current build can play in the app and can be exported. |
| `exporting` | Chrome and FFmpeg are rendering the published build. Success enters `export_ready`. Failure returns to `preview_ready` and leaves an error on the job. |
| `export_ready` | The MP4 is available to download, play, and share. |

One mutation job runs or queues per project. Allow revision requests from `awaiting_approval`, `build_failed`, `preview_ready`, and `export_ready`. Old approved revisions and builds remain on disk. A new revision requires its own approval and build before it can export. Before committing a result, check the current job and its target revision and build IDs. On service restart, mark interrupted jobs failed and apply the corresponding recovery state. The app matches Create responses to the active Create request, then matches polls and refreshes to the active project and operation. The iPhone saves the latest operation and its idempotency key before submitting it, then records the receipt. When the app reopens with the same Mac pairing, it checks the saved job. If the submission response went missing, it replays the same key to recover the receipt. It refreshes the snapshot before displaying a completed result.

## HTTP contract

Routes use `/projects` as their base. In the paths below, `{p}`, `{r}`, `{b}`, and `{j}` are project, revision, build, and job IDs. An accepted mutation returns `202` with `projectId`, `jobId`, and the target `revisionId` and `buildId` where applicable. A polling response returns those IDs, job `kind`, `status`, `phase`, and any result links or error details. Job status is `queued`, `running`, `succeeded`, or `failed`.

| Method and path | Contract |
| --- | --- |
| `POST /projects` | Send `{brief, exactCopy?, style: "clean_typography"}`. Create a project and queue the first storyboard. |
| `GET /projects/{p}` | Read the mode, state, current revision, active job, and any current storyboard, animation, and MP4 links. |
| `POST /projects/{p}/revisions` | Send `{baseRevisionId, notes}` to generate a new revision. Check that the base revision is current. |
| `POST /projects/{p}/revisions/{r}/builds` | Send `{storyboardSha256}` to approve and build the current revision. SwiftUI hashes the bytes it presents and enables this action after the board loads. For a retry after a technical failure, use the same hash and create a new build ID against the saved approval. |
| `GET /projects/{p}/jobs/{j}` | Poll the job. Return `error: {code, message, retryable}` when it fails. |
| `POST /projects/{p}/revisions/{r}/builds/{b}/export` | Export the current validated build. Retry a failed export against the same build. Return the existing result with `200` when this build already has a verified MP4. |
| `GET /projects/{p}/revisions/{r}/storyboard.html` | Fetch the static HTML for the requested published revision. |
| `GET /projects/{p}/revisions/{r}/builds/{b}/animation.html` | Fetch the bytes of the requested validated build. |
| `GET /projects/{p}/revisions/{r}/builds/{b}/output.mp4` | Download the verified H.264 MP4. |

Require a client-generated `Idempotency-Key` for each POST. Replays with the same route and body reuse the accepted response, including its job ID. A deliberate retry uses a new key. Use `400` for invalid input, `404` for unknown IDs or unpublished files, and `409` for a stale base revision, storyboard hash mismatch, unapproved or stale build, busy project, or key reused with a different request. Return JSON errors with stable codes and readable messages. Resolve artifact lookups from metadata and server-issued IDs.

## HTML rendering contract

The static `storyboard.html` is generated from the plan with the project-owned template. Build `animation.html` after approval. The provider supplies the self-contained scene HTML and JavaScript in a fixed shell, with Canvas 2D drawing and scene-specific timing. Node fills the shell's runtime and data slots with the trusted text painter, resolved copy, and playback adapter. The scene supplies positioning and reveal cues by beat number, and the painter draws the approved text. Node checks the shell, safely serializes text data, and stores the resulting UTF-8 bytes after validation. The native client and the export worker both use those bytes.

In Claude mode the approved plan fixes timing, colors, and copy. Claude writes a scene-specific `accentAt` function that receives five numbers and returns accent geometry. The service parses it with Acorn and accepts only a numeric function with approved `Math` operations. The trusted Canvas wrapper draws the scene, applies the shot plan's layout and word reveal, and validates the returned geometry. Reviewers can edit the prompts under `service/prompts/` without changing the SwiftUI app.

| Interface | Behavior |
| --- | --- |
| `canvas#c` | Logical size 1080 × 1920. CSS fits it to the preview; the backing buffer uses the requested scale. |
| `window.TOTAL` | `10` seconds. |
| `window.ready` | Promise that resolves after preparation and the initial frame draw. A failed initialization rejects. |
| `window.renderAt(t)` | Takes seconds and draws the frame at that time, with finite times clamped to `0…10`. Seeking backward or redrawing a timestamp yields the same frame. Animation drawing derives from `t` rather than elapsed wall time. |
| `?t=` and `?scale=` | `t` selects the initial still. Default to `t=0` and scale `1`. Accept finite scales `0.25…2` and round backing dimensions to pixels. At scale `2` the backing buffer is 2160 × 3840. Export uses `?t=0&scale=1`. |
| `window.EVENTS` | Optional `{name, t}` markers in seconds for checking beat and transition boundaries. |
| `window.preview` | Trusted `play()`, `pause()`, `seek(t)`, and `currentTime()` methods. Preview starts paused and stops at the end. `play()` schedules draws from the playback clock. |

The SwiftUI wrapper calls JavaScript with typed arguments after `window.ready`. The storyboard view runs with JavaScript disabled. The animation view uses a nonpersistent data store and loads the source with no file access grant. Block network resource loads with a content rule list, and deny page-initiated navigation, popups, and downloads. The page receives playback calls and has no native message bridge. [Apple's WKWebView reference](https://developer.apple.com/documentation/webkit/wkwebview), [Apple's content rules reference](https://developer.apple.com/documentation/webkit/wkcontentrulelist)

## Validation and export on the Mac

- **Prepare the worker.** Start it with an allowlisted environment and only the job's inputs and output paths. Resolve paths under the intended project and reject symlinks or paths that escape it. Use a fresh sandboxed Chrome process and browser context. The worker, Chrome, and FFmpeg receive no provider credentials.
- **Restrict page access.** Fulfill only the first main-frame request for the exact job URL on a synthetic origin from the job's HTML bytes. Register request and WebSocket blocks before loading the page. Block service workers, popups, downloads, and further navigation. No general static file server or API is exposed to the page. Place a service-owned content security policy first in the document head. Allow only the packaged inline scripts by hash and inline styling. Deny external resources, network connections, frames, workers, forms, and base URL changes. [Playwright browser context routing](https://playwright.dev/docs/api/class-browsercontext), [Playwright browser launch options](https://playwright.dev/docs/api/class-browsertype)
- **Validate before publication.** Check the canvas size, readiness, duration, console and runtime errors, copy drawing and bounds, and deterministic frames. Sample each representative beat and the start, middle, and end of transitions, then review fixture stills for readability and continuity. Give each candidate check 30 seconds including browser startup. Limit a provider call to 60 seconds. In live mode, send one repair request for invalid generated HTML or a page contract failure, then revalidate against the same approval. Report a failed build if it still fails. Infrastructure failures give the user a retry path.
- **Export the published animation.** Verify its hash and sample frames at `f / 30` for `f = 0…299` using the same browser restrictions. Pipe lossless canvas frames to FFmpeg and encode H.264 with `yuv420p` and MP4 `faststart`. Use an initial five-minute export timeout. Verify the staged MP4 with `ffprobe`, then publish it atomically. On failure or timeout, terminate the worker and its browser/encoder children, clean temporary files, and keep the validated animation available for retry. [FFmpeg MP4 muxer documentation](https://ffmpeg.org/ffmpeg-formats.html), [ffprobe documentation](https://ffmpeg.org/ffprobe.html)
