import assert from 'node:assert/strict';
import { randomUUID, hash } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { deflateSync, crc32 } from 'node:zlib';
import test from 'node:test';
import { claudeProvider } from '../claude.mjs';
import { ServiceError } from '../contract.mjs';
import { Projects } from '../projects.mjs';
import { readMotionAssets } from '../motion.mjs';
import { sampleMotion } from '../motion-sample.mjs';

const replay = () => ({ key: randomUUID(), fingerprint: randomUUID() });
const exactCopy = 'Say hello.\r\nKeep  your place.\r\nL’idée reste.\r\nEvery day.\r\nSee you there.';

function imageFixture(transparent = false) {
  const w = 220, h = 330;
  const chunk = (type, data) => {
    const length = Buffer.alloc(4), checksum = Buffer.alloc(4);
    length.writeUInt32BE(data.length);
    const payload = Buffer.concat([Buffer.from(type), data]);
    checksum.writeUInt32BE(crc32(payload));
    return Buffer.concat([length, payload, checksum]);
  };
  const header = Buffer.alloc(13);
  header.writeUInt32BE(w);
  header.writeUInt32BE(h, 4);
  header[8] = 8;
  header[9] = transparent ? 6 : 2;
  const channels = transparent ? 4 : 3;
  const stride = 1 + w * channels, pixels = Buffer.alloc(h * stride);
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    const offset = y * stride + 1 + x * channels;
    const mark = transparent ? Math.hypot((x - 110) * 1.3, y - 160) < 105 || (x > 118 && y > 82 && y < 100) :
      x > 24 && x < 190 && (y < 55 || (y > 85 && y % 46 < 11));
    pixels[offset] = mark ? 241 : 27;
    pixels[offset + 1] = mark ? 167 : 39;
    pixels[offset + 2] = mark ? 92 : 61;
    if (transparent) pixels[offset + 3] = mark ? 255 : 0;
  }
  const bytes = Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), chunk('IHDR', header),
    chunk('IDAT', deflateSync(pixels)), chunk('IEND', Buffer.alloc(0))]);
  return { name: transparent ? 'Character cutout.png' : 'Dashboard.png', data: bytes.toString('base64') };
}

async function finish(store, receipt, expected = 'succeeded') {
  const { projectId, jobId } = receipt;
  const until = Date.now() + 270000;
  while (Date.now() < until) {
    const job = store.job(projectId, jobId);
    if (['succeeded','failed'].includes(job.status)) {
      assert.equal(job.status, expected, JSON.stringify(job.error));
      return job;
    }
    await delay(120);
  }
  assert.fail(`Timed out waiting for ${jobId}`);
}

