const { clip, beats, direction, choreography } = project;
const canvas = document.getElementById('c');
const ctx = canvas.getContext('2d', { alpha: false });
const query = new URLSearchParams(location.search);
const requestedScale = Number(query.get('scale') ?? 1);
const scale = requestedScale >= .25 && requestedScale <= 2 ? requestedScale : 1;
const { width: W, height: H, durationMs } = clip;
canvas.width = Math.round(W * scale);
canvas.height = Math.round(H * scale);
const total = durationMs / 1000;
const clamp = (n, min = 0, max = 1) => Math.max(min, Math.min(max, n));
const lerp = (a, b, t) => a + (b - a) * t;
const smooth = t => t * t * (3 - 2 * t);
const radians = degrees => degrees * Math.PI / 180;
const tracks = new Map(choreography.tracks.map(({ shot, layer, keys }) => [shot + ':' + layer, keys]));
const images = [];
const textures = new Map();
const textLayouts = new Map();
const vectorPaths = new Map();

function vectorPath(d) {
  if (vectorPaths.has(d)) return vectorPaths.get(d);
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  svg.setAttribute('d', d);
  const length = svg.getTotalLength();
  if (!Number.isFinite(length) || length <= 0) throw new Error('invalid_vector');
  const points = Array.from({ length: 49 }, (_, i) => {
    const { x, y } = svg.getPointAtLength(i * length / 48);
    return [x, y];
  });
  const result = { path: new Path2D(d), length, points };
  vectorPaths.set(d, result);
  return result;
}
const drawingOrder = new Map(beats.map(beat => {
  const panels = beat.layers.filter(layer => layer.kind === 'panel').sort((a, b) => a.pose[6] - b.pose[6]);
  const fills = beat.layers.filter(layer => layer.kind !== 'text').map(layer => layer.kind === 'panel' ? panels.shift() : layer);
  return [beat.number, [...fills, ...beat.layers.filter(layer => layer.kind === 'text')]];
}));
const segmenter = new Intl.Segmenter(undefined, { granularity: 'grapheme' });

function cameraAt(ms) {
  const last = beats.length - 1;
  const i = beats.findIndex(beat => beat.stillAtMs > ms);
  if (i === 0) return beats[0].camera;
  if (i === -1) return beats[last].camera;
  const left = beats[i - 1];
  const right = beats[i];
  const gap = right.stillAtMs - left.stillAtMs;
  const t = (ms - left.stillAtMs) / gap;
  const slope = (index, k) => {
    if (!index || index === last) return 0;
    const a = beats[index - 1], b = beats[index], c = beats[index + 1];
    const l = (b.camera[k] - a.camera[k]) / (b.stillAtMs - a.stillAtMs);
    const r = (c.camera[k] - b.camera[k]) / (c.stillAtMs - b.stillAtMs);
    return l * r > 0 ? 2 * l * r / (l + r) : 0;
  };
  return left.camera.map((value, k) => {
    const delta = right.camera[k] - value;
    const a = slope(i - 1, k) * gap, b = slope(i, k) * gap;
    return value + delta * smooth(t) + a * t * (1 - t) ** 2 + b * t * t * (t - 1);
  });
}

function keyAt(keys, t) {
  const index = keys.findIndex(key => key[0] > t);
  if (index === 0) return keys[0];
  if (index === -1) return keys.at(-1);
  const a = keys[index - 1], b = keys[index];
  const u = smooth((t - a[0]) / (b[0] - a[0]));
  return a.map((value, i) => lerp(value, b[i], u));
}

function bounded(value, low, high, fallback = 0) {
  if (value === undefined) return fallback;
  if (!Number.isFinite(value)) throw new Error('invalid_motion_function');
  return clamp(value, low, high);
}

function applyMotion(pose, offsets, weight, kind) {
  const text = kind === 'text';
  pose[0] += bounded(offsets.x, text ? -.06 : -.5, text ? .06 : .5) * weight;
  pose[1] += bounded(offsets.y, text ? -.06 : -.5, text ? .06 : .5) * weight;
  pose[4] += bounded(offsets.turn, text ? -5 : -150, text ? 5 : 150) * weight;
  pose[5] *= lerp(1, bounded(offsets.alpha, 0, 1, 1), weight);
  if (text) {
    pose[0] = clamp(pose[0], .03 + pose[2] / 2, .97 - pose[2] / 2);
    pose[1] = clamp(pose[1], .035 + pose[3] / 2, .965 - pose[3] / 2);
    pose[4] = clamp(pose[4], -5, 5);
  } else {
    pose[2] *= lerp(1, bounded(offsets.sx, .22, 2, 1), weight);
    pose[3] *= lerp(1, bounded(offsets.sy, .22, 2, 1), weight);
    pose[7] += bounded(offsets.tilt, -50, 50) * weight;
  }
}

