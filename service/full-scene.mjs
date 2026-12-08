import { readFileSync } from 'node:fs';
import { ServiceError } from './contract.mjs';

export const sceneOrigin = 'https://motion.invalid';
export const libraryPrefix = '/vendor/three/';
export const sceneCSP = [
  "default-src 'none'", `script-src 'unsafe-inline' data: ${sceneOrigin}${libraryPrefix}`, "style-src 'unsafe-inline'",
  'img-src data: blob:', 'font-src data:', "connect-src 'none'", "base-uri 'none'", "form-action 'none'",
].join('; ');

const embeddedModules = {
  three: './node_modules/three/build/three.module.min.js',
  'three/addons/geometries/RoundedBoxGeometry.js': './node_modules/three/examples/jsm/geometries/RoundedBoxGeometry.js',
  'three/addons/environments/RoomEnvironment.js': './node_modules/three/examples/jsm/environments/RoomEnvironment.js',
  'three/addons/loaders/GLTFLoader.js': './node_modules/three/examples/jsm/loaders/GLTFLoader.js',
  'three/addons/utils/BufferGeometryUtils.js': './node_modules/three/examples/jsm/utils/BufferGeometryUtils.js',
  'text-motion/forma-model': './forma-model.js',
};
let offlineImportMap;

function embeddedThreeImportMap() {
  offlineImportMap ??= Object.fromEntries(Object.entries(embeddedModules).map(([specifier, filename]) => {
    const module = readFileSync(new URL(filename, import.meta.url), 'utf8')
      .replace("'../utils/BufferGeometryUtils.js'", "'three/addons/utils/BufferGeometryUtils.js'");
    return [specifier, `data:text/javascript;base64,${Buffer.from(module).toString('base64')}`];
  }));
  return offlineImportMap;
}

export function fullSceneHtml(source, assets, exactCopy, modelGLB) {
  const head = /<head(?:\s[^>]*)?>/i.exec(source);
  if (!head) throw new ServiceError(422, 'invalid_scene_html', 'The HTML scene must include a head element.', true);
  const inputs = JSON.stringify({
    exactCopy: exactCopy ?? null,
    assets: assets.map(({ name, width, height, bytes }) => ({
      name, width, height, url: `data:image/png;base64,${bytes.toString('base64')}`,
    })),
    modelGLB,
  }).replaceAll('<', '\\u003c');
  const imports = JSON.stringify({ imports: modelGLB ? embeddedThreeImportMap() : {
    three: `${libraryPrefix}build/three.module.js`,
    'three/addons/': `${libraryPrefix}examples/jsm/`,
  } });
  const offset = head.index + head[0].length;
  const license = modelGLB ? readFileSync(new URL('./node_modules/three/LICENSE', import.meta.url), 'utf8') : '';
  const tail = modelGLB
    ? source.slice(offset).replace(/<script\b[^>]*\btype\s*=\s*(?:"importmap"|'importmap'|importmap)[^>]*>[\s\S]*?<\/script\s*>/gi, '')
    : source.slice(offset);
  return source.slice(0, offset) +
    `\n<meta http-equiv="Content-Security-Policy" content="${sceneCSP}">\n` +
    (license ? `<!-- ${license} -->\n` : '') +
    `<script>window.TEXT_MOTION = ${inputs};</script>\n` +
    `<script type="importmap">${imports}</script>\n` + tail;
}
