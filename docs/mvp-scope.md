# MVP scope

This is the original Paired Mac MVP scope. For the direct iPhone workflow and its supported formats, see the [README](../README.md#run-directly-on-iphone).

Text Motion creates a silent 10-second portrait animation with five numbered storyboard beats. The development build runs as a native SwiftUI app in the Xcode iPhone Simulator. Clean Typography is the single starting style.

## Inputs and screens

### Create

The user enters a creative brief and can add exact on-screen copy in a separate multiline field. The brief is required. For example, “Make a bold launch teaser for a note-taking app. Start calmly, emphasize the word ‘focus,’ and finish on a clean title card.” The screen shows the fixed animation type and style. Tapping **Create Storyboard** sends the inputs to the local service and shows progress until the storyboard is ready.

When exact copy is present, use it in source order across the beats. Preserve case, punctuation, Unicode, spaces, and explicit line breaks. Visual wrapping can change line placement. A short line can appear in a single text-bearing beat, with other beats using only shapes or positioning. If copy cannot fit at readable size and pace, keep the input and ask the user to shorten it. When the field is empty, the provider writes the lines from the brief.

### Storyboard

Display the separate `storyboard.html` in `WKWebView`. It shows a scrollable stack of five cards with a representative static 9:16 frame, beat number, time range, on-screen text, approximate layout, motion notes, and the transition into the next beat. The final card describes the hold on the title. Label mock output **Sample** in the app interface, outside the artwork.

**Request Changes** sends notes about the current revision and creates a new revision for review. **Approve & Build** records the open storyboard revision and starts its animation build. Enable approval after that revision has loaded successfully. Shot, order, layout, timing, or transition changes go through a new storyboard revision and approval. A build retry for a technical failure uses the same approved revision.

### Preview / Export

Display the tested `animation.html` with native play, pause, and scrub controls. Stop playback on the final frame. **Export** asks the Mac service to render the same published source and shows progress. When the download finishes, the user can play the local MP4 or share it through the iOS share sheet. Keep the preview usable after an export error so the user can retry the export. Provide a route back to the storyboard for revisions.

## Motion and output

- Use short lines, strong contrast, solid backgrounds, and simple Canvas 2D shapes. Center the final title and give it a clear hold.
- Use two motion techniques. Reveal words with a small rise and an eased fade, then carry an accent shape or text anchor across beats. Keep transitions continuous and give the reader time to finish each line.
- Use an initial safe area inset of 8% per edge and a 48 px minimum type size at the 1080 px canvas width. Target at least 0.8 seconds with the full line visible in each text-bearing beat and at least 1.5 seconds for the final title hold.
- Export a silent 1080 × 1920 H.264 MP4 at 30 fps, with 300 frames over 10 seconds.

Asset uploads, photos, video inputs, audio, and 3D are outside this MVP. Export runs on the Mac. On-device encoding is a later decision based on performance testing. The production app is intended to have one paid plan with no free trial. StoreKit, billing, and production distribution belong to a later phase.

## Definition of done

The Simulator can complete the full brief → storyboard → approval → animation → MP4 flow in mock mode with no API key. The user can request changes and approve the updated storyboard, play and scrub the matching animation, and play or share the downloaded MP4. The output meets the format and copy requirements, and generation, browser validation, and export failures give the user a usable retry or edit path. Live AI adds scene-specific generation when the first provider key is available. Its acceptance is tracked separately in the [implementation plan](implementation-plan.md).