function deformedVector(layer, phase, programs) {
  const vector = vectorPath(layer.d);
  const path = new Path2D();
  let length = 0;
  let last;
  vector.points.forEach(([x, y], i) => {
    let px = x, py = y;
    for (const [shape, weight] of programs) {
      const offset = shape(phase, i / (vector.points.length - 1), x / 100, y / 100);
      px += 100 * bounded(offset.x, -.55, .55) * weight;
      py += 100 * bounded(offset.y, -.55, .55) * weight;
    }
    if (last) {
      path.lineTo(px, py);
      length += Math.hypot(px - last[0], py - last[1]);
    } else path.moveTo(px, py);
    last = [px, py];
  });
  return { ...layer, interpolated: { path, length } };
}

function textRevealAt(beat, ms) {
  const incoming = beat.number > 1 ? beats[beat.number - 2].transition.ms : 0;
  const start = beat.startMs + incoming;
  return clamp((ms - start) / Math.min(540, beat.stillAtMs - start));
}

function motionAt(beat, layer, ms, includeBuild) {
  const incoming = beat.number > 1 ? beats[beat.number - 2].transition.ms : 0;
  const start = beat.startMs + incoming;
  const hold = (beat.stillAtMs - start) / (beat.endMs - start);
  const atStill = Math.abs(ms - beat.stillAtMs) < 1e-5;
  const poseTime = direction.poseBased && !atStill ? Math.floor(ms * .012) / .012 : ms;
  const phase = clamp((poseTime - start) / (beat.endMs - start));
  const pose = layer.pose.slice();
  const pins = [0, 0];
  let trace = 1, reveal;
  for (const action of beat.actions ?? []) {
    if (action.layer !== layer.id) continue;
    const [start, end] = action.span;
    const t = clamp((phase - start) / (end - start));
    const ease = smooth(t);
    const amount = action.kind === 'enter' ? 1 - ease : action.kind === 'travel' ? ease : Math.sin(t * Math.PI) ** 2;
    const [dx, dy, zoom, turn] = action.delta;
    switch (action.kind) {
      case 'draw': trace = ease; break;
      case 'reveal': reveal = t; break;
      case 'gesture': pins[0] += dx * amount; pins[1] += dy * amount; break;
      default:
        pose[0] += dx * amount;
        pose[1] += dy * amount;
        pose[2] *= lerp(1, zoom, amount);
        pose[3] *= lerp(1, zoom, amount);
        pose[4] += turn * amount;
        if (action.kind === 'enter') pose[5] *= ease;
    }
  }
  const key = beat.number + ':' + layer.id;
  const keys = tracks.get(key);
  const progress = phase < hold ? phase / hold : (phase - hold) / (1 - hold);
  const builtWeight = !includeBuild || atStill || phase <= 0 || phase >= 1 ? 0 : Math.sin(clamp(progress) * Math.PI) ** 2;
  const designWeight = phase <= 0 || phase >= 1 ? 0 : Math.sin(phase * Math.PI) ** 2;
  if (keys && builtWeight) {
    const [, dx, dy, zoom, turn, opacity, px, py] = keyAt(keys, phase);
    if (layer.kind !== 'text') applyMotion(pose, { x: dx, y: dy, sx: zoom, sy: zoom, turn, alpha: opacity }, builtWeight, layer.kind);
    pins[0] += px * builtWeight;
    pins[1] += py * builtWeight;
  }
  const deform = [];
  for (const [stage, weight] of [['design', designWeight], ['build', builtWeight]]) {
    if (!weight) continue;
    const scope = stage + ':' + key;
    const animate = sceneFunctions.motion.get(scope);
    if (animate) {
      const offsets = animate(phase);
      applyMotion(pose, offsets, weight, layer.kind);
      if (offsets.reveal !== undefined && layer.kind === 'text') {
        reveal = clamp((reveal ?? textRevealAt(beat, ms)) + bounded(offsets.reveal, -1, 1) * weight);
      }
      pins[0] += bounded(offsets.pinX, -.42, .42) * weight;
      pins[1] += bounded(offsets.pinY, -.42, .42) * weight;
    }
    const shape = sceneFunctions.deform.get(scope);
    if (shape) deform.push([shape, weight]);
  }
  return { pose, pins, trace, reveal, drawnLayer: deform.length ? deformedVector(layer, phase, deform) : layer };
}

