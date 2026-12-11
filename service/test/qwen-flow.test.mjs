import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';
import { Projects } from '../projects.mjs';
import { qwenProvider } from '../qwen.mjs';
import { buildFormaGlb } from '../forma-engine.mjs';
import { extractFormaProgram } from '../forma-scene.mjs';
import { formaScene } from './fixtures/forma-scene.mjs';

const scene = `<!DOCTYPE html><html><head><title>Orbit</title></head><body>
<canvas id="c" width="1080" height="1920"></canvas>
<script type="module">
import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
const canvas = document.getElementById('c');
const renderer = new THREE.WebGLRenderer({ canvas, preserveDrawingBuffer: true });
renderer.setSize(canvas.width, canvas.height, false);
const scene = new THREE.Scene();
scene.background = new THREE.Color('#101028');
const camera = new THREE.PerspectiveCamera(35, canvas.width / canvas.height, 0.1, 10);
camera.position.z = 4;
const box = new THREE.Mesh(new RoundedBoxGeometry(1, 1, 1, 3, 0.15),
  new THREE.MeshNormalMaterial());
scene.add(box);
window.TOTAL = 1;
window.FPS = 24;
window.renderAt = seconds => {
  box.rotation.set(0.6, seconds * Math.PI, 0.4);
  renderer.render(scene, camera);
};
window.ready = Promise.resolve();
</script></body></html>`;

async function finish(store, receipt) {
  const deadline = Date.now() + 80000;
  while (Date.now() < deadline) {
    const job = store.job(receipt.projectId, receipt.jobId);
    if (['succeeded', 'failed'].includes(job.status)) {
      assert.equal(job.status, 'succeeded', JSON.stringify(job.error));
      return job.result;
    }
    await delay(100);
  }
  assert.fail(`Timed out waiting for ${receipt.jobId}`);
}

const replay = () => ({ key: randomUUID(), fingerprint: randomUUID() });

test('Forma accepts reordered script attributes and ignores commented examples', () => {
  const comment = '<!-- <script id="text-motion-forma" type="text/plain">example</script> -->';
  const script = '<SCRIPT TYPE=\'text/plain\' data-note=">" ID=text-motion-forma>body = box(2, 1, 1)</SCRIPT>';
  assert.deepEqual(extractFormaProgram(comment + script, 'Use Forma.'), {
    html: comment, program: 'body = box(2, 1, 1)',
  });
  assert.throws(() => extractFormaProgram(script + script, 'Use Forma.'), /more than one Forma/);
});

test('Forma accepts bare bevel widths and preserves quoted arguments', async () => {
  const wasm = await readFile(new URL('../node_modules/forma-3d/wasm/forma.wasm', import.meta.url));
  const source = 'caseBody = box(2, 1.4, 0.4) | bevel("all", 0.06) | mat("body | bevel(0.26)", color=(1,1,1))';
  const shorthand = source.replace('bevel("all", 0.06)', 'bevel(0.06)');
  const expected = await buildFormaGlb(source, wasm);
  assert.deepEqual(await buildFormaGlb(shorthand, wasm), expected);
});

test('Forma repairs the reported metalness keyword inside the material call', async () => {
  const wasm = await readFile(new URL('../node_modules/forma-3d/wasm/forma.wasm', import.meta.url));
  const program = `part = box(2.0, 1.05, 3.0)
  | bevel("all", 0.17)
  | cut(box(1.62, 0.70, 3.6))
  | mat("metalness=label", color=[0.86, 0.90, 0.95], roughness=0.05, metalness=0.0)`;
  const corrected = program.replace('metalness=0.0', 'metallic=0.0');
  assert.deepEqual(await buildFormaGlb(program, wasm), await buildFormaGlb(corrected, wasm));
});

test('Qwen includes the Forma guide only for requests with complex 3D cues or an explicit Forma mention', async () => {
  const prompts = [];
  const qwen = qwenProvider({ apiKey: 'sk-qwen-test', workspace: 'test-workspace', send: async (_url, options) => {
    const body = JSON.parse(options.body);
    assert.equal(Object.hasOwn(body, 'thinking_budget'), false);
    assert.equal(Object.hasOwn(body, 'max_completion_tokens'), false);
    prompts.push(body.messages[0].content);
    return Response.json({ choices: [{ finish_reason: 'stop', message: { content: scene } }] });
  } });
  const complex = { brief: 'A 3D turntable of a housing with recessed buttons and vent slots.', assets: [] };
  await qwen(complex);
  await qwen({ ...complex, previousHtml: scene, diagnostics: 'Fix frame dimensions.' });
  await qwen({ brief: 'A bright 3D orbit around a rounded cube.', assets: [] });
  await qwen({ brief: 'Reveal the title through graphic cutouts.', assets: [] });
  await qwen({ brief: 'Make a product shot using Forma.', assets: [] });
  assert.deepEqual(prompts.map(prompt => prompt.includes('# Procedural 3D geometry with Forma')), [true, true, false, false, true]);
  assert.match(prompts[0], /text-motion\/forma-model/);
  assert.match(prompts[0], /Always spell it `metallic` in Forma/);
  assert.match(prompts[0], /finite stop offsets in \[0,1\]/);
  assert.doesNotMatch(prompts[0], /wait for them to approve|templates\/template-3d/);
  assert.doesNotMatch(prompts[0], /lamp shade|charging case|earbuds/i);
  assert.match(prompts[3], /Use 2D layers for typography/);
});

