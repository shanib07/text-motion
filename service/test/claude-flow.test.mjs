import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdir, mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as wait } from 'node:timers/promises';
import test from 'node:test';
import { CLAUDE_MODEL, claudeProvider, opusTokensProvider } from '../claude.mjs';
import { ServiceError, sha256 } from '../contract.mjs';
import { Projects } from '../projects.mjs';
import { mockProvider } from '../provider.mjs';
import { validateMotionFunction, validateSceneCode } from '../scene-code.mjs';
import { brief, exactCopy, revisionNotes, style } from './fixtures.mjs';

const fakeKey = 'sk-ant-local-test-fixture';
const safeScene = `function accentAt(beat, elapsed, incoming, anchorY, previousAnchorY) {
  const travel = 1 - (1 - incoming) ** 3;
  const swell = Math.sin(Math.PI * incoming);
  const y = previousAnchorY + (anchorY - previousAnchorY) * travel + 0.14;
  return { x: 0.5, y, width: 0.10 + beat * 0.004 + swell * 0.92, height: 0.006 + swell * 1.35, radius: 0.01 };
}`;
const response = value => Response.json({ stop_reason: 'end_turn', content: [{ type: 'text', text: JSON.stringify(value) }] });
const replay = () => ({ key: randomUUID(), fingerprint: randomUUID() });

async function finish(store, ticket) {
  const deadline = Date.now() + 90000;
  while (Date.now() < deadline) {
    const job = store.job(ticket.projectId, ticket.jobId);
    if (job.status === 'succeeded' || job.status === 'failed') return job;
    await wait(100);
  }
  assert.fail(`Job ${ticket.jobId} did not finish`);
}

test('Claude adapter validates the key and returns safe authentication errors', async () => {
  assert.throws(() => claudeProvider(), { code: 'claude_key_missing' });
  const adapter = claudeProvider({ apiKey: fakeKey, send: async (url, options) => {
    assert.equal(url, `https://api.anthropic.com/v1/models/${CLAUDE_MODEL}`);
    assert.equal(options.method, 'GET');
    assert.equal(options.redirect, 'error');
    assert.equal(options.headers.Authorization, `Bearer ${fakeKey}`);
    assert.equal(options.headers['anthropic-version'], '2026-10-21');
    return Response.json({ error: { message: fakeKey } }, { status: 401 });
  } });
  await assert.rejects(() => adapter.checkAccess(), error => error.code === 'claude_auth' && !error.message.includes(fakeKey));
});

test('OpusTokens uses its own bearer token and pinned Messages endpoint', async () => {
  const token = 'sk-local-gateway-fixture';
  const requests = [];
  assert.throws(() => opusTokensProvider(), { code: 'opustokens_key_missing' });
  assert.throws(() => opusTokensProvider({ token: fakeKey }), { code: 'opustokens_key_missing' });
  const adapter = opusTokensProvider({ token, send: async (url, options) => {
    requests.push(url);
    assert.equal(options.headers.Authorization, `Bearer ${token}`);
    assert.equal(options.headers['anthropic-version'], '2023-06-01');
    assert.equal(options.redirect, 'error');
    if (options.method === 'GET') return Response.json({ data: [{ id: CLAUDE_MODEL }] });
    const request = JSON.parse(options.body);
    assert.equal(request.model, CLAUDE_MODEL);
    assert.equal(request.stream, true);
    assert.match(request.system, /Return only a JSON object conforming/);
    const answer = '```json\n' + JSON.stringify({ scene: safeScene }) + '\n```';
    const events = [
      { type: 'content_block_start', content_block: { type: 'text', text: '' } },
      { type: 'content_block_delta', delta: { type: 'text_delta', text: answer.slice(0, 30) } },
      { type: 'content_block_delta', delta: { type: 'text_delta', text: answer.slice(30) } },
      { type: 'message_delta', delta: { stop_reason: 'end_turn' } },
      { type: 'message_stop' },
    ];
    return new Response(events.map(event => `data: ${JSON.stringify(event)}\n\n`).join(''), {
      headers: { 'Content-Type': 'text/event-stream' },
    });
  } });
  await adapter.checkAccess();
  const html = await adapter.generateAnimation({ approvedStoryboard: { durationMs: 10000 }, renderContract: { durationMs: 10000 } });
  assert.match(html, /function accentAt/);
  assert.ok(!html.includes(token));
  assert.deepEqual(requests, ['https://api-router.opustokens.workers.dev/v1/models', 'https://api-router.opustokens.workers.dev/v1/messages?beta=true']);
});