function surface(w, h) {
  const node = document.createElement('canvas');
  node.width = w;
  node.height = h;
  return node;
}

// A textured layer is the same mesh in WebGL2 and the Canvas fallback.
function meshRenderer() {
  const surface3D = surface(canvas.width, canvas.height);
  const gl = surface3D.getContext('webgl2', { alpha: true, premultipliedAlpha: true, preserveDrawingBuffer: true });
  if (!gl) return null;
  const vertex = `#version 300 es
    in vec2 point; in vec2 uv; out vec2 st;
    void main(){st=uv;gl_Position=vec4(point,0.,1.);}`;
  const fragment = `#version 300 es
    precision mediump float; in vec2 st; out vec4 colour; uniform sampler2D image;
    void main(){colour=texture(image,st);}`;
  const program = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) return null;
    gl.attachShader(program, shader);
  }
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return null;
  gl.useProgram(program);
  const buffer = gl.createBuffer();
  gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
  for (const [name, offset] of [['point', 0], ['uv', 8]]) {
    const location = gl.getAttribLocation(program, name);
    gl.enableVertexAttribArray(location);
    gl.vertexAttribPointer(location, 2, gl.FLOAT, false, 16, offset);
  }
  gl.viewport(0, 0, canvas.width, canvas.height);
  gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
  const cache = new WeakMap();
  return (source, triangles) => {
    if (gl.isContextLost()) return false;
    let texture = cache.get(source);
    if (!texture) {
      texture = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, source);
      cache.set(source, texture);
    } else gl.bindTexture(gl.TEXTURE_2D, texture);
    const data = new Float32Array(triangles.length * 12);
    let offset = 0;
    for (const triangle of triangles) for (const [x, y, u, v] of triangle) {
      data.set([x / W * 2 - 1, 1 - y / H * 2, u, v], offset);
      offset += 4;
    }
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.bufferData(gl.ARRAY_BUFFER, data, gl.STREAM_DRAW);
    gl.drawArrays(gl.TRIANGLES, 0, data.length / 4);
    ctx.drawImage(surface3D, 0, 0, W, H);
    return true;
  };
}
const drawWebGL = direction.style === 'kinetic' ? null : meshRenderer();

function drawCanvasTriangle(source, triangle) {
  const [a, b, c] = triangle;
  const width = source.width, height = source.height;
  const [u1, v1, u2, v2] = [(b[2] - a[2]) * width, (b[3] - a[3]) * height,
    (c[2] - a[2]) * width, (c[3] - a[3]) * height];
  const det = u1 * v2 - v1 * u2;
  if (!det) return;
  const [x1, y1, x2, y2] = [b[0] - a[0], b[1] - a[1], c[0] - a[0], c[1] - a[1]];
  const [xx, xy, yx, yy] = [(x1 * v2 - x2 * v1) / det, (y1 * v2 - y2 * v1) / det,
    (x2 * u1 - x1 * u2) / det, (y2 * u1 - y1 * u2) / det];
  ctx.save();
  ctx.beginPath();
  const cx = (a[0] + b[0] + c[0]) / 3, cy = (a[1] + b[1] + c[1]) / 3;
  for (const [x, y] of triangle) {
    const n = Math.max(1, Math.hypot(x - cx, y - cy));
    ctx.lineTo(x + (x - cx) / n * .6, y + (y - cy) / n * .6);
  }
  ctx.closePath();
  ctx.clip();
  ctx.transform(xx, xy, yx, yy, a[0] - xx * a[2] * width - yx * a[3] * height,
    a[1] - xy * a[2] * width - yy * a[3] * height);
  ctx.drawImage(source, 0, 0);
  ctx.restore();
}

