import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';
import { Projects } from '../projects.mjs';
import { qwenProvider } from '../qwen.mjs';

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
  assert.match(await readFile(store.artifact(projectId, revisionId, buildId, 'animation.html'), 'utf8'), /RoundedBoxGeometry/);
});