test('automatic motion picks supported gateway models and shares discovery', async () => {
  let discoveries = 0;
  const requestModels = [];
  const adapter = opusTokensProvider({ token: 'sk-local-route-fixture', send: async (_url, options) => {
    if (options.method === 'GET') {
      discoveries++;
      return Response.json({ data: [
        { id: CLAUDE_MODEL }, { id: 'claude-sonnet-5' }, { id: 'claude-haiku-5-5' }, { id: 'claude-haiku-4-5-20251001' },
      ] });
    }
    const request = JSON.parse(options.body);
    requestModels.push(request.model);
    return response({ style: 'kinetic' });
  } });
  const [first, second] = await Promise.all([adapter.motionModels(), adapter.motionModels()]);
  assert.deepEqual(first, {
    direction: 'claude-haiku-4-5-20251001',
    storyboard: 'claude-sonnet-5',
    choreography: CLAUDE_MODEL,
    review: 'claude-sonnet-5',
  });
  assert.deepEqual(second, first);
  await adapter.checkAccess();
  await adapter.chooseMotion({ brief, assets: [] });
  assert.deepEqual(requestModels, ['claude-haiku-4-5-20251001']);
  assert.equal(discoveries, 1);
});

test('OpusTokens surfaces a retryable error when the message contains a gateway rate limit', async () => {
  const adapter = opusTokensProvider({ token: 'sk-local-gateway-fixture', send: async () => {
    const events = [
      { type: 'content_block_delta', delta: { type: 'text_delta', text: '429 重试\u200d\u2060' } },
      { type: 'message_delta', delta: { stop_reason: 'end_turn' } },
      { type: 'message_stop' },
    ];
    return new Response(events.map(event => `data: ${JSON.stringify(event)}\n\n`).join(''), {
      headers: { 'Content-Type': 'text/event-stream' },
    });
  } });
  await assert.rejects(() => adapter.generateStoryboard({ brief, style }), { code: 'claude_rate_limit', retryable: true });
});

test('scene code accepts numeric drawing logic and rejects browser access', () => {
  assert.equal(validateSceneCode(safeScene), safeScene);
  for (const generated of [
    safeScene.replace('x: 0.5', 'x: window.innerWidth'),
    safeScene.replace('x: 0.5', 'x: Math["abs"](0.5)'),
    safeScene.replace('x: 0.5', 'x: Math.constructor("return 1")()'),
    `${safeScene}\nfetch("https://example.invalid");`,
  ]) assert.throws(() => validateSceneCode(generated), { code: 'invalid_scene' });
});

test('authored motion is restricted to deterministic numeric functions', () => {
  const program = 'function deform(t,u,x,y) { const wave = Math.sin(u + t + x); return { y: wave * .2 }; }';
  assert.equal(validateMotionFunction(program, 'deform'), program);
  for (const invalid of [
    'function motion(t) { return { x: document.body }; }',
    'function motion(t) { return { [t]: .2 }; }',
    'function motion(t) { return { __proto__: .4 }; }',
    'function motion(t) { while (true) {} return { x: t }; }',
    'function motion(t) { return { x: Math.random() }; }',
  ]) assert.throws(() => validateMotionFunction(invalid, 'motion'), { code: 'invalid_motion_plan' });
});