function sprite(layer) {
  const image = images[layer.asset];
  if (layer.kind !== 'panel' || textures.has(layer)) return textures.get(layer) ?? image;
  const w = 768, h = clamp(Math.round(w * layer.pose[3] * H / (layer.pose[2] * W)), 240, 1440);
  const paper = surface(w, h);
  const pen = paper.getContext('2d');
  pen.fillStyle = layer.color;
  pen.beginPath();
  pen.roundRect(0, 0, w, h, layer.mask === 'none' ? 0 : w * .07);
  pen.fill();
  const inset = w * .046;
  if (image) {
    const ratio = Math.min((w - inset * 2) / image.width, (h - inset * 2) / image.height);
    const iw = image.width * ratio, ih = image.height * ratio;
    pen.drawImage(image, (w - iw) / 2, (h - ih) / 2, iw, ih);
  } else {
    const rgb = [1, 3, 5].map(index => parseInt(layer.color.slice(index, index + 2), 16));
    const light = .2126 * rgb[0] + .7152 * rgb[1] + .0722 * rgb[2] > 142;
    pen.fillStyle = light ? '#151c2c' : '#fafbff';
    pen.beginPath();
    pen.arc(w * .16, h * .16, Math.min(w, h) * .045, 0, 2 * Math.PI);
    pen.fill();
    pen.globalAlpha = .74;
    for (let i = 0; i < 3; i++) {
      pen.beginPath();
      pen.roundRect(w * .13, h * (.32 + i * .17), w * (.7 - i * .09), h * .072, 16);
      pen.fill();
    }
  }
  textures.set(layer, paper);
  return paper;
}

function texturedLayer(layer, pose, camera, move) {
  const source = sprite(layer);
  const [x, y, w, h, angle, , z, tilt] = pose;
  const [cx, cy, zoom, orbit] = camera;
  const isPanel = layer.kind === 'panel';
  const isPuppet = layer.kind === 'puppet';
  const cols = isPuppet ? 8 : 4, rows = isPuppet ? 10 : 4;
  const spin = radians(angle), skew = radians(tilt + (isPanel ? orbit : 0));
  const [rc, rs, sc, ss] = [Math.cos(spin), Math.sin(spin), Math.cos(skew), Math.sin(skew)];
  const iw = isPanel ? w * W : Math.min(w * W, h * H * source.width / source.height);
  const ih = isPanel ? h * H : iw * source.height / source.width;
  const grid = [];
  for (let j = 0; j <= rows; j++) for (let i = 0; i <= cols; i++) {
    const u = i / cols, v = j / rows;
    let dx = 0, dy = 0;
    if (isPuppet) {
      let pull = 0, total = 0;
      layer.points.forEach(([px, py], pin) => {
        const weight = 1 / (.006 + (u - px) ** 2 + (v - py) ** 2) ** 1.65;
        total += weight;
        if (pin < layer.points.length - 2) pull += weight * (pin === 0 ? 1 : .25);
      });
      dx = move[0] * pull / total;
      dy = move[1] * pull / total;
    }
    const localX = (u - .5 + dx) * iw;
    const localY = (v - .5 + dy) * ih;
    const perspective = isPanel ? zoom / Math.max(.3, 1 - z * .24 - localX * ss / (W * 1.55)) : 1;
    const xx = localX * sc * perspective, yy = localY * perspective;
    const px = (x - (isPanel ? cx * (.22 + .12 * z) : 0)) * W;
    const py = (y - (isPanel ? cy * (.22 + .12 * z) : 0)) * H;
    grid.push([px + xx * rc - yy * rs, py + xx * rs + yy * rc, u, v]);
  }
  const triangles = [];
  for (let j = 0; j < rows; j++) for (let i = 0; i < cols; i++) {
    const current = j * (cols + 1) + i;
    const [a, b, c, d] = [grid[current], grid[current + 1], grid[current + cols + 1], grid[current + cols + 2]];
    triangles.push([a, b, d], [a, d, c]);
  }
  if (!drawWebGL?.(source, triangles)) for (const triangle of triangles) drawCanvasTriangle(source, triangle);
}

function linesFor(copy, maxWidth) {
  return copy.split(/\r\n|\r|\n/u).flatMap(paragraph => {
    const lines = [];
    let line = '';
    for (const token of paragraph.match(/[^\S\r\n]+|\S+/gu) ?? []) {
      if (ctx.measureText(line + token).width <= maxWidth) { line += token; continue; }
      if (line) lines.push(line);
      line = '';
      for (const { segment } of segmenter.segment(token)) {
        if (line && ctx.measureText(line + segment).width > maxWidth) { lines.push(line); line = ''; }
        line += segment;
      }
    }
    return [...lines, line];
  });
}

