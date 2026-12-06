(() => {
  let preparation;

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

  const prepareTimeline = async () => {
    const deadline = performance.now() + 10000;
    while (!window.ready && performance.now() < deadline) {
      await new Promise(resolve => setTimeout(resolve, 50));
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

  const prepare = window.textMotionPreparePreview = () => preparation ??= prepareTimeline();
  window.textMotionPrepareDocument = async () => timeline() ? await prepare() : 0;

  addEventListener('load', () => {
    if (!window.textMotionNative) void prepare().catch(() => {});
  });
})();