test('all automatic motion styles export a valid matching MP4', { timeout: 400000 }, async t => {
  const retained = process.env.MOTION_AUTO_TEST_DATA;
  const directory = retained ?? await mkdtemp(join(tmpdir(), 'motion-auto-test-'));
  if (!retained) t.after(() => rm(directory, { recursive: true, force: true }));
  const store = new Projects(directory);
  const projects = [
    ['kinetic', 'Make a quiet 8 second launch teaser about focus.', [], 30],
    ['product', 'Show an 8 second screenshot walkthrough of my dashboard.', [imageFixture()], 30],
    ['illustration', 'Animate this mascot in an 8 second illustrated ad.', [imageFixture(true)], 24],
  ];
  const samples = [];
  for (const [style, brief, attachments, fps] of projects) {
    const create = store.create({ brief, exactCopy, attachments }, replay()).body;
    const board = await finish(store, create);
    let { projectId, revisionId } = create;
    const original = store.snapshot(projectId);
    assert.equal(original.motionDirection.style, style);
    assert.equal(original.motionDirection.durationSeconds, 8);
    assert.equal(original.links.animation, undefined);
    assert.equal(original.approval, undefined);
    assert.match(await readFile(store.artifact(projectId, revisionId, undefined, 'storyboard.html'), 'utf8'),
      /img class="frame"[^>]+data:image\/jpeg;base64,/u);
    let digest = board.result.storyboardSha256;
    if (style === 'kinetic') {
      const revision = store.revise(projectId, { baseRevisionId: revisionId, notes: 'Hold the title longer' }, replay()).body;
      const current = await finish(store, revision);
      assert.throws(() => store.build(projectId, revisionId, { storyboardSha256: digest }, replay()), { code: 'stale_revision' });
      revisionId = revision.revisionId;
      digest = current.result.storyboardSha256;
    }
    const path = join(directory, projectId, 'revisions', revisionId, 'shot-plan.json');
    const plan = JSON.parse(await readFile(path, 'utf8'));
    assert.equal(plan.beats.map(beat => beat.copy).join(''), exactCopy);
    if (style === 'product') assert.equal(plan.beats[0].layers.find(layer => layer.kind === 'panel').asset, 0);
    if (style === 'illustration') assert.equal(plan.beats[0].layers.find(layer => layer.kind === 'puppet').points.length, 4);
    const build = store.build(projectId, revisionId, { storyboardSha256: digest }, replay()).body;
    const validated = await finish(store, build);
    assert.equal(validated.result.motionReview.status, 'technical');
    const animation = await readFile(store.artifact(projectId, revisionId, build.buildId, 'animation.html'));
    assert.equal(hash('sha256', animation), validated.result.animationSha256);
    assert.match(animation.toString(), /focus\.1/u);
    const exported = await finish(store, store.export(projectId, revisionId, build.buildId, replay()).body);
    assert.deepEqual(exported.result.format, { width: 1080, height: 1920, codec: 'h264', pixelFormat: 'yuv420p', fps,
      frames: fps * 8, seconds: 8 });
    assert.equal(exported.result.animationSha256, validated.result.animationSha256);
    samples.push(exported.result.links.mp4);
  }
  if (retained) t.diagnostic(JSON.stringify(samples));
  const other = store.create({ brief: 'Make an 8 second launch teaser about speed.' }, replay()).body;
  await finish(store, other);
  const otherPlan = JSON.parse(await readFile(join(directory, other.projectId, 'revisions', other.revisionId, 'shot-plan.json')));
  assert.equal(otherPlan.direction.style, 'kinetic');
  const firstPlan = JSON.parse(await readFile(join(directory, samples[0].split('/')[2], 'revisions', samples[0].split('/')[4], 'shot-plan.json')));
  assert.notDeepEqual(otherPlan.beats[0].layers, firstPlan.beats[0].layers);
  assert.notDeepEqual((await sampleMotion.choreographMotion({ plan: otherPlan })).tracks[0],
    (await sampleMotion.choreographMotion({ plan: firstPlan })).tracks[0]);
  const missing = store.create({ brief: 'Use the exact product screenshot in this walkthrough.' }, replay()).body;
  assert.equal((await finish(store, missing, 'failed')).error.code, 'asset_required');
});

