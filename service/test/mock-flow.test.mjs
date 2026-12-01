import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { mkdir, mkdtemp, readFile, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { setTimeout as wait } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import test from 'node:test';
import { sha256 } from '../contract.mjs';
import { brief, exactCopy, revisionNotes, style } from './fixtures.mjs';

const exec = promisify(execFile);
const serverFile = fileURLToPath(new URL('../server.mjs', import.meta.url));

test('mock storyboard revision, approval, animation, and verified MP4 without API keys', { timeout: 420000 }, async t => {
  const retained = process.env.MOTION_TEST_DATA_DIR;
  const data = retained ? resolve(retained) : await mkdtemp(join(tmpdir(), 'text-motion-test-'));
  if (retained) await mkdir(data, { recursive: true });
  const env = { ...process.env, PORT: '0', MOTION_PROVIDER: 'mock', MOTION_DATA_DIR: data };
  delete env.OPENAI_API_KEY;
  delete env.ANTHROPIC_API_KEY;
  const child = spawn(process.execPath, [serverFile], { env, stdio: ['ignore', 'pipe', 'pipe'] });
  const closed = once(child, 'close');
  let diagnostic = '';
  child.stderr.on('data', bytes => { diagnostic += bytes; });
  t.after(async () => {
    child.kill();
    await closed;
    if (!retained) await rm(data, { recursive: true, force: true });
    if (diagnostic) t.diagnostic(diagnostic.trim());
  });
  const base = await Promise.race([
    once(child.stdout, 'data').then(([line]) => line.toString().match(/http:\/\/127\.0\.0\.1:\d+/)?.[0]),
    closed.then(() => assert.fail(`Service could not start. ${diagnostic}`)),
    wait(10000, null, { ref: false }).then(() => assert.fail(`Service did not start. ${diagnostic}`)),
  ]);
  assert.ok(base);

  async function get(path, status = 200) {
    const response = await fetch(base + path, { signal: AbortSignal.timeout(5000) });
    assert.equal(response.status, status, `${path} ${response.status === status ? '' : await response.clone().text()}`);
    return response;
  }

  async function post(path, body, status = 202, key = randomUUID()) {
    const response = await fetch(base + path, {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': key },
      body: JSON.stringify(body), signal: AbortSignal.timeout(5000),
    });
    const json = await response.json();
    assert.equal(response.status, status, JSON.stringify(json));
    return json;
  }

  async function completed(projectUrl, ticket, timeoutMs = 40000) {
    const until = Date.now() + timeoutMs;
    while (Date.now() < until) {
      const job = await (await get(`${projectUrl}/jobs/${ticket.jobId}`)).json();
      if (job.status === 'succeeded') return job;
      if (job.status === 'failed') assert.fail(JSON.stringify(job));
      await wait(150);
    }
    assert.fail(`Timed out waiting for ${ticket.jobId}. ${diagnostic}`);
  }

  const createKey = randomUUID();
  const inputs = { brief, style, exactCopy };
  const create = await post('/projects', inputs, 202, createKey);
  assert.deepEqual(await post('/projects', inputs, 202, createKey), create);
  const projectUrl = `/projects/${create.projectId}`;
  const projectDir = join(data, create.projectId);
  const revisionId = create.revisionId;
  const original = await completed(projectUrl, create);
  const originalBytes = Buffer.from(await (await get(original.result.links.storyboard)).arrayBuffer());
  assert.equal(sha256(originalBytes), original.result.storyboardSha256);
  assert.equal([...originalBytes.toString().matchAll(/<article class="beat"/g)].length, 5);
  assert.match(originalBytes.toString(), /7\.5–10\.0 s/);
  assert.match(originalBytes.toString(), /More {2}focus\./);
  let snapshot = await (await get(projectUrl)).json();
  assert.equal(snapshot.mode, 'mock');
  assert.equal(snapshot.state, 'awaiting_approval');
  assert.equal(snapshot.links.animation, undefined);
  assert.equal(snapshot.approval, undefined);
  const unexpectedBuild = randomUUID();
  const unexpectedUrl = `${projectUrl}/revisions/${revisionId}/builds/${unexpectedBuild}`;
  await get(`${unexpectedUrl}/animation.html`, 404);
  await post(`${unexpectedUrl}/export`, {}, 409);
  assert.deepEqual((await readdir(join(projectDir, 'revisions', revisionId))).sort(), ['shot-plan.json', 'storyboard.html']);

  const revised = await post(`${projectUrl}/revisions`, { baseRevisionId: revisionId, notes: revisionNotes });
  assert.notEqual(revised.revisionId, revisionId);
  const board = await completed(projectUrl, revised);
  const revisionUrl = `${projectUrl}/revisions/${revised.revisionId}`;
  const boardBytes = Buffer.from(await (await get(board.result.links.storyboard)).arrayBuffer());
  const storyboardSha256 = sha256(boardBytes);
  assert.match(boardBytes.toString(), /7\.0–10\.0 s/);
  assert.notEqual(storyboardSha256, sha256(originalBytes));
  assert.deepEqual(Buffer.from(await (await get(original.result.links.storyboard)).arrayBuffer()), originalBytes);
  await post(`${projectUrl}/revisions/${revisionId}/builds`, { storyboardSha256: sha256(originalBytes) }, 409);
  await post(`${revisionUrl}/builds`, { storyboardSha256: sha256(originalBytes) }, 409);

  const plan = JSON.parse(await readFile(join(projectDir, 'revisions', revised.revisionId, 'shot-plan.json')));
  assert.equal(plan.beats.map(beat => beat.copy).join(''), exactCopy);
  assert.equal(plan.beats[4].startMs, 7000);
  const approval = await post(`${revisionUrl}/builds`, { storyboardSha256 });
  const projectFile = join(projectDir, 'project.json');
  const approvedProject = JSON.parse(await readFile(projectFile));
  assert.equal(approvedProject.approvals[revised.revisionId].storyboardSha256, storyboardSha256);
  assert.equal(approvedProject.approvals[revisionId], undefined);
  const validated = await completed(projectUrl, approval);
  const buildUrl = `${revisionUrl}/builds/${approval.buildId}`;
  const animation = Buffer.from(await (await get(validated.result.links.animation)).arrayBuffer());
  assert.equal(sha256(animation), validated.result.animationSha256);
  assert.match(animation.toString(), /More {2}focus\./);
  await get(`${buildUrl}/output.mp4`, 404);

  const start = performance.now();
  const exportTicket = await post(`${buildUrl}/export`, {});
  const exported = await completed(projectUrl, exportTicket, 310000);
  const seconds = ((performance.now() - start) / 1000).toFixed(1);
  const format = { width: 1080, height: 1920, codec: 'h264', pixelFormat: 'yuv420p', fps: 30, frames: 300, seconds: 10 };
  assert.deepEqual(exported.result.format, format);
  assert.equal(exported.result.animationSha256, sha256(animation));
  const output = join(projectDir, 'revisions', revised.revisionId, 'builds', approval.buildId, 'output.mp4');
  const download = await get(exported.result.links.mp4);
  assert.equal(download.headers.get('Content-Type'), 'video/mp4');
  const downloadedBytes = Buffer.from(await download.arrayBuffer());
  assert.ok(downloadedBytes.length > 0);
  assert.deepEqual(downloadedBytes, await readFile(output));
  const { stdout } = await exec('ffprobe', ['-v', 'error', '-count_frames', '-show_streams', '-show_format', '-of', 'json', output]);
  const probe = JSON.parse(stdout);
  assert.equal(probe.streams.length, 1);
  const [video] = probe.streams;
  assert.deepEqual([video.codec_type, video.codec_name, video.pix_fmt, video.width, video.height, video.avg_frame_rate,
    Number(video.nb_read_frames), Number(probe.format.duration)], ['video', 'h264', 'yuv420p', 1080, 1920, '30/1', 300, 10]);
  await exec('ffmpeg', ['-v', 'error', '-xerror', '-i', output, '-f', 'null', '-']);
  assert.equal((await post(`${buildUrl}/export`, {}, 200)).jobId, exportTicket.jobId);
  snapshot = await (await get(projectUrl)).json();
  assert.equal(snapshot.state, 'export_ready');
  assert.equal(snapshot.links.mp4, exported.result.links.mp4);
  assert.equal(snapshot.approval.revisionId, revised.revisionId);
  assert.equal(snapshot.animationSha256, sha256(animation));
  t.diagnostic(`Export job completed in ${seconds} seconds. MP4 size ${downloadedBytes.length} bytes.`);
  if (retained) t.diagnostic(`Verified MP4 ${output}`);
});
