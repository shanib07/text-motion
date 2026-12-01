function drawScene({ ctx, width, height, beat, previous, elapsed, paintCopy }) {
  const transitionMs = previous?.transition.durationMs ?? 0;
  const incoming = transitionMs ? Math.min(1, elapsed / transitionMs) : 1;
  const anchor = beat.layout.anchorY;
  const prior = previous?.layout ?? beat.layout;
  const earlier = incoming < 0.5;
  const shape = accentAt(beat.number, Math.min(elapsed, beat.endMs - beat.startMs) / 1000, incoming, anchor, prior.anchorY);
  const values = [shape.x, shape.y, shape.width, shape.height, shape.radius];
  if (!values.every(Number.isFinite) || shape.x < 0 || shape.x > 1 || shape.y < 0 || shape.y > 1 ||
      shape.width <= 0 || shape.width > 2 || shape.height <= 0 || shape.height > 2 || shape.radius < 0 || shape.radius > 1) {
    throw new Error('Invalid accent geometry');
  }

  ctx.fillStyle = earlier ? prior.background : beat.layout.background;
  ctx.fillRect(0, 0, width, height);
  const rgb = [1, 3, 5].map(index => {
    const from = parseInt(prior.accent.slice(index, index + 2), 16);
    const to = parseInt(beat.layout.accent.slice(index, index + 2), 16);
    return Math.round(from + (to - from) * incoming);
  });
  ctx.fillStyle = `rgb(${rgb.join(',')})`;
  const shapeWidth = shape.width * width;
  const shapeHeight = shape.height * height;
  ctx.beginPath();
  ctx.roundRect(shape.x * width - shapeWidth / 2, shape.y * height - shapeHeight / 2, shapeWidth, shapeHeight,
    Math.min(shape.radius * width, shapeWidth / 2, shapeHeight / 2));
  ctx.fill();

  if (earlier) paintCopy(previous.number, 1, Math.max(0, 1 - incoming * 3));
  if (incoming === 1) paintCopy(beat.number, Math.min(1, (elapsed - transitionMs) / 300));
}