test('Claude authors the scene, repairs from rendered frames and preserves the approved storyboard', { timeout: 120000 }, async t => {
  const directory = await mkdtemp(join(tmpdir(), 'motion-image-review-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const brief = 'Walk through this dashboard in 8 seconds.';
  const attachments = [imageFixture()];
  const assets = readMotionAssets(attachments);
  const c = { brief, assets, exactCopy };
  const direction = await sampleMotion.chooseMotion(c);
  let routes = 0, boards = 0, boardReviews = 0, reviews = 0, generations = 0, built, firstRender, approvedSheet;
  const core = await readFile(new URL('../prompts/saas-animation/SKILL.md', import.meta.url), 'utf8');
  const provider = claudeProvider({ apiKey: 'sk-ant-motion-fixture', send: async (_url, { body }) => {
    const request = JSON.parse(body);
    const input = request.messages[0].content;
    const data = JSON.parse(Array.isArray(input) ? input[0].text : input);
    let result;
    if (request.system.startsWith('Choose the creative direction')) {
      assert.equal(request.model, 'claude-haiku-5-5');
      assert.equal(request.max_tokens, 3600);
      assert.doesNotMatch(request.system, /Pick a level|SaaS Animation reference follows/u);
      assert.equal(input[1].source.media_type, 'image/png');
      if (++routes === 1) return Response.json({ stop_reason: 'end_turn', content: [{ type: 'text', text: 'unexpected text' }] });
      assert.match(data.diagnostics, /structured result/u);
      result = direction;
    } else if (request.system.startsWith('Create the numbered storyboard')) {
      assert.equal(request.model, 'claude-sonnet-5-5');
      assert.match(request.system, /UI panels in space/u);
      assert.match(request.system, /Pitfalls/u);
      assert.ok(request.system.includes(core), 'storyboard gets the entire original SKILL.md');
      assert.equal(input[1].source.media_type, 'image/png');
      result = await sampleMotion.planMotion({ ...c, direction });
      result.shots[0].layers.find(layer => layer.id === 'orbit').deformCode =
        'function deform(t, u, x, y) { return { y: .2 * Math.sin(2 * Math.PI * x + t) }; }';
      result.shots[0].transition.code = 'function handoff(t) { return { turn: 20 * t }; }';
      if (++boards === 1) result.shots[0].layers[0].pose[8] = 2;
      else if (boards === 2) assert.match(data.diagnostics, /Shot 1, layer back: pose/u);
      else {
        assert.match(data.diagnostics, /Make shot 1 a closer view/u);
        assert.equal(input[2].source.media_type, 'image/jpeg');
        assert.equal(data.renderedDraft.beats[0].focal, 'Featured product panel');
        result.shots[0].focal = 'Close view of the dashboard';
        result.shots[0].layers[1].pose[2] = .76;
      }
    } else if (request.system.startsWith('Review this numbered storyboard')) {
      boardReviews++;
      assert.ok(request.system.includes(core));
      assert.equal(input[1].source.media_type, 'image/jpeg');
      assert.equal(data.storyboard.beats.length, 5);
      approvedSheet = input[1].source.data;
      result = { status: 'revise', notes: 'Make shot 1 a closer view.' };
    } else if (request.system.startsWith('Direct movement')) {
      generations++;
      assert.equal(request.model, 'claude-opus-5-5');
      assert.doesNotMatch(request.system, /Pitfalls/u);
      assert.equal(data.approvedStoryboard.beats[0].copy, 'Say hello.\r\n');
      assert.match(data.approvedStoryboard.beats[0].layers.find(layer => layer.id === 'orbit').deformCode, /function deform/u);
      assert.equal(data.brief, brief);
      assert.equal(data.approvedStoryboard.assetHashes, undefined);
      assert.equal(store.snapshot(built.projectId).approval.revisionId, built.revisionId);
      if (generations === 1) {
        assert.equal(input[1].source.media_type, 'image/jpeg');
        assert.notEqual(input[1].source.data, approvedSheet, 'build sees the revised board after approval');
      }
      if (generations === 2) {
        assert.match(data.diagnostics, /^Reduce the turn in shot 2\./u);
        assert.equal(input[1].source.data, firstRender);
        assert.ok(data.samples.some(sample => sample.phase === 'middle'));
        assert.equal(data.previousChoreography.programs[0].shot, 1);
      }
      result = await sampleMotion.choreographMotion({ plan: data.approvedStoryboard });
      result.programs = [{
        shot: 1, layer: 'orbit',
        motionCode: 'function motion(t) { return { sx: 1 + .2 * t, sy: 1 - .25 * t }; }',
        deformCode: `function deform(t, u, x, y) { return { x: ${generations === 1 ? '.2' : '.08'} * Math.sin(u * 6) }; }`,
      }];
      result.handoffs = [{ shot: 1, code: `function handoff(t) { return { y: ${generations === 1 ? '-.25' : '-.06'}, x: .08 * t }; }` }];
    } else {
      reviews++;
      assert.equal(request.model, 'claude-sonnet-5-5');
      assert.equal(data.approvedStoryboard.beats[0].copy, 'Say hello.\r\n');
      assert.equal(data.approvedStoryboard.assetHashes, undefined);
      assert.match(request.system, /Review the attached numbered frame sheets/u);
      assert.equal(input[1].source.media_type, 'image/jpeg');
      assert.ok(input.length > 2);
      assert.ok(data.samples.some(sample => sample.phase === 'middle'));
      if (reviews === 1) firstRender = input[1].source.data;
      else assert.notEqual(input[1].source.data, firstRender, 'scene revision changed the rendered motion');
      result = reviews === 1 ? { status: 'repair', notes: 'Reduce the turn in shot 2. ' + 'The panel briefly crosses its neighbor. '.repeat(40) } : { status: 'pass', notes: 'Holds and transitions read clearly.' };
    }
    return Response.json({ stop_reason: 'end_turn', content: [{ type: 'text', text: JSON.stringify(result) }] });
  } });
  const store = new Projects(directory, { mode: 'claude', claude: provider });
  const create = store.create({ brief, exactCopy, attachments }, replay()).body;
  const board = await finish(store, create);
  const html = await readFile(store.artifact(create.projectId, create.revisionId, undefined, 'storyboard.html'), 'utf8');
  assert.match(html, /Refined after visual review/u);
  assert.match(html, /Close view of the dashboard/u);
  assert.equal(store.snapshot(create.projectId).approval, undefined);
  built = store.build(create.projectId, create.revisionId, { storyboardSha256: board.result.storyboardSha256 }, replay()).body;
  const completed = await finish(store, built);
  const published = await readFile(store.artifact(built.projectId, built.revisionId, built.buildId, 'animation.html'), 'utf8');
  assert.match(published, /"build:1:orbit", \(function deform/u);
  assert.match(published, /"build:1", \(function handoff/u);
  const exported = await finish(store, store.export(built.projectId, built.revisionId, built.buildId, replay()).body);
  assert.equal(exported.result.animationSha256, completed.result.animationSha256);
  assert.equal(routes, 2);
  assert.equal(boards, 3);
  assert.equal(boardReviews, 1);
  assert.equal(generations, 2);
  assert.equal(reviews, 2);
  assert.equal(store.snapshot(create.projectId).motionReview.status, 'reviewed');
});

test('declined automatic choreography renders the approved storyboard locally', { timeout: 90000 }, async t => {
  const directory = await mkdtemp(join(tmpdir(), 'motion-local-build-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  let generations = 0;
  const store = new Projects(directory, { mode: 'claude', claude: {
    ...sampleMotion,
    async choreographMotion() {
      generations++;
      throw new ServiceError(422, 'claude_declined', 'Fixture declined choreography.');
    },
    async reviewMotion() {
      throw new ServiceError(503, 'claude_unavailable', 'Fixture review offline.');
    },
  } });
  const create = store.create({ brief: 'Make an 8 second launch teaser.', exactCopy }, replay()).body;
  const { projectId, revisionId } = create;
  const board = await finish(store, create);
  const storyboardSha256 = board.result.storyboardSha256;
  const build = store.build(projectId, revisionId, { storyboardSha256 }, replay()).body;
  const validated = await finish(store, build);
  const project = store.snapshot(projectId);
  assert.equal(generations, 1);
  assert.equal(project.currentRevisionId, revisionId);
  assert.equal(project.approval.storyboardSha256, storyboardSha256);
  assert.equal(project.motionSource, 'local');
  assert.deepEqual(project.motionReview, { status: 'technical' });
  const source = await readFile(store.artifact(projectId, revisionId, build.buildId, 'animation.html'));
  assert.equal(hash('sha256', source), validated.result.animationSha256);
  const publishedScene = JSON.parse(source.toString().match(/const project = (.+);/u)[1]);
  assert.ok(publishedScene.beats[0].actions.some(action => action.kind === 'enter'));
  assert.deepEqual(publishedScene.choreography.tracks, []);
  assert.match(source.toString(), /Keep  your place\./u);
  const exported = await finish(store, store.export(projectId, revisionId, build.buildId, replay()).body);
  assert.equal(exported.result.animationSha256, validated.result.animationSha256);
  assert.equal(exported.result.format.seconds, 8);
});

test('an unavailable layout and choreography still produce the directed ending and one automatic export', { timeout: 90000 }, async t => {
  const directory = await mkdtemp(join(tmpdir(), 'motion-approved-outline-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const store = new Projects(directory, { mode: 'claude', claude: {
    ...sampleMotion,
    async chooseMotion(context) {
      const direction = await sampleMotion.chooseMotion(context);
      return { ...direction, style: 'kinetic', palette: ['f9ede1','151515','eb3219'], assetRoles: ['ending'] };
    },
    async planMotion() { throw new ServiceError(503, 'claude_unavailable', 'Fixture unavailable.'); },
    async choreographMotion() { throw new ServiceError(504, 'claude_timeout', 'Fixture timed out.'); },
    async reviewMotion({ samples }) {
      assert.ok(samples.some(sample => sample.phase === 'draw'));
      return { status: 'revise', notes: 'Allow more room around the final mark.' };
    },
  } });
  const create = store.create({ brief: 'Finish with the supplied mark.', exactCopy, attachments: [imageFixture(true)] }, replay()).body;
  const { projectId, revisionId } = create;
  const { result } = await finish(store, create);
  assert.equal(store.snapshot(projectId).state, 'awaiting_approval');
  const plan = JSON.parse(await readFile(join(directory, projectId, 'revisions', revisionId, 'shot-plan.json')));
  assert.equal(plan.storyboardSource, 'outline');
  assert.match(await readFile(store.artifact(projectId, revisionId, undefined, 'storyboard.html'), 'utf8'),
    /Outline storyboard\. Detailed scene generation was unavailable/u);
  assert.ok(plan.beats.at(-1).layers.some(layer => layer.kind === 'image' && layer.asset === 0));
  assert.equal(plan.beats.map(beat => beat.copy).join(''), exactCopy);
  const build = store.build(projectId, revisionId, { storyboardSha256: result.storyboardSha256, exportAfterBuild: true }, replay()).body;
  await finish(store, build);
  const snapshot = store.snapshot(projectId);
  assert.equal(snapshot.motionReview.status, 'revision_suggested');
  const ticket = store.export(projectId, revisionId, build.buildId, replay()).body;
  assert.equal(ticket.jobId, snapshot.activeJobId);
  const exported = await finish(store, ticket);
  assert.equal(exported.result.animationSha256, snapshot.animationSha256);
  assert.equal(exported.result.format.codec, 'h264');
  assert.equal(store.export(projectId, revisionId, build.buildId, replay()).body.jobId, ticket.jobId);
});
