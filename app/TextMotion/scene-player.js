(() => {
  let preparation;

  window.textMotionPrepare = () => preparation ??= (async () => {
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
    const canvas = document.getElementById('c');
    const duration = window.TOTAL;
    if (!(canvas instanceof HTMLCanvasElement) || typeof window.renderAt !== 'function' ||
        !Number.isFinite(duration) || duration < 1 || duration > 20) {
      throw new Error('Invalid scene playback contract');
    }

    window.pause?.();
    let frameId;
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
      draw((now - start) / 1000);
      if (position < duration) frameId = requestAnimationFrame(tick);
      else frameId = undefined;
    };
    const play = () => {
      if (frameId !== undefined) return;
      if (position >= duration) draw(0);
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
  })();

  addEventListener('load', () => {
    if (!window.textMotionNative) void window.textMotionPrepare().catch(() => {});
  });
})();
