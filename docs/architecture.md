# Architecture

## Generation

- `MotionStudio` stores the brief, reference images, and format in Application Support. `SceneWorkflow` sends a single composition request and publishes the result after HyperFrames playback checks. A failed revision leaves the last playable composition available.
- `SceneAPI` sends requests through the configured Flow Motion relay or directly to Qwen using an existing workspace and Keychain credential. The relay owns provider credentials and selects Qwen4 Max for composition and Qwen3.8 Max for audio planning. Both connections stream content to the iPhone.
- Each revision includes notes and the full HTML of the current composition. A retry after a generation or playback failure can include the available HTML and diagnostic. Project inputs and the last playable version are stored independently of the active request.
- iOS can continue an active request when the app enters the background. When the answer finishes there, playback validation waits for the foreground.

## Playback and export

- The bundled HyperFrames player opens the saved composition offline. The export renderer captures frames from the same composition. The iPhone encodes an MP4, mixes available audio tracks, and saves the video to Photos.
- Audio plans and mixes are saved alongside the project. Voiceover synthesis uses the user's selected Cartesia or ElevenLabs connection. Credentials are stored in Keychain.
