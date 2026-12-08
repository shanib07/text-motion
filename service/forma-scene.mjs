import { Worker } from 'node:worker_threads';
import { ServiceError } from './contract.mjs';

const explicitForma = /\bforma\b/i;
const modelCue = /\b(?:3d|mesh(?:es)?|geometry|cad|turntable|enclosure|housing)\b/i;
const shapeDetail = /\b(?:booleans?|recess(?:ed|es)?|cutouts?|through[- ]holes?|hollow|shells?|vent slots?|threads?|machin(?:ed|ing)|interlocking parts?)\b/i;
const scripts = /<!--[\s\S]*?-->|<script(?=\s|>)((?:"[^"]*"|'[^']*'|[^'"<>])*)>([\s\S]*?)<\/script\s*>/gi;
const attributes = /([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;

export function requestsForma(brief) {
  return explicitForma.test(brief) || (modelCue.test(brief) && shapeDetail.test(brief));
}

function modelingError(message) {
  return new ServiceError(422, 'invalid_forma', message, true);
}

export function extractFormaProgram(source, brief) {
  const programs = [];
  const html = source.replace(scripts, (element, opening, body) => {
    if (!opening) return element;
    const values = new Map();
    for (const [, name, doubleQuoted, singleQuoted, unquoted] of opening.matchAll(attributes)) {
      const key = name.toLowerCase();
      if (!values.has(key)) values.set(key, doubleQuoted ?? singleQuoted ?? unquoted ?? '');
    }
    if (values.get('id') !== 'text-motion-forma' || values.get('type')?.toLowerCase() !== 'text/plain') {
      return element;
    }
    programs.push(body.trim());
    return '';
  });
  if (!programs.length || !requestsForma(brief)) return { html };
  if (programs.length > 1) throw modelingError('The returned HTML contains more than one Forma program block.');
  const [program] = programs;
  if (!program || Buffer.byteLength(program) > 16 * 1024) throw modelingError('Use a nonempty Forma program of at most 16 KiB.');
  return { html, program };
}

export async function embedFormaModel(program) {
  const worker = new Worker(new URL('./forma-worker.mjs', import.meta.url), {
    workerData: program, env: {}, execArgv: [],
  });
  let timer;
  try {
    const glb = await new Promise((resolve, reject) => {
      timer = setTimeout(() => reject(modelingError('Forma took too long. Simplify the mesh.')), 10000);
      worker.once('message', result => {
        if (result.error) reject(modelingError(`Forma could not export the mesh. ${result.error}`));
        else resolve(result.glb);
      });
      worker.once('error', () => reject(modelingError('The Forma worker could not run.')));
      worker.once('exit', () => reject(modelingError('The Forma worker exited before exporting a mesh.')));
    });
    return Buffer.from(glb).toString('base64');
  } finally {
    clearTimeout(timer);
    await worker.terminate();
  }
}
