import { readFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { CLIP, ServiceError, sha256 } from './contract.mjs';
import { escapeHtml } from './provider.mjs';
import { validateMotionFunction } from './scene-code.mjs';

export const motionStyles = {
  kinetic: 'Kinetic Typography',
  product: '2.5D Product Motion',
  illustration: 'Layered 2D Illustration',
};
export const maxAssets = 4;
export const maxCreateBody = 12 * 1024 * 1024;
const maxAssetBytes = 2 * 1024 * 1024;
const pngSignature = Buffer.from('89504e470d0a1a0a', 'hex');
const idPattern = /^[a-zA-Z0-9_-]{1,32}$/u;
const colorPattern = /^#[\da-f]{6}$/iu;
export const layerKinds = ['shape', 'path', 'stroke', 'spline', 'ring', 'vector', 'outline', 'text', 'image', 'panel', 'puppet'];
export const actionKinds = ['enter', 'travel', 'pulse', 'gesture', 'draw', 'reveal'];
export const typeStyles = ['sans', 'editorial', 'mono', 'heavy'];
export const layerFinishes = ['solid', 'gradient', 'lit', 'soft-mask', 'letters'];
export const outlineTypeTreatments = ['regular', 'display', 'soft-mask', 'letters'];
const transitions = ['morph', 'match', 'push'];
const invalid = message => new ServiceError(422, 'invalid_motion_plan', message, true);
const between = (n, min, max) => Number.isFinite(n) && n >= min && n <= max;
const string = (value, max, empty = false) =>
  typeof value === 'string' && value.isWellFormed() && value.length <= max && (empty || !!value.trim());
const vector = (value, ranges) => Array.isArray(value) && value.length === ranges.length &&
  value.every((n, i) => between(n, ...ranges[i]));

// Providers use both CSS '#rrggbb' and bare RGB digits for the same solid color.
function cssColor(value) {
  if (typeof value !== 'string') return value;
  const rgb = value.trim().replace(/^#/, '');
  if (/^[a-f0-9]{6}$/iu.test(rgb)) return '#' + rgb;
  if (/^[a-f0-9]{3}$/iu.test(rgb)) return '#' + [...rgb].map(char => char + char).join('');
  return value;
}

// Only path data goes to Path2D; markup, URLs and scripts are never interpreted.
const validPath = value => typeof value === 'string' && value.length <= 1600 &&
  /^[Mm][MmLlHhVvQqTtCcSsAaZz0-9+.,\s-]+$/u.test(value.trim());

export function readMotionAssets(attachments = []) {
  const fail = message => new ServiceError(400, 'invalid_assets', message);
  if (!Array.isArray(attachments) || attachments.length > maxAssets) throw fail('Attach up to four images.');
  return attachments.map((attachment, index) => {
    const { name, data } = attachment ?? {};
    if (!string(name, 160) || typeof data !== 'string' || data.length > Math.ceil(maxAssetBytes / 3) * 4) {
      throw fail('Each image must be a PNG of up to 2 MB.');
    }
    const bytes = Buffer.from(data, 'base64');
    if (bytes.length < 45 || bytes.length > maxAssetBytes || bytes.toString('base64') !== data ||
        !bytes.subarray(0, 8).equals(pngSignature) || bytes.toString('ascii', 12, 16) !== 'IHDR' ||
        bytes.toString('ascii', bytes.length - 8, bytes.length - 4) !== 'IEND') {
      throw fail('One of the attachments is not a supported PNG image.');
    }
    const width = bytes.readUInt32BE(16);
    const height = bytes.readUInt32BE(20);
    if (width < 1 || height < 1 || width > 2048 || height > 2048) throw fail('Images must be at most 2048 pixels per side.');
    const alpha = [4, 6].includes(bytes[25]) || bytes.includes(Buffer.from('tRNS'));
    return { index, name, width, height, alpha, sha256: sha256(bytes), bytes };
  });
}

export function resolveDirection(result, assets = []) {
  if (!result || typeof result.style !== 'string' || !Object.hasOwn(motionStyles, result.style) || !string(result.reason, 320) ||
      !string(result.treatment, 2200) || !string(result.ending, 360) ||
      !Number.isInteger(result.durationSeconds) || !between(result.durationSeconds, 8, 20) ||
      typeof result.poseBased !== 'boolean' || !string(result.requiredAsset, 160, true)) {
    throw invalid('Claude did not supply a complete motion direction.');
  }
  if (result.requiredAsset.trim()) {
    throw new ServiceError(422, 'asset_required', `Attach ${result.requiredAsset.trim()} to make this version.`);
  }
  const { style, reason, treatment, ending, durationSeconds, poseBased, assetRoles, title } = result;
  if (title !== undefined && !string(title, 64)) throw invalid('Give the storyboard a short title.');
  if (!Array.isArray(assetRoles) || assetRoles.length !== assets.length ||
      assetRoles.some(role => !['reference', 'feature', 'ending'].includes(role))) {
    throw invalid('Assign each attachment a role in upload order: reference, feature, or ending.');
  }
  const { outline, typeStyle } = result;
  const palette = Array.isArray(result.palette) ? result.palette.map(cssColor) : null;
  if (!typeStyles.includes(typeStyle) || !Array.isArray(palette) || palette.length !== 3 || palette.some(color => typeof color !== 'string' || !colorPattern.test(color)) ||
      !Array.isArray(outline) || !between(outline.length, 5, 10) || outline.some(beat =>
        !string(beat?.focal, 160) || !string(beat.copy, 240, true) ||
        !['trace','gather','pulse','glide','gesture','settle'].includes(beat.move) ||
        !['stack','left','right','center'].includes(beat.layout) ||
        (beat.typeTreatment !== undefined && !outlineTypeTreatments.includes(beat.typeTreatment)) ||
        !Array.isArray(beat.art) || !between(beat.art.length, 1, 4) || beat.art.some(part =>
          !validPath(part?.d) || !['ink','accent','paper','ink-line','accent-line','accent-glow','accent-gradient'].includes(part.paint) ||
          !['hold','draw','enter','travel','pulse'].includes(part.move) ||
          (part.box !== undefined && !(Array.isArray(part.box) && (part.box.length === 0 ||
            vector(part.box, [[0,1],[0,1],[.02,.95],[.02,.9]]))))))) {
    throw invalid('Provide typeStyle, a three-color hex palette and 5–10 beats. Each needs a focal subject, copy, move, layout, and 1–4 drawable SVG paths (d, paint, move).');
  }
  return { style, reason, treatment, ending, durationSeconds, palette, outline, typeStyle, assetRoles, ...(title && { title }), poseBased: style === 'illustration' && poseBased };
}

function resolveActions(shot, layers, last) {
  if (!Array.isArray(shot.actions) || shot.actions.length > 12 || (!last && !shot.actions.length)) {
    throw invalid('Give each moving shot one to twelve timed actions. Only the closing hold may have none.');
  }
  return shot.actions.map(action => {
    const { layer, kind, span, delta } = action ?? {};
    const target = layers.find(item => item.id === layer);
    if (!target || !actionKinds.includes(kind) || !vector(span, [[0,1],[0,1]]) || span[1] - span[0] < .04 ||
        !vector(delta, [[-.5,.5],[-.5,.5],[.25,2],[-120,120]]) ||
        (kind === 'gesture' && target.kind !== 'puppet') || (kind === 'draw' && !['ring','stroke','spline','outline'].includes(target.kind)) ||
        ((target.kind === 'text') !== (kind === 'reveal'))) {
      throw invalid(`Invalid timed action ${kind} on layer ${layer}. Use a compatible layer, ordered 0–1 span, and [dx,dy,scale,turn].`);
    }
    if (!['enter','draw','reveal'].includes(kind) && delta[0] === 0 && delta[1] === 0 &&
        (kind === 'gesture' || (delta[2] === 1 && delta[3] === 0))) {
      throw invalid(`The ${kind} action on ${layer} needs a visible displacement.`);
    }
    return { layer, kind, span, delta };
  });
}

export function exactCopySlots(source) {
  if (source === undefined) return [];
  return source.match(/[^\r\n]*(?:\r\n|\r|\n)|[^\r\n]+$/gu) ?? [source];
}

function resolveLayerStyle(layer, kind, label) {
  const { finish = 'solid', maxTypePx = 0, colors = [] } = layer;
  const text = kind === 'text';
  const usesGradient = finish === 'gradient' || finish === 'lit';
  if (!layerFinishes.includes(finish) ||
      (finish !== 'solid' && !(text ? ['soft-mask','letters'].includes(finish) :
        usesGradient && ['shape','path','stroke','spline','ring','vector','outline'].includes(kind)))) {
    throw invalid(`${label}: choose a finish supported by the layer kind.`);
  }
  if (!Number.isInteger(maxTypePx) || (maxTypePx !== 0 && (!text || !between(maxTypePx, 42, 360)))) {
    throw invalid(`${label}: use zero for automatic text size or a text size from 42 to 360 px.`);
  }
  const stops = Array.isArray(colors) ? colors.map(cssColor) : null;
  if (!stops || stops.length !== (usesGradient ? 2 : 0) || stops.some(color => !colorPattern.test(color))) {
    throw invalid(`${label}: gradient and lit finishes need two extra hex colors. Use an empty array for other finishes.`);
  }
  return { ...(finish !== 'solid' && { finish }), ...(maxTypePx && { maxTypePx }), ...(stops.length && { colors: stops }) };
}

function resolveLayerProgram(program, layer, label) {
  const motionCode = validateMotionFunction(program?.motionCode ?? '', 'motion');
  const deformCode = validateMotionFunction(program?.deformCode ?? '', 'deform');
  if (deformCode && !(['vector', 'outline'].includes(layer.kind) && (layer.d.match(/[mM]/gu) ?? []).length === 1)) {
    throw invalid(`${label}: contour deformation needs one continuous vector or outline path.`);
  }
  return { ...(motionCode && { motionCode }), ...(deformCode && { deformCode }) };
}

function resolveHandoffCode(source, kind) {
  const code = validateMotionFunction(source ?? '', 'handoff');
  if (code && kind === 'push') throw invalid('Use custom handoff motion with match or morph.');
  return code ? { code } : {};
}

export function resolveMotionStoryboard(result, direction, assets, exactCopy) {
  const { shots } = result ?? {};
  const copy = exactCopySlots(exactCopy);
  const durationMs = direction.durationSeconds * 1000;
  if (copy.length > 10) throw new ServiceError(422, 'copy_does_not_fit', 'Use at most ten lines of exact on-screen copy.');
  if (!Array.isArray(shots) || !between(shots.length, Math.max(5, copy.length), 10)) {
    throw invalid('The storyboard needs five to ten shots and room for all supplied copy.');
  }
  let startMs = 0;
  const beats = shots.map((shot, i) => {
    const last = i === shots.length - 1;
    const { endMs, focal, motion, transition, layers, camera } = shot ?? {};
    const background = cssColor(shot?.background);
    if (!Number.isInteger(endMs) || endMs > durationMs || endMs - startMs < (last ? 1100 : 550) ||
        (typeof background !== 'string' || !colorPattern.test(background)) || !string(focal, 160) || !string(motion, 460) ||
        !vector(camera, [[-.4,.4],[-.4,.4],[.65,1.55],[-45,45]]) ||
        !Array.isArray(layers) || !between(layers.length, 1, 12)) {
      throw invalid(`Shot ${i + 1} has invalid timing, camera, or layers.`);
    }
    const onScreen = exactCopy === undefined ? shot.copy : copy[i - (shots.length - copy.length)] ?? '';
    if (!string(onScreen, 1200, !last || exactCopy !== undefined)) throw invalid(`Shot ${i + 1} needs valid copy.`);
    const ids = new Set();
    const next = layers.map(layer => {
      const { id, kind, pose, asset = -1, points = [], mask = 'none', part = -1 } = layer ?? {};
      const color = cssColor(layer?.color);
      const label = `Shot ${i + 1}, layer ${typeof id === 'string' ? id.slice(0, 32) : ids.size + 1}`;
      if (typeof id !== 'string' || !idPattern.test(id) || ids.has(id) || !layerKinds.includes(kind)) {
        throw invalid(`${label}: use a unique layer ID and a supported kind.`);
      }
      if (!vector(pose, [[-.75,1.75],[-.75,1.75],[.001,2],[.001,2],[-360,360],[0,1],[-1,1],[-65,65],[0,1]])) {
        throw invalid(`${label}: pose must have nine entries [x,y,w,h,rotation,opacity,depth,tilt,radius]; opacity is 0–1, tilt ±65 and radius 0–1.`);
      }
      if (typeof color !== 'string' || !colorPattern.test(color) || !['none','round','circle'].includes(mask)) {
        throw invalid(`${label}: use a six-digit hex color and mask none, round, or circle.`);
      }
      if (!Number.isInteger(asset) || asset < -1 || asset >= assets.length || (kind === 'image' && asset < 0)) {
        throw invalid(`${label}: use an existing zero-based asset index, or -1 for original graphics.`);
      }
      if (!Array.isArray(points) || points.length > 24 || points.some(p => !vector(p, [[0,1],[0,1]])) ||
          (kind === 'path' && points.length < 3) || (['stroke','spline'].includes(kind) && points.length < 2)) {
        throw invalid(`${label}: provide normalized [x,y] points, with at least three for a path.`);
      }
      if ((kind === 'panel' && direction.style !== 'product') ||
          (kind === 'puppet' && (direction.style !== 'illustration' || points.length < 3 || !assets[asset]?.alpha))) {
        throw invalid(`${label}: panels require product motion, and puppets require illustration motion, pins, and a transparent attachment.`);
      }
      if (!Number.isInteger(part) || !between(part, -1, 9) || (kind === 'text' &&
          (pose[5] !== 1 || pose[6] !== 0 || pose[7] !== 0 || Math.abs(pose[4]) > 5 ||
           pose[0] - pose[2] / 2 < .03 || pose[0] + pose[2] / 2 > .97 ||
           pose[1] - pose[3] / 2 < .035 || pose[1] + pose[3] / 2 > .965))) {
        throw invalid(`${label}: keep text in the safe area at opacity 1, depth and tilt 0, and rotation within ±5°.`);
      }
      const vectorArt = kind === 'vector' || kind === 'outline';
      if (vectorArt && !validPath(layer.d)) throw invalid(`${label}: provide a drawable SVG path d in a 100×100 local box.`);
      ids.add(id);
      return { id, kind, pose, color, asset, points, mask, part, ...resolveLayerStyle(layer, kind, label),
        ...resolveLayerProgram(layer, { kind, d: layer.d }, label), ...(vectorArt ? { d: layer.d } : {}) };
    });
    const text = next.filter(layer => layer.kind === 'text');
    const lines = onScreen.split(/\r\n|\r|\n/u);
    const parts = new Set(text.map(layer => layer.part));
    if (onScreen.trim() && !(text.length === 1 && parts.has(-1)) &&
        (parts.has(-1) || text.length !== parts.size || lines.some((line, part) => line.trim() && !parts.has(part)) ||
         text.some(layer => layer.part >= lines.length))) {
      throw invalid(`Shot ${i + 1} must place all of its on-screen copy in text layers.`);
    }
    if (!last && (!transition || !transitions.includes(transition.kind) || !string(transition.note, 460) ||
        !ids.has(transition.layer) || next.find(layer => layer.id === transition.layer)?.kind === 'text' ||
        (transition.toLayer && (typeof transition.toLayer !== 'string' || !idPattern.test(transition.toLayer))) ||
        !Number.isInteger(transition.ms) || !between(transition.ms, 160, 850))) {
      throw invalid(`Shot ${i + 1} needs a supported transition with a visible source object.`);
    }
    const incoming = i ? shots[i - 1].transition.ms : 0;
    if (endMs - startMs - incoming < 340) throw invalid(`Shot ${i + 1} needs more time after its transition.`);
    if (i) {
      const prior = shots[i - 1].transition;
      if (prior.kind !== 'push' && !next.some(layer => layer.id === (prior.toLayer || prior.layer) && layer.kind !== 'text')) {
        throw invalid(`Shot ${i + 1} must carry the preceding transition object into the new layout.`);
      }
    }
    const framePhase = shot.framePhase ?? .54;
    if (!between(framePhase, .4, .9)) throw invalid(`Shot ${i + 1} needs a representative framePhase between .4 and .9.`);
    const stillAtMs = startMs + incoming + Math.floor((endMs - startMs - incoming) * framePhase);
    if (!typeStyles.includes(shot.typeStyle)) throw invalid(`Shot ${i + 1} needs a supported typeStyle.`);
    const beat = { number: i + 1, startMs, endMs, stillAtMs, copy: onScreen, background, focal, motion,
      typeStyle: shot.typeStyle, actions: resolveActions(shot, next, last),
      layers: next, camera, transition: last ? null : { kind: transition.kind, layer: transition.layer, toLayer: transition.toLayer || transition.layer,
        note: transition.note, ms: transition.ms, ...resolveHandoffCode(transition.code, transition.kind) } };
    startMs = endMs;
    return beat;
  });
  if (startMs !== durationMs) throw invalid('The final shot must end exactly at the selected duration.');
  direction.assetRoles.forEach((role, index) => {
    if (role === 'reference') return;
    const targets = role === 'ending' ? beats.slice(-1) : beats;
    if (!targets.some(beat => beat.layers.some(layer => layer.asset === index &&
        ['image','panel','puppet'].includes(layer.kind) && layer.pose[5] >= .5 &&
        layer.pose[0] >= 0 && layer.pose[0] <= 1 && layer.pose[1] >= 0 && layer.pose[1] <= 1))) {
      throw invalid(`Place attachment ${index} in a visible image, panel or puppet layer ${role === 'ending' ? 'in the final shot' : 'in the storyboard'}.`);
    }
  });
  return { version: 2, direction, clip: { ...CLIP, durationMs, fps: direction.poseBased ? 24 : 30 }, beats };
}

export function resolveChoreography(result, plan) {
  const { tracks, events, programs = [], handoffs = [] } = result ?? {};
  if (!Array.isArray(tracks) || !Array.isArray(events) || tracks.length > 100 || events.length > 60) {
    throw invalid('The animation returned invalid tracks or timeline events.');
  }
  const used = new Set();
  const movement = tracks.map(track => {
    const { shot, layer, keys } = track ?? {};
    const target = plan.beats[shot - 1]?.layers.find(item => item.id === layer);
    const identity = `${shot}:${layer}`;
    if (!Number.isInteger(shot) || !target || used.has(identity) || !Array.isArray(keys) ||
        !between(keys.length, 2, 8) || keys.some((key, i) =>
          !vector(key, [[0,1],[-.5,.5],[-.5,.5],[.25,2],[-120,120],[0,1],[-.42,.42],[-.42,.42]]) ||
          (i > 0 && key[0] <= keys[i - 1][0]))) {
      throw invalid('A motion track has an invalid layer or keyframe.');
    }
    used.add(identity);
    return { shot, layer, keys };
  });
  const names = new Set(plan.beats.map(beat => `shot.${beat.number}`));
  const cues = events.map(event => {
    if (!event || !string(event.name, 48) || names.has(event.name) ||
        !Number.isInteger(event.ms) || !between(event.ms, 0, plan.clip.durationMs)) {
      throw invalid('A timeline event has an invalid name or time.');
    }
    names.add(event.name);
    return { name: event.name, ms: event.ms };
  });
  if (!Array.isArray(programs) || programs.length > 30 || !Array.isArray(handoffs) || handoffs.length >= plan.beats.length) {
    throw invalid('Use up to thirty layer programs and one program per handoff.');
  }
  const layerTargets = new Set();
  const customLayers = programs.map(program => {
    const { shot, layer } = program ?? {};
    const target = Number.isInteger(shot) && plan.beats[shot - 1]?.layers.find(item => item.id === layer);
    const id = `${shot}:${layer}`;
    if (!target || layerTargets.has(id)) throw invalid('A custom layer program must target one approved shot and layer.');
    layerTargets.add(id);
    return { shot, layer, ...resolveLayerProgram(program, target, id) };
  });
  const handoffTargets = new Set();
  const customHandoffs = handoffs.map(program => {
    const { shot, code } = program ?? {};
    const transition = Number.isInteger(shot) && plan.beats[shot - 1]?.transition;
    if (!transition || handoffTargets.has(shot)) throw invalid('A custom handoff must target an approved transition.');
    handoffTargets.add(shot);
    return { shot, ...resolveHandoffCode(code, transition.kind) };
  });
  return { tracks: movement, events: cues, programs: customLayers, handoffs: customHandoffs };
}

function motionFunctions(plan, choreography) {
  const entries = { motion: [], deform: [], handoff: [] };
  const add = (name, key, source) => {
    if (!source) return;
    const body = validateMotionFunction(source, name);
    entries[name].push(`[${JSON.stringify(key)}, (${body}\n)]`);
  };
  for (const beat of plan.beats) {
    for (const layer of beat.layers) {
      const key = `design:${beat.number}:${layer.id}`;
      add('motion', key, layer.motionCode);
      add('deform', key, layer.deformCode);
    }
    add('handoff', `design:${beat.number}`, beat.transition?.code);
  }
  for (const program of choreography.programs ?? []) {
    const key = `build:${program.shot}:${program.layer}`;
    add('motion', key, program.motionCode);
    add('deform', key, program.deformCode);
  }
  for (const { shot, code } of choreography.handoffs ?? []) add('handoff', `build:${shot}`, code);
  return Object.entries(entries).map(([name, pairs]) =>
    `${name}: new Map([${pairs.join(',\n')}])`).join(',\n');
}

export async function motionHtml(plan, assets, choreography = { tracks: [], events: [] }) {
  const runtime = await readFile(new URL('./templates/motion-runtime.js', import.meta.url), 'utf8');
  const images = assets.map(asset => `data:image/png;base64,${asset.bytes.toString('base64')}`);
  const data = JSON.stringify({ ...plan, images, choreography }).replaceAll('<', '\\u003c');
  const script = `\n'use strict';\nconst project = ${data};\nconst sceneFunctions = {${motionFunctions(plan, choreography)}};\n${runtime}\n`;
  const hash = createHash('sha256').update(script).digest('base64');
  const csp = `default-src 'none'; script-src 'sha256-${hash}'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; connect-src 'none'`;
  return `<!doctype html><html lang="en"><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="${csp}"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Text Motion animation</title><style>html,body{height:100%;margin:0;background:#111218}body{display:grid;place-items:center}canvas{display:block;width:min(100vw,56.25vh);height:auto;aspect-ratio:9/16}</style><canvas id="c" aria-label="Text Motion animation"></canvas><script>${script}</script></html>`;
}

export async function motionStoryboardHtml(plan, stills, review) {
  const { direction } = plan;
  const cards = plan.beats.map(beat => `
    <article class="beat" data-beat="${beat.number}">
      <div class="shot-art">
        <img class="frame" width="270" height="480" alt="Representative still for shot ${beat.number}" src="data:image/jpeg;base64,${stills[beat.number - 1]}">
      </div>
      <div class="shot-details">
        <div class="time"><span class="shot-number" aria-label="Shot ${beat.number}">${String(beat.number).padStart(2, '0')}</span><span>${(beat.startMs / 1000).toFixed(2)}–${(beat.endMs / 1000).toFixed(2)} s</span></div>
        <h2>${escapeHtml(beat.focal)}</h2>
        ${beat.copy.trim() ? `<p class="copy">${escapeHtml(beat.copy)}</p>` : ''}
        <p class="motion"><strong>Motion</strong> ${escapeHtml(beat.motion)}</p>
        ${beat.transition ? `<p class="transition"><strong>To shot ${beat.number + 1}</strong> ${escapeHtml(beat.transition.note)}</p>` : ''}
      </div>
    </article>`).join('');
  const status = plan.storyboardSource === 'outline'
    ? 'Outline storyboard. Detailed scene generation was unavailable. Review these shots before approving.'
    : { unavailable: 'Visual review was unavailable.', pass: 'Rendered storyboard frames reviewed.',
      refined: 'Refined after visual review.', revise: review?.notes }[review?.status];
  const openingCopy = plan.beats.find(beat => beat.copy.trim())?.copy.trim().split(/\r?\n/u)[0];
  const title = direction.title || (openingCopy && openingCopy.length <= 48 ? openingCopy : motionStyles[direction.style]);
  const template = await readFile(new URL('./templates/motion-storyboard.html', import.meta.url), 'utf8');
  return template.replace('<!-- DIRECTION -->', () => `
    <header>
      <div class="board-meta"><span>Storyboard</span><span>${direction.durationSeconds} s · 9:16</span></div>
      <h1>${escapeHtml(title)}</h1>
      ${title === motionStyles[direction.style] ? '' : `<p class="style">${motionStyles[direction.style]}</p>`}
      <p>${escapeHtml(direction.treatment)}</p>
      <p class="ending"><strong>Ending</strong> ${escapeHtml(direction.ending)}</p>
      ${status ? `<p class="status">${escapeHtml(status)}</p>` : ''}
    </header>`)
    .replace('<!-- CARDS -->', () => cards);
}