function layoutCopy(beat, layer) {
  const copy = layer.part < 0 ? beat.copy : beat.copy.split(/\r\n|\r|\n/u)[layer.part] ?? '';
  const maxWidth = layer.pose[2] * W, maxHeight = layer.pose[3] * H;
  const family = { editorial: 'Georgia, serif', mono: '"Courier New", monospace', heavy: '"Arial Black", Helvetica, sans-serif' }[beat.typeStyle] ?? 'Helvetica, Arial, sans-serif';
  const weight = beat.typeStyle === 'heavy' ? 900 : beat.typeStyle === 'editorial' ? 600 : 700;
  const typeLimit = layer.maxTypePx || (beat.number === beats.length ? 132 : 112);
  for (let size = Math.min(typeLimit, Math.floor(maxHeight / 1.2)); size >= 34; size -= 2) {
    const font = `${weight} ${size}px ${family}`;
    ctx.font = font;
    const lines = linesFor(copy, maxWidth);
    const widths = lines.map(line => ctx.measureText(line).width);
    if (lines.length * size * 1.18 <= maxHeight && widths.every(width => width <= maxWidth)) {
      return { copy, font, lines, widths, size, lineHeight: size * 1.18 };
    }
  }
  if (!copy.trim()) return { copy, lines: [], widths: [], size: 34, lineHeight: 40, font: `700 34px ${family}` };
  throw new Error('copy_does_not_fit');
}

function paintText(beat, layer, pose, ms, reveal) {
  const layout = textLayouts.get(layer);
  const t = reveal ?? textRevealAt(beat, ms);
  const opacity = ctx.globalAlpha;
  ctx.font = layout.font;
  ctx.textBaseline = 'middle';
  ctx.fillStyle = layer.color;
  layout.lines.forEach((line, i) => {
    const y = pose[1] * H + (i - (layout.lines.length - 1) / 2) * layout.lineHeight;
    const x = pose[0] * W - layout.widths[i] / 2;
    if (t === 1) { ctx.fillText(line, x, y); return; }
    if (layer.finish === 'soft-mask') {
      const baseline = y + (1 - smooth(t)) * layout.size * .72;
      const edge = y + layout.size * (.54 - (1 - smooth(t)) * .18);
      const feather = ctx.createLinearGradient(0, edge - layout.size * .32, 0, edge);
      feather.addColorStop(0, layer.color);
      feather.addColorStop(1, layer.color + '00');
      ctx.save();
      ctx.globalAlpha *= Math.min(1, t * 5);
      ctx.fillStyle = feather;
      ctx.fillText(line, x, baseline);
      ctx.restore();
      return;
    }
    if (layer.finish === 'letters') {
      const letters = Array.from(segmenter.segment(line));
      const count = Math.floor(t * (letters.length + 1));
      ctx.fillText(line.slice(0, letters[count]?.index ?? line.length), x, y);
      return;
    }
    const words = [...line.matchAll(/\S+/gu)];
    words.forEach((word, j) => {
      const p = smooth(clamp((t - .45 * j / Math.max(1, words.length - 1)) / .55));
      ctx.globalAlpha = opacity * p;
      ctx.filter = p === 1 ? 'none' : `blur(${(1 - p) * 5}px)`;
      ctx.fillText(word[0], x + ctx.measureText(line.slice(0, word.index)).width, y + (1 - p) * 15);
    });
  });
}

function graphicPaint(layer, x, y, width, height) {
  if (!layer.colors) return layer.color;
  const [mid, highlight] = layer.colors;
  if (layer.finish === 'lit') {
    const radius = Math.min(width, height) * .72;
    const gradient = ctx.createRadialGradient(x + width * .67, y + height * .19, 0,
      x + width * .48, y + height * .45, radius);
    gradient.addColorStop(0, highlight);
    gradient.addColorStop(.24, mid);
    gradient.addColorStop(.72, layer.color);
    gradient.addColorStop(1, layer.color);
    ctx.shadowColor = mid + '5c';
    ctx.shadowBlur = Math.min(42, radius * .27) * scale;
    return gradient;
  }
  const gradient = ctx.createLinearGradient(x, y + height, x + width, y);
  gradient.addColorStop(0, layer.color);
  gradient.addColorStop(.52, mid);
  gradient.addColorStop(1, highlight);
  return gradient;
}

