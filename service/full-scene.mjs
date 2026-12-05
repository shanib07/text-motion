import { ServiceError } from './contract.mjs';

export const sceneOrigin = 'https://motion.invalid';
export const libraryPrefix = '/vendor/three/';
export const sceneCSP = [
  "default-src 'none'", `script-src 'unsafe-inline' ${sceneOrigin}${libraryPrefix}`, "style-src 'unsafe-inline'",
  'img-src data: blob:', 'font-src data:', "connect-src 'none'", "base-uri 'none'", "form-action 'none'",
].join('; ');

export function fullSceneHtml(source, assets, exactCopy) {
  const head = /<head(?:\s[^>]*)?>/i.exec(source);
  if (!head) throw new ServiceError(422, 'invalid_scene_html', 'The HTML scene must include a head element.', true);
  const inputs = JSON.stringify({
    exactCopy: exactCopy ?? null,
    assets: assets.map(({ name, width, height, bytes }) => ({
      name, width, height, url: `data:image/png;base64,${bytes.toString('base64')}`,
    })),
  }).replaceAll('<', '\\u003c');
  const imports = JSON.stringify({ imports: {
    three: `${libraryPrefix}build/three.module.js`,
    'three/addons/': `${libraryPrefix}examples/jsm/`,
  } });
  const offset = head.index + head[0].length;
  return source.slice(0, offset) +
    `\n<meta http-equiv="Content-Security-Policy" content="${sceneCSP}">\n` +
    `<script>window.TEXT_MOTION = ${inputs};</script>\n` +
    `<script type="importmap">${imports}</script>\n` + source.slice(offset);
}
