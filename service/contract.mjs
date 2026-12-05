import { createHash } from 'node:crypto';

export const STYLE = 'clean_typography';
export const CLIP = Object.freeze({ width: 1080, height: 1920, durationMs: 10000, fps: 30 });
export const SHA256 = /^[0-9a-f]{64}$/;
export const ID = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const hexColor = /^#[0-9a-f]{6}$/i;
const graphemes = new Intl.Segmenter(undefined, { granularity: 'grapheme' });

export class ServiceError extends Error {
  constructor(status, code, message, retryable = false) {
    super(message);
    this.status = status;
    this.code = code;
    this.retryable = retryable;
  }
}

export function sha256(bytes) {
  return createHash('sha256').update(bytes).digest('hex');
}

export function validateInputs({ brief, exactCopy, style = 'auto' }) {
  if (typeof brief !== 'string' || !brief.trim() || brief.length > 4000) {
    throw new ServiceError(400, 'invalid_brief', 'Enter a brief of up to 4,000 characters.');
  }
  if (style !== STYLE && style !== 'auto') {
    throw new ServiceError(400, 'invalid_style', 'Use automatic motion or Clean Typography.');
  }
  if (exactCopy !== undefined && (typeof exactCopy !== 'string' || !exactCopy.isWellFormed() ||
      exactCopy.length > 2000 || (exactCopy.length > 0 && !exactCopy.trim()))) {
    throw new ServiceError(400, 'invalid_copy', 'Enter up to 2,000 characters of on-screen text, or leave it empty.');
  }
  return { brief, exactCopy: exactCopy || undefined, style };
}

export function resolveShotPlan(plan, exactCopy) {
  const invalid = () => new ServiceError(422, 'invalid_plan', 'The shot plan is invalid. Try generating the storyboard again.', true);
  if (!Array.isArray(plan?.beats) || plan.beats.length !== 5) throw invalid();

  const source = exactCopy === undefined ? null : Buffer.from(exactCopy);
  const boundaries = new Set([0]);
  let byteLength = 0;
  for (const { segment } of graphemes.segment(exactCopy ?? '')) {
    byteLength += Buffer.byteLength(segment);
    boundaries.add(byteLength);
  }

  let beatStart = 0;
  let copyStart = 0;
  const beats = plan.beats.map((beat, index) => {
    const last = index === 4;
    const { layout, motion, transition } = beat;
    if (beat.number !== index + 1 || beat.startMs !== beatStart || !Number.isInteger(beat.endMs) ||
        beat.endMs > CLIP.durationMs || beat.endMs - beatStart < (last ? 2150 : 1450) ||
        !Number.isInteger(beat.stillAtMs) || beat.stillAtMs < beatStart + 650 || beat.stillAtMs >= beat.endMs ||
        !layout || !Number.isFinite(layout.anchorY) || layout.anchorY < 0.35 || layout.anchorY > 0.55 ||
        ![layout.background, layout.foreground, layout.accent].every(color => hexColor.test(color)) ||
        motion?.kind !== 'word_rise' || typeof motion.note !== 'string' ||
        (last ? transition !== null : transition?.kind !== 'carry' || transition.durationMs !== 350 ||
          typeof transition.note !== 'string')) {
      throw invalid();
    }
    beatStart = beat.endMs;

    if (!source) {
      if (typeof beat.copy !== 'string' || !beat.copy.isWellFormed()) throw invalid();
      return { ...beat };
    }
    const range = beat.copyRange;
    if (range?.start !== copyStart || !boundaries.has(range.end) || range.end < copyStart) throw invalid();
    const copy = source.subarray(copyStart, range.end).toString('utf8');
    copyStart = range.end;
    return { ...beat, copy };
  });

  if (beatStart !== CLIP.durationMs || (source && copyStart !== source.length)) throw invalid();
  return { style: STYLE, durationMs: CLIP.durationMs, beats };
}