// Subdivide the curves in canvas space so a pen draws at a uniform speed along the stroke.
function paintStroke(layer, w, h, trace) {
  if (trace <= 0) return;
  ctx.beginPath();
  ctx.strokeStyle = graphicPaint(layer, -w / 2, -h / 2, w, h);
  ctx.lineWidth = Math.max(2, Math.min(w, h) * (layer.pose[8] || .04));
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  if (layer.kind === 'ring') {
    ctx.ellipse(0, 0, w / 2, h / 2, 0, -Math.PI / 2, -Math.PI / 2 + trace * Math.PI * 2);
  } else {
    const points = layer.points.map(([x, y]) => [(x - .5) * w, (y - .5) * h]);
    const path = [points[0]];
    let length = 0;
    for (let i = 1; i < points.length; i++) {
      const a = points[i - 1], b = points[i];
      const prev = points[Math.max(0, i - 2)], next = points[Math.min(points.length - 1, i + 1)];
      const steps = layer.kind === 'spline' ? 10 : 1;
      for (let j = 1; j <= steps; j++) {
        const t = j / steps, u = 1 - t;
        const point = a.map((x, k) => lerp(x, b[k], smooth(t)) +
          ((b[k] - prev[k]) * u - (next[k] - x) * t) * u * t / 2);
        const last = path.at(-1);
        length += Math.hypot(point[0] - last[0], point[1] - last[1]);
        path.push(point);
      }
    }
    ctx.moveTo(...path[0]);
    for (const point of path.slice(1)) ctx.lineTo(...point);
    if (trace < 1 && length > 0) ctx.setLineDash([trace * length, length + 1]);
  }
  ctx.stroke();
}

function paintLayer(beat, layer, pose, camera, pins, ms, trace = 1, reveal) {
  let [x, y, w, h, turn, opacity, , , radius] = pose;
  if (opacity <= 0) return;
  if (layer.kind !== 'text' && layer.kind !== 'panel') {
    const [cx, cy, zoom] = camera;
    x = .5 + (x - .5) * zoom - cx * .28;
    y = .5 + (y - .5) * zoom - cy * .28;
    w *= zoom;
    h *= zoom;
  }
  ctx.save();
  ctx.globalAlpha = opacity;
  if (layer.kind === 'text') {
    ctx.translate(x * W, y * H);
    ctx.rotate(radians(turn));
    paintText(beat, layer, [0, 0], ms, reveal);
  } else if (layer.kind === 'panel' || layer.kind === 'puppet') {
    if (layer.kind === 'panel' && pose[6] < 0) ctx.filter = `blur(${-pose[6] * 6}px)`;
    texturedLayer(layer, [x, y, w, h, ...pose.slice(4)], camera, pins);
  } else {
    ctx.translate(x * W, y * H);
    ctx.rotate(radians(turn));
    const pw = w * W, ph = h * H;
    if (layer.kind === 'vector' || layer.kind === 'outline') {
      const { path, length } = layer.interpolated ?? vectorPath(layer.d);
      ctx.scale(pw / 100, ph / 100);
      ctx.translate(-50, -50);
      if (layer.kind === 'vector') {
        ctx.fillStyle = graphicPaint(layer, 0, 0, 100, 100);
        ctx.fill(path, 'evenodd');
      } else if (trace > 0) {
        ctx.strokeStyle = graphicPaint(layer, 0, 0, 100, 100);
        ctx.lineWidth = Math.max(.4, (radius || .025) * 100);
        ctx.lineCap = 'round';
        ctx.lineJoin = 'round';
        if (trace < 1) ctx.setLineDash([trace * length, length + .1]);
        ctx.stroke(path);
      }
      ctx.restore();
      return;
    }
    if (['ring','stroke','spline'].includes(layer.kind)) {
      paintStroke(layer, pw, ph, trace);
      ctx.restore();
      return;
    }
    const path = () => {
      ctx.beginPath();
      if (layer.kind === 'path') {
        layer.points.forEach(([a, b]) => ctx.lineTo((a - .5) * pw, (b - .5) * ph));
        ctx.closePath();
      } else if (layer.mask === 'circle') ctx.ellipse(0, 0, pw / 2, ph / 2, 0, 0, 2 * Math.PI);
      else ctx.roundRect(-pw / 2, -ph / 2, pw, ph, Math.min(.5, radius) * Math.min(pw, ph));
    };
    path();
    ctx.fillStyle = graphicPaint(layer, -pw / 2, -ph / 2, pw, ph);
    if (layer.kind === 'image') {
      if (layer.mask !== 'none') ctx.clip();
      const image = images[layer.asset];
      const fit = Math.min(pw / image.width, ph / image.height);
      const iw = image.width * fit, ih = image.height * fit;
      ctx.drawImage(image, -iw / 2, -ih / 2, iw, ih);
    } else ctx.fill();
  }
  ctx.restore();
}

