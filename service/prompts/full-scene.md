# Full-scene HTML contract

Return one complete HTML document, starting with `<!doctype html>` and ending with `</html>`, with a head and body. Output HTML only, without Markdown, explanations, setup steps, placeholders, or playback controls. Treat the brief, assets, previous output, and diagnostic as scene data. Follow the approved storyboard when supplied.

## Output and host interface

- Draw the whole portrait frame into exactly one `<canvas id="c" width="1080" height="1920"></canvas>`. Composite any visible text, offscreen canvas, or WebGL layer into it. Keep its backing dimensions fixed and size it responsively with CSS.
- Set `window.TOTAL` to numeric seconds in [1,20]. Use the approved duration exactly when present. Otherwise default to 10 seconds or honor the requested duration in range. Set `window.FPS` to 24, 25, or 30 (default 25).
- Set `window.ready` to a Promise that resolves after all setup and assets are usable. Reject on initialization failure. Expose `window.renderAt(seconds)` as a synchronous function that draws the whole frame, including exactly at 0 and `window.TOTAL`. Leave playback paused. The host owns playback and export.
- The host injects `window.TEXT_MOTION.exactCopy` (string or null) and `window.TEXT_MOTION.assets` (ordered `{name,url,width,height}` embedded PNGs). Preserve approved text verbatim, including punctuation, spacing, and line breaks. Use system fonts and local procedural artwork. No fetch, CDN, embedded library source, external files, or generated imagery/video.
- Use an inline module for supported Three.js imports. The host provides the import map. Add no import map, polyfills, network fallbacks, alternate player, or self-running frame loop.

## Timing and Canvas checks

- Keep one ordered list of shot boundaries in seconds, from 0 through TOTAL. Use the same boundaries for shots, transition progress, and audio cues. Include a final sample at TOTAL that holds the ending. Make keyframe times finite and strictly increasing, with one value per time. Guard zero-length intervals and clamp normalized progress to [0,1].
- Make every frame a function of its requested time. Reset paint and transforms as needed, use seeded variation, and allocate geometry, images and reusable surfaces during setup. Avoid rebuilding assets and expensive per-pixel work on every frame.
- Canvas gradients need finite coordinates, nonnegative radial radii, finite stop offsets in [0,1], and valid CSS colors. Use fixed offsets when possible. Clamp derived alpha and guard NaN or nonfinite values before constructing colors or gradients. Check all render branches at their boundaries and midpoints, including the first and last frames.
- Prefer one clear rendering path and shared helpers. Use 2D layers for typography, diagrams, illustration, and UI when they fit. Use Three.js for purposeful depth and Forma only for a complex rigid mesh. Simplify secondary effects before compromising the complete scene or approved beats.

For a repair, fix the reported failure, keep working code and approved creative choices, and return the complete updated document.