test('a declined build exports the approved storyboard with local motion', { timeout: 90000 }, async t => {
  const directory = await mkdtemp(join(tmpdir(), 'text-motion-local-recovery-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  let providerCalls = 0;
  const store = new Projects(directory, { mode: 'opustokens', claude: {
    generateStoryboard: mockProvider.generateStoryboard,
    async generateAnimation() {
      providerCalls++;
      throw new ServiceError(422, 'claude_declined', 'Fixture refusal');
    },
  } });

  const draft = store.create({ brief, exactCopy, style }, replay()).body;
  const { projectId, revisionId } = draft;
  assert.equal((await finish(store, draft)).status, 'succeeded');
  assert.equal(providerCalls, 0);
  const before = store.snapshot(projectId);
  const build = store.build(projectId, revisionId, { storyboardSha256: before.storyboardSha256 }, replay()).body;
  const animation = await finish(store, build);
  assert.equal(animation.status, 'succeeded', JSON.stringify(animation));
  assert.equal(animation.result.motionSource, 'local');
  assert.equal(providerCalls, 1);
  const after = store.snapshot(projectId);
  assert.equal(after.currentRevisionId, revisionId);
  assert.equal(after.approval.storyboardSha256, before.storyboardSha256);
  assert.equal(after.motionSource, 'local');
  const source = await readFile(store.artifact(projectId, revisionId, build.buildId, 'animation.html'));
  assert.equal(after.animationSha256, sha256(source));
  const exportJob = store.export(projectId, revisionId, build.buildId, replay()).body;
  const exported = await finish(store, exportJob);
  assert.equal(exported.status, 'succeeded', JSON.stringify(exported));
  assert.equal(exported.result.animationSha256, sha256(source));
  assert.deepEqual(exported.result.format, { width: 1080, height: 1920, codec: 'h264', pixelFormat: 'yuv420p', fps: 30, frames: 300, seconds: 10 });
});

test('Claude fixture revises, approves, repairs once and exports through the real worker', { timeout: 220000 }, async t => {
  const directory = await mkdtemp(join(tmpdir(), 'text-motion-claude-test-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const calls = [];
  let projectId;
  let sceneRequests = 0;
  const provider = claudeProvider({ apiKey: fakeKey, send: async (url, { body, headers }) => {
    assert.equal(url, 'https://api.anthropic.com/v1/messages');
    assert.equal(headers.Authorization, `Bearer ${fakeKey}`);
    const request = JSON.parse(body);
    assert.equal(request.model, CLAUDE_MODEL);
    assert.equal(request.output_config.format.type, 'json_schema');
    const input = JSON.parse(request.messages[0].content);
    calls.push(input);
    if (input.approvedStoryboard) {
      sceneRequests++;
      const record = JSON.parse(await readFile(join(directory, projectId, 'project.json')));
      assert.ok(record.approvals[record.currentRevisionId]);
      // First candidate compiles but fails numerical validation in Chrome.
      const scene = sceneRequests === 1 ? safeScene.replace(/height: 0\.006 \+ swell \* 1\.35/, 'height: 0')
        : sceneRequests === 2 ? safeScene : safeScene.replace('x: 0.5', 'x: window.innerWidth');
      return response({ scene });
    }
    assert.equal(input.exactCopyBeats.join(''), exactCopy);
    const times = [1500, 3500, 5500, input.revisionNotes ? 7000 : 7500, 10000];
    return response({ beats: times.map((endMs, index) => ({
      endMs, copy: 'Ignored when exact copy is provided', anchorY: 0.50,
      background: index % 2 ? '#28397a' : '#161722', foreground: '#ffffff', accent: '#d0f299',
      motionNote: 'Reveal the text.', transitionNote: index === 4 ? '' : 'Carry the accent forward.',
    })) });
  } });
  const store = new Projects(directory, { mode: 'claude', claude: provider });

  const first = store.create({ brief, exactCopy, style }, replay()).body;
  projectId = first.projectId;
  assert.equal((await finish(store, first)).status, 'succeeded');
  const revised = store.revise(projectId, { baseRevisionId: first.revisionId, notes: revisionNotes }, replay()).body;
  assert.equal((await finish(store, revised)).status, 'succeeded');
  assert.equal(calls.length, 2);
  assert.equal(calls[1].revisionNotes, revisionNotes);
  assert.equal(calls[1].previousPlan.beats[4].startMs, 7500);
  const shown = store.snapshot(projectId);
  assert.equal(shown.mode, 'claude');
  assert.equal(shown.links.animation, undefined);
  const build = store.build(projectId, revised.revisionId, { storyboardSha256: shown.storyboardSha256 }, replay()).body;
  const preview = await finish(store, build);
  assert.equal(preview.status, 'succeeded', JSON.stringify(preview));
  assert.equal(sceneRequests, 2);
  assert.equal(calls[3].repairDiagnostics.code, 'invalid_scene_geometry');
  assert.deepEqual(calls[2].approvedStoryboard, calls[3].approvedStoryboard);
  assert.equal(calls[2].approvedStoryboard.beats[4].startMs, 7000);
  const published = await readFile(store.artifact(projectId, revised.revisionId, build.buildId, 'animation.html'));
  assert.match(published.toString(), /function accentAt/);
  assert.equal(published.includes(fakeKey), false);

  const originalPath = process.env.PATH;
  const missingEncoderPath = join(directory, 'empty-bin');
  await mkdir(missingEncoderPath);
  try {
    process.env.PATH = missingEncoderPath;
    const failedExport = store.export(projectId, revised.revisionId, build.buildId, replay()).body;
    const failed = await finish(store, failedExport);
    assert.equal(failed.status, 'failed');
    assert.equal(failed.error.code, 'encode_failed');
    assert.equal(store.snapshot(projectId).state, 'preview_ready');
    assert.throws(() => store.artifact(projectId, revised.revisionId, build.buildId, 'output.mp4'), { status: 404 });
  } finally {
    process.env.PATH = originalPath;
  }

  const exportJob = store.export(projectId, revised.revisionId, build.buildId, replay()).body;
  const exported = await finish(store, exportJob);
  assert.equal(exported.status, 'succeeded', JSON.stringify(exported));
  assert.equal(exported.result.animationSha256, sha256(published));
  assert.deepEqual(exported.result.format, { width: 1080, height: 1920, codec: 'h264', pixelFormat: 'yuv420p', fps: 30, frames: 300, seconds: 10 });

  const next = store.revise(projectId, { baseRevisionId: revised.revisionId, notes: 'Keep the title steady' }, replay()).body;
  assert.equal((await finish(store, next)).status, 'succeeded');
  const rejected = store.build(projectId, next.revisionId, { storyboardSha256: store.snapshot(projectId).storyboardSha256 }, replay()).body;
  const failure = await finish(store, rejected);
  assert.equal(failure.status, 'failed');
  assert.equal(failure.error.code, 'invalid_scene');
  assert.equal(sceneRequests, 4);
  assert.throws(() => store.artifact(projectId, next.revisionId, rejected.buildId, 'animation.html'), { status: 404 });
  assert.ok(store.artifact(projectId, revised.revisionId, build.buildId, 'output.mp4'));
  const gatewayStore = new Projects(directory, { mode: 'opustokens', claude: provider });
  assert.throws(() => gatewayStore.revise(projectId, { baseRevisionId: next.revisionId, notes: 'Slow down' }, replay()),
    { code: 'claude_mode_required' });
});