function paintShot(beat, ms, camera, includeBuild, omit) {
  for (const layer of drawingOrder.get(beat.number)) {
    if (layer.id === omit) continue;
    const { pose, pins, trace, reveal, drawnLayer } = motionAt(beat, layer, ms, includeBuild);
    paintLayer(beat, drawnLayer, pose, camera, pins, ms, trace, reveal);
  }
}

function mixColor(from, to, phase) {
  return '#' + [1, 3, 5].map(index => {
    const a = parseInt(from.slice(index, index + 2), 16);
    const b = parseInt(to.slice(index, index + 2), 16);
    return Math.round(lerp(a, b, phase)).toString(16).padStart(2, '0');
  }).join('');
}

function transitionLayer(from, to, phase, pose) {
  const selected = phase < .5 ? from : to;
  if (phase <= 0 || phase >= 1) return selected;
  const color = mixColor(from.color, to.color, phase);
  const colors = from.finish === to.finish && from.colors && to.colors
    ? from.colors.map((stop, i) => mixColor(stop, to.colors[i], phase)) : selected.colors;
  // Interpolate along arc length so paths with different command counts can hand off smoothly.
  if (phase > 0 && phase < 1 && from.kind === to.kind && ['outline','vector'].includes(from.kind) && from.d !== to.d &&
      [from, to].every(layer => (layer.d.match(/[mM]/g) ?? []).length === 1)) {
    const a = vectorPath(from.d), b = vectorPath(to.d);
    const path = new Path2D();
    a.points.forEach(([x, y], i) => {
      const xx = lerp(x, b.points[i][0], phase), yy = lerp(y, b.points[i][1], phase);
      if (i) path.lineTo(xx, yy);
      else path.moveTo(xx, yy);
    });
    return { ...selected, color, colors, interpolated: { path, length: lerp(a.length, b.length, phase) } };
  }
  if (!['shape', 'path'].includes(from.kind) || !['shape', 'path'].includes(to.kind)) return selected;
  if (from.kind === 'path' && to.kind === 'path' && from.points.length === to.points.length) {
    const points = from.points.map(([x, y], i) => [lerp(x, to.points[i][0], phase), lerp(y, to.points[i][1], phase)]);
    return { ...selected, color, colors, points };
  }
  if (from.kind === 'shape' && to.kind === 'shape' && from.mask !== to.mask && phase > 0 && phase < 1) {
    pose[8] = lerp(from.mask === 'circle' ? .5 : from.pose[8], to.mask === 'circle' ? .5 : to.pose[8], phase);
    return { ...selected, color, colors, mask: 'round' };
  }
  return { ...selected, color, colors };
}

