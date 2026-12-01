const { clip, beats } = project;
const canvas = document.getElementById('c');
const ctx = canvas.getContext('2d', { alpha: false });
const query = new URLSearchParams(location.search);
const requestedScale = Number(query.get('scale') ?? 1);
const scale = requestedScale >= 0.25 && requestedScale <= 2 ? requestedScale : 1;
const total = clip.durationMs / 1000;
const clamp = seconds => Number.isFinite(seconds) ? Math.max(0, Math.min(seconds, total)) : 0;
const graphemes = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
canvas.width = Math.round(clip.width * scale);
canvas.height = Math.round(clip.height * scale);

function wrap(text, maxWidth) {
  return text.split(/\r\n|\r|\n/u).flatMap(paragraph => {
    const lines = [];
    let line = '';
    for (const token of paragraph.match(/[^\S\r\n]+|\S+/gu) ?? []) {
      if (ctx.measureText(line + token).width <= maxWidth) {
        line += token;
        continue;
      }
      if (line) lines.push(line);
      line = '';
      for (const { segment } of graphemes.segment(token)) {
        if (line && ctx.measureText(line + segment).width > maxWidth) {
          lines.push(line);
          line = '';
        }
        line += segment;
      }
    }
    lines.push(line);
    return lines;
  });
}

function textLayouts(drawingBeats) {
  return drawingBeats.map(beat => {
    const maxWidth = clip.width * 0.82;
    const maxHeight = clip.height * 0.23;
    for (let size = beat.number === drawingBeats.length ? 112 : 96; size >= 48; size -= 4) {
      const font = `600 ${size}px Arial, sans-serif`;
      ctx.font = font;
      const lines = wrap(beat.copy, maxWidth);
      const widths = lines.map(line => ctx.measureText(line).width);
      const lineHeight = size * 1.22;
      const height = lineHeight * lines.length;
      const width = Math.max(...widths);
      if (height <= maxHeight && width <= maxWidth) {
        return { font, lines, widths, lineHeight, height, width, size };
      }
    }
    throw new Error('copy_does_not_fit');
  });
}

let layouts;
let clockAt = 0;
let frameId = null;
const ease = phase => 1 - (1 - phase) ** 3;

function paintCopy(number, progress, opacity = 1) {
  const beat = beats[number - 1];
  const layout = layouts[number - 1];
  const y = beat.layout.anchorY * clip.height - (layout.height - layout.lineHeight) / 2;
  ctx.save();
  ctx.font = layout.font;
  ctx.fillStyle = beat.layout.foreground;
  ctx.textBaseline = 'middle';
  ctx.textAlign = 'left';
  layout.lines.forEach((line, index) => {
    const left = (clip.width - layout.widths[index]) / 2;
    const centerY = y + index * layout.lineHeight;
    if (progress >= 1) {
      ctx.globalAlpha = opacity;
      ctx.fillText(line, left, centerY);
      return;
    }
    const words = [...line.matchAll(/\S+/gu)];
    words.forEach((word, wordIndex) => {
      const start = 0.45 * wordIndex / Math.max(words.length - 1, 1);
      const local = Math.max(0, Math.min((progress - start) / 0.55, 1));
      if (local === 0) return;
      const x = left + ctx.measureText(line.slice(0, word.index)).width;
      const reveal = ease(local);
      ctx.globalAlpha = reveal * opacity;
      ctx.fillText(word[0], x, centerY + (1 - reveal) * 18);
    });
  });
  ctx.restore();
}

function renderAt(seconds) {
  const ms = clamp(seconds) * 1000;
  const index = beats.findLastIndex(beat => beat.startMs <= ms);
  const beat = beats[index];
  ctx.setTransform(canvas.width / clip.width, 0, 0, canvas.height / clip.height, 0, 0);
  ctx.save();
  drawScene({
    ctx, width: clip.width, height: clip.height, beat, previous: beats[index - 1],
    elapsed: ms - beat.startMs, paintCopy,
  });
  ctx.restore();
}

function pause() {
  if (frameId !== null) cancelAnimationFrame(frameId);
  frameId = null;
}

function seek(seconds) {
  pause();
  clockAt = clamp(seconds);
  renderAt(clockAt);
  return clockAt;
}

function play() {
  if (frameId !== null) return;
  if (clockAt === total) clockAt = 0;
  const startedAt = performance.now() - clockAt * 1000;
  function tick(now) {
    clockAt = clamp((now - startedAt) / 1000);
    renderAt(clockAt);
    frameId = clockAt < total ? requestAnimationFrame(tick) : null;
  }
  frameId = requestAnimationFrame(tick);
}

window.TOTAL = total;
window.EVENTS = beats.map(beat => ({ name: `Beat ${beat.number}`, t: beat.startMs / 1000 }));
window.renderAt = renderAt;
window.preview = Object.freeze({ play, pause, seek, currentTime: () => clockAt });
window.motionLayout = () => layouts.map(({ font, size, height, width }, index) => ({
  font, size, height, width, copy: beats[index].copy,
}));
window.ready = document.fonts.ready.then(() => {
  layouts = textLayouts(beats);
  seek(Number(query.get('t') ?? 0));
  return true;
});