test('a Qwen HTML scene repairs in the background and exports as an MP4 without approval', { timeout: 90000 }, async t => {
  const root = await mkdtemp(join(tmpdir(), 'text-motion-qwen-test-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const requests = [];
  const qwen = qwenProvider({ apiKey: 'sk-qwen-test', workspace: 'test-workspace', send: async (url, options) => {
    assert.equal(url, 'https://test-workspace.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1/chat/completions');
    const body = JSON.parse(options.body);
    assert.equal(body.model, 'qwen4-max');
    assert.equal(body.enable_thinking, true);
    requests.push(JSON.parse(body.messages[1].content[0].text));
    const html = requests.length === 1 ? scene.replace('window.TOTAL = 1', 'window.TOTAL = 0') : scene;
    return Response.json({ choices: [{ finish_reason: 'stop', message: { content: '\`\`\`html\n' + html + '\n\`\`\`' } }] });
  } });
  const store = new Projects(root, { mode: 'qwen', qwen });
  const receipt = store.create({ brief: 'A one-second orbit around a rounded cube.' }, replay()).body;
  await finish(store, receipt);
  assert.equal(requests.length, 2);
  assert.match(requests[1].diagnostics, /1080×1920/);
  assert.match(requests[1].previousHtml, /window.TOTAL = 0/);
  const { projectId, revisionId, buildId } = receipt;
  const exportJob = store.export(projectId, revisionId, buildId, replay()).body;
  const exported = await finish(store, exportJob);
  assert.deepEqual(exported.format, {
    width: 1080, height: 1920, codec: 'h264', pixelFormat: 'yuv420p', fps: 24, frames: 24, seconds: 1,
  });
  const current = store.snapshot(projectId);
  assert.equal(current.state, 'export_ready');
  assert.equal(current.approval, undefined);
  assert.equal(current.links.storyboard, undefined);
  assert.ok(current.links.mp4);
  const html = await readFile(store.artifact(projectId, revisionId, buildId, 'animation.html'), 'utf8');
  assert.match(html, /RoundedBoxGeometry/);
  assert.doesNotMatch(html, /modelGLB/);
  assert.doesNotMatch(html, /text-motion\/forma-model/);
});

test('a complex Qwen scene repairs an invalid Forma program, embeds the real GLB and exports the animation', { timeout: 90000 }, async t => {
  const root = await mkdtemp(join(tmpdir(), 'text-motion-forma-test-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const requests = [];
  const qwen = qwenProvider({ apiKey: 'sk-qwen-test', workspace: 'test-workspace', send: async (_url, options) => {
    const { messages } = JSON.parse(options.body);
    assert.match(messages[0].content, /# Procedural 3D geometry with Forma/);
    const input = JSON.parse(messages[1].content[0].text);
    requests.push(input);
    const content = input.diagnostics ? formaScene() : formaScene({ program: 'flange = invalid_operator()' });
    return Response.json({ choices: [{ finish_reason: 'stop', message: { content } }] });
  } });
  const store = new Projects(root, { mode: 'qwen', qwen });
  const receipt = store.create({ brief: 'Animate a 3D machined flange with a through-hole.' }, replay()).body;
  await finish(store, receipt);
  assert.equal(requests.length, 2);
  assert.match(requests[1].diagnostics, /Forma could not export the mesh/);
  assert.match(requests[1].previousHtml, /invalid_operator/);

  const { projectId, revisionId, buildId } = receipt;
  const html = await readFile(store.artifact(projectId, revisionId, buildId, 'animation.html'), 'utf8');
  assert.doesNotMatch(html, /id="text-motion-forma"/);
  const match = /"modelGLB":"([^"]+)"/.exec(html);
  assert.ok(match, 'The stored HTML contains the GLB bytes.');
  const glb = Buffer.from(match[1], 'base64');
  assert.equal(glb.subarray(0, 4).toString(), 'glTF');
  assert.equal(glb.readUInt32LE(8), glb.length);
  assert.match(html, /"three\/addons\/loaders\/GLTFLoader.js":"data:text\/javascript;base64,/);
  assert.match(html, /"text-motion\/forma-model":"data:text\/javascript;base64,/);

  const exported = await finish(store, store.export(projectId, revisionId, buildId, replay()).body);
  assert.equal(exported.format.frames, 24);
  assert.equal(requests.length, 2, 'Video export reuses the embedded GLB.');
});