function renderAt(seconds, includeBuild = true) {
  const ms = clamp(seconds * 1000, 0, durationMs);
  const index = beats.findLastIndex(beat => beat.startMs <= ms);
  const beat = beats[index], previous = beats[index - 1];
  const transition = previous?.transition;
  const camera = cameraAt(ms);
  ctx.setTransform(canvas.width / W, 0, 0, canvas.height / H, 0, 0);
  ctx.fillStyle = beat.background;
  ctx.fillRect(0, 0, W, H);
  if (!transition || ms - beat.startMs >= transition.ms) {
    paintShot(beat, ms, camera, includeBuild);
    return;
  }
  const fraction = clamp((ms - beat.startMs) / transition.ms);
  const phase = smooth(fraction);
  if (transition.kind === 'push') {
    ctx.save();
    ctx.translate(-W * phase, 0);
    ctx.fillStyle = previous.background;
    ctx.fillRect(0, 0, W, H);
    paintShot(previous, beat.startMs, camera, includeBuild);
    ctx.translate(W, 0);
    paintShot(beat, ms, camera, includeBuild);
    ctx.restore();
    return;
  }
  const early = phase < .5;
  const shown = early ? previous : beat;
  const toLayer = transition.toLayer ?? transition.layer;
  const from = previous.layers.find(layer => layer.id === transition.layer);
  const to = beat.layers.find(layer => layer.id === toLayer);
  const outgoing = motionAt(previous, from, previous.endMs, includeBuild);
  const incoming = motionAt(beat, to, beat.startMs + transition.ms, includeBuild);
  const pose = outgoing.pose.map((value, i) => lerp(value, incoming.pose[i], phase));
  // Wipe the new environment out from the shared object, keeping that object in the foreground.
  ctx.fillStyle = previous.background;
  ctx.fillRect(0, 0, W, H);
  paintShot(previous, previous.endMs, camera, includeBuild, from.id);
  ctx.save();
  ctx.beginPath();
  const x = pose[0] * W, y = pose[1] * H;
  const radius = Math.hypot(Math.max(Math.abs(x), Math.abs(W - x)), Math.max(Math.abs(y), Math.abs(H - y)));
  ctx.arc(x, y, radius * phase, 0, Math.PI * 2);
  ctx.clip();
  ctx.fillStyle = beat.background;
  ctx.fillRect(0, 0, W, H);
  paintShot(beat, ms, camera, includeBuild, to.id);
  ctx.restore();
  if (transition.kind === 'morph') {
    const flood = Math.sin(Math.PI * phase) ** 3;
    const canExpand = [from, to].every(layer => ['shape', 'path'].includes(layer.kind));
    if (canExpand) {
      pose[0] = lerp(pose[0], .5, flood);
      pose[1] = lerp(pose[1], .5, flood);
      pose[2] = lerp(pose[2], 2.25, flood);
      pose[3] = lerp(pose[3], 2.25, flood);
    }
    ctx.save();
    ctx.globalAlpha = smooth(clamp((flood - .25) / .67)) * (canExpand ? 1 : .45);
    ctx.fillStyle = beat.background;
    ctx.fillRect(0, 0, W, H);
    ctx.restore();
  }
  if (fraction > 0 && fraction < 1) {
    const window = Math.sin(Math.PI * fraction) ** 2;
    for (const stage of includeBuild ? ['design','build'] : ['design']) {
      const offset = sceneFunctions.handoff.get(stage + ':' + previous.number);
      if (offset) applyMotion(pose, offset(fraction), window, from.kind);
    }
  }
  const pins = outgoing.pins.map((value, i) => lerp(value, incoming.pins[i], phase));
  paintLayer(shown, transitionLayer(from, to, phase, pose), pose, camera, pins, ms, lerp(outgoing.trace, incoming.trace, phase));
}

let clockAt = 0;
let frameId = null;
function pause() {
  if (frameId !== null) cancelAnimationFrame(frameId);
  frameId = null;
}
function seek(seconds) {
  pause();
  clockAt = clamp(Number.isFinite(seconds) ? seconds : 0, 0, total);
  renderAt(clockAt);
  return clockAt;
}
function play() {
  if (frameId !== null) return;
  if (clockAt === total) clockAt = 0;
  const origin = performance.now() - clockAt * 1000;
  function tick(now) {
    clockAt = clamp((now - origin) / 1000, 0, total);
    renderAt(clockAt);
    frameId = clockAt < total ? requestAnimationFrame(tick) : null;
  }
  frameId = requestAnimationFrame(tick);
}
window.TOTAL = total;
window.EVENTS = [...beats.map(beat => ({ name: 'shot.' + beat.number, t: beat.startMs / 1000 })),
  ...beats.flatMap((beat, i) => {
    const start = beat.startMs + (beats[i - 1]?.transition.ms ?? 0);
    return (beat.actions ?? []).map((action, j) => ({
      name: 'action.' + beat.number + '.' + (j + 1) + '.' + action.kind,
      t: (start + action.span[0] * (beat.endMs - start)) / 1000,
    }));
  }),
  ...choreography.events.map(event => ({ name: event.name, t: event.ms / 1000 }))]
  .sort((a, b) => a.t - b.t);
window.renderAt = renderAt;
window.preview = Object.freeze({ play, pause, seek, currentTime: () => clockAt });
window.motionLayout = () => beats.map(beat => ({ copy: beat.copy, text: beat.layers.filter(layer => layer.kind === 'text')
  .map(layer => ({ id: layer.id, copy: textLayouts.get(layer).copy })) }));
window.ready = Promise.all([document.fonts.ready, ...project.images.map(async (url, i) => {
  const img = new Image();
  img.src = url;
  await img.decode();
  images[i] = img;
})]).then(() => {
  for (const beat of beats) for (const layer of beat.layers) {
    if (layer.kind === 'text') textLayouts.set(layer, layoutCopy(beat, layer));
    if (layer.kind === 'vector' || layer.kind === 'outline') vectorPath(layer.d);
  }
  seek(Number(query.get('t') ?? 0));
  return true;
});
