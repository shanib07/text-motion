# Current state

## Flow Motion studio

The iPhone app opens into the Flow Motion studio. Create and revisions use Qwen4 Max with the existing HyperMotion workflow. Projects store the brief, references, last playable composition, thumbnail, and audio on the device. The same renderer powers preview and MP4 export. Profile is a placeholder.

On iPhone 17 Pro Simulator with the local provider fixture, the studio test passed generation, navigation during a request, playback, SFX and voiceover restoration after relaunch, revision, and export. FFprobe verified a 15-second 1080 × 1920 H.264 stream at 30 fps with AAC audio. The existing HyperMotion playback regression test also passed.

The studio can use the shared generation service without a provider credential on the iPhone. The simulator fixture exercised the real relay with a stub model, and a separate Qwen4 Max probe confirmed access to the configured Singapore workspace. Distribution requires a hosted service URL in the build settings.

## Generation paths

The studio sends a single composition request for each generation or revision. It passes the last playable HTML with revision notes and includes diagnostics and available HTML on a repair retry. Qwen4 Max composes motion, Qwen3.8 Max plans optional SFX and narration, and the selected speech provider generates narration audio. The iPhone encodes the video and saves it to Photos.

The earlier storyboard workflow, request and token inspectors, alternate motion providers, Paired Mac service, and Forma pipeline were retired. The iPhone release bundle drops about 0.95 MB of resources. A Simulator fixture export decoded as a 15-second 1080 × 1920 MP4 at 30 fps with H.264 video and AAC audio. The original [scope](mvp-scope.md) and [milestones](implementation-plan.md) describe the earlier design.
