import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { CLIP, ServiceError } from './contract.mjs';

const template = name => readFile(new URL(`./templates/${name}`, import.meta.url), 'utf8');
const lines = ['A place to think.', 'Less noise.', 'More focus.', 'Find your next idea.', 'Make it clear.'];
const colors = [
  ['#1c1c29', '#f5f4ee', '#af9cff'],
  ['#e5dfff', '#242032', '#6851b1'],
  ['#2d3181', '#ffffff', '#d8ed90'],
  ['#e9f1c9', '#222621', '#516730'],
  ['#191a23', '#f5f4ee', '#d8ed90'],
];
const carry = { kind: 'carry', durationMs: 350, note: 'Carry the accent into the next frame.' };

export function copyRanges(source) {
  const explicitLines = source.split(/(?<=\n)(?=[\s\S])/u);
  let chunks = explicitLines;
  if (chunks.length > 5 || (chunks.length === 1 && source.length > 72)) {
    chunks = [];
    let current = '';
    for (const word of source.match(/\S+\s*|\s+/gu)) {
      if (current && current.length + word.length > 72) {
        chunks.push(current);
        current = '';
      }
      current += word;
    }
    if (current) chunks.push(current);
  }
  if (chunks.length > 5) {
    throw new ServiceError(422, 'copy_does_not_fit', 'Shorten the exact copy to fit five readable beats.');
  }
  // Put the only line, or the last group of a short script, on the final title card.
  const padded = [...Array(5 - chunks.length).fill(''), ...chunks];
  let offset = 0;
  return padded.map(chunk => {
    const start = offset;
    offset += Buffer.byteLength(chunk);
    return { start, end: offset };
  });
}

export const mockProvider = {
  async generateStoryboard({ exactCopy, revisionNotes }) {
    const titleStart = revisionNotes ? 7000 : 7500;
    const times = [0, 1500, 3500, 5500, titleStart, CLIP.durationMs];
    const anchors = [0.46, 0.49, 0.45, 0.50, 0.47];
    const ranges = exactCopy === undefined ? null : copyRanges(exactCopy);
    return {
      beats: lines.map((copy, index) => {
        const [background, foreground, accent] = colors[index];
        const last = index === 4;
        return {
          number: index + 1,
          startMs: times[index],
          endMs: times[index + 1],
          stillAtMs: times[index] + 900,
          ...(ranges ? { copyRange: ranges[index] } : { copy }),
          layout: { anchorY: anchors[index], background, foreground, accent },
          motion: {
            kind: 'word_rise',
            note: last ? 'Ease the title in and hold it in place.' : 'Raise and fade the words in with a soft stagger.',
          },
          transition: last ? null : carry,
        };
      }),
    };
  },

  async generateAnimation({ approvedStoryboard, renderContract }) {
    if (approvedStoryboard.durationMs !== renderContract.durationMs) throw new Error('Invalid mock render contract');
    return template('mock-animation.html');
  },
};

export function escapeHtml(value) {
  return value.replace(/[&<>"'\r]/g, char => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;', '\r': '&#13;',
  })[char]);
}

export async function storyboardHtml(plan) {
  const seconds = ms => (ms / 1000).toFixed(1);
  const cards = plan.beats.map(({ number, startMs, endMs, copy, layout, motion, transition }) => `
    <article class="beat" data-beat="${number}">
      <div class="frame" style="--bg:${layout.background};--fg:${layout.foreground};--accent:${layout.accent};--anchor:${layout.anchorY * 100}%">
        <div class="frame-copy">${escapeHtml(copy)}</div><div class="accent" aria-hidden="true"></div>
      </div>
      <h2>Beat ${number} <span>${seconds(startMs)}–${seconds(endMs)} s</span></h2>
      <p>${escapeHtml(copy.trim() ? motion.note : 'Hold the accent and move it into position.')}</p>
      ${transition ? `<p class="transition">${escapeHtml(transition.note)}</p>` : ''}
    </article>`).join('\n');
  return (await template('storyboard.html')).replace('<!-- CARDS -->', () => cards);
}

const animationStart = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<!-- HEAD -->
</head>
<body>
<canvas id="c" aria-label="Text Motion animation"></canvas>
<script>
`;
const animationEnd = '\n</script>\n</body>\n</html>';

export function animationCandidate(scene) {
  return `${animationStart}${scene}${animationEnd}\n`;
}

export async function animationHtml(candidate, plan) {
  const source = typeof candidate === 'string' ? candidate.trimEnd() : '';
  const scene = source.startsWith(animationStart) && source.endsWith(animationEnd)
    ? source.slice(animationStart.length, -animationEnd.length) : '';
  if (!scene || /<\/script/i.test(scene) || Buffer.byteLength(source) > 64 * 1024) {
    throw new ServiceError(422, 'invalid_animation', 'The animation did not match the supported HTML format.', true);
  }
  const data = JSON.stringify({ clip: CLIP, beats: plan.beats }).replace(/</g, '\\u003c');
  const runtime = await template('animation-runtime.js');
  const script = `\n(() => {\n'use strict';\nconst project = ${data};\n${scene}\n${runtime}\n})();\n`;
  const scriptHash = createHash('sha256').update(script).digest('base64');
  const policy = `default-src 'none'; script-src 'sha256-${scriptHash}'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none'; worker-src 'none'; object-src 'none'; connect-src 'none'`;
  const head = `<meta http-equiv="Content-Security-Policy" content="${policy}">\n` +
    '<meta name="viewport" content="width=device-width, initial-scale=1">\n<title>Text Motion</title>\n' +
    '<style>html,body{margin:0;height:100%;background:#111218}body{display:grid;place-items:center}canvas{display:block;width:min(100vw,56.25vh);aspect-ratio:9/16;height:auto}</style>';
  return `${animationStart.replace('<!-- HEAD -->', () => head).replace(/<script>\n$/, '<script>')}${script}${animationEnd.slice(1)}\n`;
}
