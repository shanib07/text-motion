(() => {
  let preparation;
  let startupError;
  const describe = error => String(error?.message ?? error).slice(0, 400);
  if (window.textMotionValidating) {
    addEventListener('error', event => { startupError ??= event.message || 'A scene resource failed to load.'; });
    addEventListener('unhandledrejection', event => { startupError ??= describe(event.reason); });
  }

  const fitCanvas = () => {
    const [existingViewport, ...duplicates] = document.head.querySelectorAll('meta[name="viewport" i]');
    const viewport = existingViewport ?? document.createElement('meta');
    viewport.name = 'viewport';
    viewport.content = 'width=device-width, initial-scale=1';
    if (!existingViewport) document.head.prepend(viewport);
    for (const duplicate of duplicates) duplicate.remove();

    const style = document.createElement('style');
    style.textContent = `
      canvas#c { display:block !important; position:fixed !important; inset:0 !important; margin:auto !important;
                 width:min(100vw,56.25vh) !important; height:auto !important;
                 visibility:visible !important; z-index:2147483647 !important }
    `;
    document.head.append(style);
  };

  const timeline = () => {
    const canvas = document.getElementById('c');
    const duration = window.TOTAL;
    if (window.ready && canvas instanceof HTMLCanvasElement && typeof window.renderAt === 'function' &&
        Number.isFinite(duration) && duration >= 1 && duration <= 20) {
      return { canvas, duration };
    }
  };

  const waitForReady = async (validate = false) => {
    const deadline = performance.now() + 10000;
    while (!window.ready && !startupError && performance.now() < deadline) {
      await new Promise(resolve => setTimeout(resolve, 50));
    }
    if (startupError) throw new Error(startupError);
    if (validate && typeof window.ready?.then !== 'function') {
      throw new Error('Set window.ready to a Promise for scene initialization.');
    }
    if (!window.ready) throw new Error('Scene did not initialize');

    let timeout;
    try {
      await Promise.race([
        window.ready,
        new Promise((_, reject) => { timeout = setTimeout(() => reject(new Error('Scene did not load')), 10000); }),
      ]);
    } finally {
      clearTimeout(timeout);
    }
    if (startupError) throw new Error(startupError);
  };

  const prepareTimeline = async () => {
    await waitForReady();
    const scene = timeline();
    if (!scene) throw new Error('Invalid scene playback contract');
    const { canvas, duration } = scene;

    fitCanvas();
    window.pause?.();
    const fps = Number.isFinite(window.FPS) && window.FPS >= 1 ? Math.min(60, window.FPS) : 30;
    let frameId;
    let lastFrame;
    let position = 0;
    let start;
    const draw = time => {
      position = Math.min(duration, Math.max(0, time));
      window.renderAt(position);
    };
    const pause = () => {
      cancelAnimationFrame(frameId);
      frameId = undefined;
    };
    const tick = now => {
      position = Math.min(duration, Math.max(0, (now - start) / 1000));
      const frame = Math.floor(position * fps);
      if (position >= duration || frame !== lastFrame) {
        lastFrame = frame;
        window.renderAt(position >= duration ? duration : frame / fps);
      }
      if (position < duration) frameId = requestAnimationFrame(tick);
      else frameId = undefined;
    };
    const play = () => {
      if (frameId !== undefined) return;
      if (position >= duration) draw(0);
      lastFrame = Math.floor(position * fps);
      start = performance.now() - position * 1000;
      frameId = requestAnimationFrame(tick);
    };
    window.preview = { play, pause, seek: time => { pause(); draw(time); }, currentTime: () => position };
    draw(0);
    if (!window.textMotionNative) {
      canvas.addEventListener('click', () => frameId === undefined ? play() : pause());
      play();
    }
    return duration;
  };

  if (window.textMotionValidating) window.textMotionValidateScene = async (duration, shotStarts) => {
    try {
      await waitForReady(true);
      const scene = timeline();
      if (!scene || scene.canvas.width !== 1080 || scene.canvas.height !== 1920) {
        throw new Error('Provide a 1080×1920 canvas #c and synchronous window.renderAt(seconds).');
      }
      if (scene.duration !== duration) throw new Error(`window.TOTAL must equal the approved duration of ${duration} seconds.`);
      const fps = window.FPS ?? 25;
      if (![24, 25, 30].includes(fps)) throw new Error('window.FPS must be 24, 25, or 30.');
      window.pause?.();
      const times = new Set([0, duration]);
      for (const [index, start] of shotStarts.entries()) {
        const end = shotStarts[index + 1] ?? duration;
        for (const progress of [0, 0.25, 0.5, 0.75]) times.add(start + (end - start) * progress);
        const edge = Math.min(1 / fps, (end - start) / 8);
        times.add(start + edge);
        times.add(end - edge);
      }
      // Seek back to the beginning after the last frame, just as playback does.
      for (const time of [...times].sort((a, b) => a - b).concat(0)) {
        try {
          const result = window.renderAt(time);
          if (typeof result?.then === 'function') throw new Error('renderAt must finish synchronously.');
          if (scene.canvas.width !== 1080 || scene.canvas.height !== 1920) {
            throw new Error('Keep the output canvas at 1080×1920 while rendering.');
          }
        } catch (error) {
          throw new Error(`renderAt(${time.toFixed(3)}s) failed. ${describe(error)}`);
        }
      }
      return startupError ?? '';
    } catch (error) {
      return describe(error);
    }
  };

  const prepare = window.textMotionPreparePreview = () => preparation ??= prepareTimeline();
  window.textMotionPrepareDocument = async () => timeline() ? await prepare() : 0;

  addEventListener('load', () => {
    if (!window.textMotionNative) void prepare().catch(() => {});
  });
})();
