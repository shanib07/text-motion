import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import {
  lstatSync, mkdirSync, readFileSync, readdirSync, realpathSync, renameSync, rmSync, writeFileSync,
} from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { CLIP, ID, SHA256, ServiceError, resolveShotPlan, sha256, validateInputs } from './contract.mjs';
import { animationHtml, mockProvider, storyboardHtml } from './provider.mjs';
import { motionHtml, motionStoryboardHtml, motionStyles, readMotionAssets, resolveChoreography,
  resolveDirection, resolveMotionStoryboard } from './motion.mjs';
import { composeOutline } from './motion-outline.mjs';
import { sampleMotion } from './motion-sample.mjs';
import { fullSceneHtml } from './full-scene.mjs';
import { embedFormaModel, extractFormaProgram } from './forma-scene.mjs';

const renderer = fileURLToPath(new URL('./render.mjs', import.meta.url));
const busyStates = new Set(['storyboarding', 'revising', 'building', 'exporting']);
const repairableSceneErrors = new Set([
  'invalid_scene', 'invalid_animation', 'invalid_render_contract', 'invalid_render_copy',
  'invalid_frames', 'invalid_scene_geometry', 'animation_error', 'claude_incomplete', 'invalid_motion_plan',
]);
const repairableFullSceneErrors = new Set([
  'invalid_scene_html', 'invalid_render_contract', 'invalid_frames', 'animation_error',
  'browser_restriction', 'frame_capture_failed', 'invalid_forma', 'qwen_incomplete',
]);
const notFound = () => new ServiceError(404, 'not_found', 'The requested project or artifact is unavailable.');
const conflict = (code, message) => new ServiceError(409, code, message);

function atomicJson(path, data) {
  const temporary = `${path}.${randomUUID()}.tmp`;
  try {
    writeFileSync(temporary, `${JSON.stringify(data, null, 2)}\n`, { flag: 'wx', mode: 0o600 });
    renameSync(temporary, path);
  } finally {
    rmSync(temporary, { force: true });
  }
}

function artifactLinks(projectId, revision, build) {
  if (!revision) return {};
  const revisionUrl = `/projects/${projectId}/revisions/${revision.id}`;
  const links = revision.storyboardSha256 ? { storyboard: `${revisionUrl}/storyboard.html` } : {};
  if (build) {
    const buildUrl = `${revisionUrl}/builds/${build.id}`;
    links.animation = `${buildUrl}/animation.html`;
    if (build.export) links.mp4 = `${buildUrl}/output.mp4`;
  }
  return links;
}

function runWorker(mode, directory) {
  const duration = mode === 'export' ? 300000 : mode === 'validate' ? 90000 : 30000;
  const env = { PATH: process.env.PATH, CHROME: process.env.CHROME, HOME: directory, TMPDIR: directory };
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [renderer, mode, directory], {
      cwd: directory, env, detached: true, stdio: ['ignore', 'ignore', 'pipe', 'ipc'],
    });
    let response;
    let browserPid;
    let stderr = '';
    let expired = false;
    child.stderr.on('data', data => { stderr = (stderr + data).slice(-4000); });
    child.on('message', message => {
      if (Number.isInteger(message.browserPid) && message.browserPid > 1) browserPid = message.browserPid;
      else response = message;
    });
    const killGroup = pid => {
      if (!pid) return;
      try { process.kill(-pid, 'SIGKILL'); } catch (error) {
        if (error.code !== 'ESRCH') console.error(error.message);
      }
    };
    const timer = setTimeout(() => {
      expired = true;
      killGroup(browserPid);
      killGroup(child.pid);
    }, duration);
    child.once('error', error => {
      clearTimeout(timer);
      console.error(error.message);
      reject(new ServiceError(500, 'worker_unavailable', 'The local render worker could not start.', true));
    });
    child.once('close', code => {
      clearTimeout(timer);
      if (expired) {
        killGroup(browserPid);
        reject(new ServiceError(504, 'render_timeout', 'The local render timed out. Try the operation again.', true));
        return;
      }
      if (stderr) console.error(stderr.trim());
      if (response?.error) {
        const { code: errorCode, message, retryable } = response.error;
        reject(new ServiceError(422, errorCode, message, retryable));
        return;
      }
      if (code === 0 && response?.result) resolve(response.result);
      else {
        killGroup(browserPid);
        reject(new ServiceError(500, 'render_failed', 'The local render worker stopped before finishing.', true));
      }
    });
  });
}

export class Projects {
  #root;
  #mode;
  #claude;
  #qwen;
  #replays = new Map();
  #renderQueue = Promise.resolve();

  constructor(root, { mode = 'mock', claude, qwen } = {}) {
    this.#mode = mode;
    this.#claude = claude;
    this.#qwen = qwen;
    mkdirSync(root, { recursive: true });
    this.#root = realpathSync(root);
    for (const entry of readdirSync(this.#root, { withFileTypes: true })) {
      if (!entry.isDirectory() || !ID.test(entry.name)) continue;
      const project = this.#load(entry.name, true);
      if (!project) continue;
      for (const [key, replay] of project.replays) this.#replays.set(key, replay);
      if (project.activeJobId) {
        const job = project.jobs[project.activeJobId];
        this.#fail(project, job, new ServiceError(500, 'interrupted', 'The service restarted. Try the operation again.', true));
        this.#save(project);
      }
      rmSync(this.#path(project.id, 'jobs'), { recursive: true, force: true });
    }
  }

  #path(...parts) {
    let path = this.#root;
    for (const part of parts) {
      path = join(path, part);
      if (lstatSync(path, { throwIfNoEntry: false })?.isSymbolicLink()) throw notFound();
    }
    return path;
  }

  #load(id, optional = false) {
    if (!ID.test(id)) throw notFound();
    try {
      return JSON.parse(readFileSync(this.#path(id, 'project.json'), 'utf8'));
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
      if (!optional) throw notFound();
    }
  }

  #save(project) {
    atomicJson(this.#path(project.id, 'project.json'), project);
  }

  #assertIdle(project) {
    if (busyStates.has(project.state)) throw conflict('project_busy', 'Wait for the current operation to finish.');
  }

  #provider(project) {
    if (project.mode === 'mock') return mockProvider;
    if (project.mode === this.#mode && this.#claude) return this.#claude;
    const command = project.mode === 'opustokens' ? 'start:opustokens' : 'start:claude';
    throw conflict('claude_mode_required', `Start the service with npm run ${command} to generate for this project.`);
  }

  #enqueue(project, kind, targets, replay) {
    const job = {
      jobId: randomUUID(), projectId: project.id, kind, ...targets,
      status: 'queued', phase: 'queued', previousState: project.state,
    };
    project.jobs[job.jobId] = job;
    project.activeJobId = job.jobId;
    project.state = { storyboard: 'storyboarding', revision: 'revising', build: 'building',
      full_scene: 'building', export: 'exporting' }[kind];
    const { jobId, projectId, revisionId, buildId } = job;
    const result = { status: 202, body: { projectId, jobId, revisionId, buildId } };
    this.#record(project, replay, result);
    queueMicrotask(() => void this.#execute(projectId, jobId).catch(error => console.error(error.message)));
    return result;
  }

  #record(project, { key, fingerprint }, result) {
    const entry = { fingerprint, result };
    project.replays.push([key, entry]);
    this.#save(project);
    this.#replays.set(key, entry);
  }

  replay(key, fingerprint) {
    const entry = this.#replays.get(key);
    if (entry && entry.fingerprint !== fingerprint) {
      throw conflict('idempotency_conflict', 'That request key has already been used for a different operation.');
    }
    return entry?.result;
  }

  create(body, replay) {
    const inputs = validateInputs(body);
    if (this.#mode === 'qwen') inputs.style = 'auto';
    const assets = inputs.style === 'auto' ? readMotionAssets(body.attachments) : [];
    const project = {
      id: randomUUID(), mode: this.#mode, inputs, state: null, activeJobId: null,
      currentRevisionId: null, currentBuildId: null, revisions: {}, approvals: {}, builds: {}, jobs: {}, replays: [],
    };
    mkdirSync(this.#path(project.id), { mode: 0o700 });
    if (assets.length) {
      mkdirSync(this.#path(project.id, 'assets'), { mode: 0o700 });
      inputs.assets = assets.map(({ bytes, ...metadata }) => {
        writeFileSync(this.#path(project.id, 'assets', `${metadata.index}.png`), bytes, { mode: 0o600 });
        return metadata;
      });
    }
    const revisionId = randomUUID();
    return this.#mode === 'qwen'
      ? this.#enqueue(project, 'full_scene', { revisionId, buildId: randomUUID() }, replay)
      : this.#enqueue(project, 'storyboard', { revisionId }, replay);
  }

  revise(projectId, { baseRevisionId, notes }, replay) {
    if (typeof baseRevisionId !== 'string' || !ID.test(baseRevisionId) ||
        typeof notes !== 'string' || !notes.trim() || notes.length > 2000) {
      throw new ServiceError(400, 'invalid_revision', 'Enter revision notes for the current storyboard.');
    }
    const project = this.#load(projectId);
    this.#assertIdle(project);
    this.#provider(project);
    if (project.currentRevisionId !== baseRevisionId) {
      throw conflict('stale_revision', 'Open the current storyboard before requesting a change.');
    }
    return this.#enqueue(project, 'revision', { revisionId: randomUUID(), baseRevisionId, notes }, replay);
  }

  build(projectId, revisionId, { storyboardSha256, exportAfterBuild = false }, replay) {
    if (typeof storyboardSha256 !== 'string' || !SHA256.test(storyboardSha256)) {
      throw new ServiceError(400, 'missing_storyboard_hash', 'Supply the SHA-256 of the storyboard you reviewed.');
    }
    const project = this.#load(projectId);
    this.#assertIdle(project);
    this.#provider(project);
    if (project.currentRevisionId !== revisionId) throw conflict('stale_revision', 'Approve the current storyboard revision.');
    const revision = project.revisions[revisionId];
    if (storyboardSha256 !== revision.storyboardSha256) throw conflict('storyboard_changed', 'Reload the storyboard before approving it.');
    if (project.state !== 'awaiting_approval' && project.state !== 'build_failed') {
      throw conflict('already_built', 'This storyboard revision already has an animation.');
    }
    const lastBuild = Object.values(project.jobs).findLast(job => job.kind === 'build' && job.revisionId === revisionId);
    const useLocalMotion = project.state === 'build_failed' && lastBuild?.error?.code === 'claude_declined';
    project.approvals[revisionId] ??= { revisionId, storyboardSha256, approvedAt: new Date().toISOString() };
    return this.#enqueue(project, 'build', { revisionId, buildId: randomUUID(), useLocalMotion,
      exportAfterBuild: exportAfterBuild === true }, replay);
  }

  export(projectId, revisionId, buildId, replay) {
    const project = this.#load(projectId);
    const running = project.jobs[project.activeJobId];
    if (running?.kind === 'export' && running.revisionId === revisionId && running.buildId === buildId) {
      const result = { status: 202, body: this.#job(project, running.jobId) };
      this.#record(project, replay, result);
      return result;
    }
    this.#assertIdle(project);
    if (project.currentRevisionId !== revisionId || project.currentBuildId !== buildId) {
      throw conflict('unavailable_build', 'Approve and build the current storyboard before exporting.');
    }
    const build = project.builds[buildId];
    if (build.export) {
      const result = { status: 200, body: this.#job(project, build.export.jobId) };
      this.#record(project, replay, result);
      return result;
    }
    return this.#enqueue(project, 'export', { revisionId, buildId }, replay);
  }

  snapshot(id) {
    const project = this.#load(id);
    const revision = project.revisions[project.currentRevisionId];
    const build = project.builds[project.currentBuildId];
    return {
      projectId: id, mode: project.mode, state: project.state, inputs: project.inputs,
      currentRevisionId: project.currentRevisionId, currentBuildId: project.currentBuildId,
      activeJobId: project.activeJobId, storyboardSha256: revision?.storyboardSha256,
      approval: project.approvals[project.currentRevisionId], animationSha256: build?.animationSha256,
      motionSource: build?.motionSource, motionReview: build?.motionReview,
      motionDirection: revision?.motionDirection,
      links: artifactLinks(id, revision, build),
    };
  }

  #job(project, jobId) {
    const job = ID.test(jobId) && project.jobs[jobId];
    if (!job) throw notFound();
    const { status, kind, phase, projectId, revisionId, buildId, result, error } = job;
    return { jobId, status, kind, phase, projectId, revisionId, buildId, result, error };
  }

  job(projectId, jobId) {
    return this.#job(this.#load(projectId), jobId);
  }

  artifact(projectId, revisionId, buildId, name) {
    const project = this.#load(projectId);
    if (!ID.test(revisionId) || !project.revisions[revisionId]) throw notFound();
    if (name === 'storyboard.html' && !buildId) return this.#path(projectId, 'revisions', revisionId, name);
    const build = ID.test(buildId) && project.builds[buildId];
    if (!build || build.revisionId !== revisionId || (name === 'output.mp4' && !build.export)) throw notFound();
    return this.#path(projectId, 'revisions', revisionId, 'builds', buildId, name);
  }

  #work(mode, directory) {
    const next = this.#renderQueue.then(async () => {
      const result = await runWorker(mode, directory);
      if (!result.imagesSaved) return result;
      return JSON.parse(readFileSync(join(directory, 'motion-worker-result.json'), 'utf8'));
    });
    this.#renderQueue = next.catch(() => {});
    return next;
  }

  #active(projectId, job) {
    const fresh = this.#load(projectId);
    const active = fresh.jobs[job.jobId];
    const revisionMatches = job.kind === 'storyboard' || job.kind === 'full_scene' ||
      fresh.currentRevisionId === (job.kind === 'revision' ? job.baseRevisionId : job.revisionId);
    if (fresh.activeJobId !== job.jobId || active.status !== 'running' || !revisionMatches ||
        active.revisionId !== job.revisionId || active.buildId !== job.buildId ||
        (job.kind === 'export' && fresh.currentBuildId !== job.buildId)) {
      return null;
    }
    return fresh;
  }

  #phase(projectId, job, phase) {
    const fresh = this.#active(projectId, job);
    if (!fresh) throw conflict('stale_job', 'The operation no longer matches the active project.');
    fresh.jobs[job.jobId].phase = phase;
    this.#save(fresh);
  }

  #fail(project, job, error) {
    job.error = error instanceof ServiceError
      ? { code: error.code, message: error.message, retryable: error.retryable }
      : { code: 'job_failed', message: 'The local service could not finish this operation.', retryable: true };
    job.status = 'failed';
    job.phase = 'failed';
    project.activeJobId = null;
    project.state = { storyboard: 'storyboard_failed', revision: job.previousState,
      build: 'build_failed', full_scene: 'build_failed', export: 'preview_ready' }[job.kind];
  }

  async #execute(projectId, jobId) {
    const project = this.#load(projectId);
    const job = project.jobs[jobId];
    if (project.activeJobId !== jobId || job.status !== 'queued') return;
    job.status = 'running';
    job.phase = 'preparing';
    this.#save(project);
    let directory;
    try {
      directory = this.#path(projectId, 'jobs', jobId);
      mkdirSync(directory, { recursive: true, mode: 0o700 });
      let publish;
      switch (job.kind) {
        case 'storyboard':
        case 'revision': publish = await this.#storyboard(project, job, directory); break;
        case 'full_scene': publish = await this.#generateFullScene(project, job, directory); break;
        case 'build': publish = await this.#build(project, job, directory); break;
        case 'export': publish = await this.#export(project, job, directory); break;
      }
      const fresh = this.#active(projectId, job);
      if (!fresh) return;
      const result = publish(fresh);
      Object.assign(fresh.jobs[jobId], { status: 'succeeded', phase: 'complete', result });
      fresh.activeJobId = null;
      if (job.kind === 'full_scene' || (job.kind === 'build' && job.exportAfterBuild)) {
        this.#enqueue(fresh, 'export', { revisionId: job.revisionId, buildId: job.buildId },
          { key: randomUUID(), fingerprint: job.buildId });
      } else this.#save(fresh);
    } catch (error) {
      if (!(error instanceof ServiceError)) console.error(error.message);
      const fresh = this.#active(projectId, job);
      if (!fresh) return;
      this.#fail(fresh, fresh.jobs[jobId], error);
      this.#save(fresh);
    } finally {
      if (directory) rmSync(directory, { recursive: true, force: true });
    }
  }

  #motionAssets(project) {
    return (project.inputs.assets ?? []).map(asset => {
      const bytes = readFileSync(this.#path(project.id, 'assets', `${asset.index}.png`));
      if (sha256(bytes) !== asset.sha256) throw conflict('asset_changed', 'An attachment no longer matches the project.');
      return { ...asset, bytes };
    });
  }

  async #generateFullScene(project, job, directory) {
    const { id, inputs } = project;
    const { revisionId, buildId } = job;
    const assets = this.#motionAssets(project);
    const htmlPath = join(directory, 'animation.html');
    const planPath = join(directory, 'shot-plan.json');
    atomicJson(planPath, { version: 3 });
    let source, html, clip;
    let cachedProgram, modelGLB;
    const generateAndValidate = async diagnostics => {
      this.#phase(id, job, diagnostics ? 'repairing_scene' : 'writing_scene');
      source = await this.#qwen({ ...inputs, assets, previousHtml: diagnostics ? source : undefined, diagnostics });
      const candidate = extractFormaProgram(source, inputs.brief);
      if (candidate.program && candidate.program !== cachedProgram) {
        modelGLB = await embedFormaModel(candidate.program);
        cachedProgram = candidate.program;
      }
      html = fullSceneHtml(candidate.html, assets, inputs.exactCopy, candidate.program ? modelGLB : undefined);
      writeFileSync(htmlPath, html, { mode: 0o600 });
      this.#phase(id, job, 'validating_animation');
      return await this.#work('validate', directory);
    };
    try {
      clip = await generateAndValidate();
    } catch (error) {
      if (!(error instanceof ServiceError) || !repairableFullSceneErrors.has(error.code)) throw error;
      clip = await generateAndValidate(error.message);
    }
    atomicJson(planPath, { version: 3, clip });
    const planSha256 = sha256(readFileSync(planPath));
    const build = { id: buildId, revisionId, animationSha256: sha256(html), motionSource: 'qwen' };
    return fresh => {
      const revision = { id: revisionId, planSha256 };
      const destination = this.#path(id, 'revisions', revisionId, 'builds', buildId);
      mkdirSync(destination, { recursive: true, mode: 0o700 });
      renameSync(planPath, this.#path(id, 'revisions', revisionId, 'shot-plan.json'));
      renameSync(htmlPath, join(destination, 'animation.html'));
      fresh.revisions[revisionId] = revision;
      fresh.builds[buildId] = build;
      fresh.currentRevisionId = revisionId;
      fresh.currentBuildId = buildId;
      fresh.state = 'preview_ready';
      return { animationSha256: build.animationSha256, links: artifactLinks(id, revision, build) };
    };
  }

  async #storyboard(project, job, directory) {
    const { id, inputs } = project;
    const { revisionId, baseRevisionId, notes } = job;
    const previousPlan = baseRevisionId && JSON.parse(readFileSync(this.#path(id, 'revisions', baseRevisionId, 'shot-plan.json'), 'utf8'));
    let plan, html, motionDirection, boardContactSheet;
    if (inputs.style === 'auto') {
      const provider = project.mode === 'mock' ? sampleMotion : this.#provider(project);
      const assets = this.#motionAssets(project);
      const context = { ...inputs, assets, previousPlan, revisionNotes: notes };
      this.#phase(id, job, 'choosing_motion');
      let direction;
      try {
        direction = resolveDirection(await provider.chooseMotion(context), assets);
      } catch (error) {
        if (project.mode === 'mock' || !['invalid_motion_plan', 'claude_response'].includes(error.code)) throw error;
        direction = resolveDirection(await provider.chooseMotion({ ...context, diagnostics: error.message }), assets);
      }
      let diagnostics, board, creativeReview;
      const drawBoard = async (draft, source) => {
        const candidate = resolveMotionStoryboard(draft, direction, assets, inputs.exactCopy);
        candidate.assetHashes = assets.map(asset => asset.sha256);
        candidate.storyboardSource = source;
        atomicJson(join(directory, 'shot-plan.json'), candidate);
        writeFileSync(join(directory, 'animation.html'), await motionHtml(candidate, assets));
        this.#phase(id, job, 'rendering_storyboard_stills');
        const frames = await this.#work('motion-stills', directory);
        return { plan: candidate, ...frames };
      };
      for (let attempt = 0; attempt < 2; attempt++) {
        this.#phase(id, job, 'generating_storyboard');
        try {
          const draft = await provider.planMotion({ ...context, direction, diagnostics });
          board = await drawBoard(draft, 'scene');
          break;
        } catch (error) {
          if (project.mode === 'mock' || !(error instanceof ServiceError)) throw error;
          const correctable = ['invalid_motion_plan','invalid_frames','copy_does_not_fit','claude_response','claude_incomplete'].includes(error.code);
          if (!attempt && correctable) {
            diagnostics = error.message;
            continue;
          }
          if (!correctable && !error.code.startsWith('claude_')) throw error;
          board = await drawBoard(composeOutline(direction, assets, inputs.exactCopy), 'outline');
          break;
        }
      }
      if (board.plan.storyboardSource === 'scene' && provider.reviewStoryboard) {
        this.#phase(id, job, 'reviewing_storyboard');
        creativeReview = { status: 'unavailable' };
        try {
          creativeReview = await provider.reviewStoryboard({ ...context, ...board });
          if (creativeReview.status === 'revise') {
            this.#phase(id, job, 'refining_storyboard');
            const revised = await provider.planMotion({ ...context, direction, diagnostics: creativeReview.notes, renderedDraft: board });
            board = await drawBoard(revised, 'scene');
            creativeReview = { status: 'refined' };
          }
        } catch (error) {
          if (!(error instanceof ServiceError)) throw error;
          // A review or revision outage leaves the valid board available for the user to inspect.
        }
      }
      plan = board.plan;
      boardContactSheet = board.contactSheet;
      html = await motionStoryboardHtml(plan, board.stills, creativeReview);
      motionDirection = { style: direction.style, name: motionStyles[direction.style], reason: direction.reason,
        durationSeconds: direction.durationSeconds, fps: plan.clip.fps };
    } else {
      this.#phase(id, job, 'generating_storyboard');
      plan = resolveShotPlan(await this.#provider(project).generateStoryboard({
        ...inputs, revisionNotes: notes, previousPlan,
      }), inputs.exactCopy);
      html = await storyboardHtml(plan);
    }
    writeFileSync(join(directory, 'storyboard.html'), html);
    this.#phase(id, job, 'validating_storyboard');
    await this.#work('storyboard', directory);
    return fresh => {
      const destination = this.#path(id, 'revisions', revisionId);
      mkdirSync(destination, { recursive: true });
      const planPath = join(destination, 'shot-plan.json');
      atomicJson(planPath, plan);
      let boardFramesSha256;
      if (boardContactSheet) {
        const framesPath = join(destination, 'board-frames.json');
        atomicJson(framesPath, boardContactSheet);
        boardFramesSha256 = sha256(readFileSync(framesPath));
      }
      renameSync(join(directory, 'storyboard.html'), join(destination, 'storyboard.html'));
      const revision = { id: revisionId, baseRevisionId, notes, motionDirection, boardFramesSha256,
        storyboardSha256: sha256(html), planSha256: sha256(readFileSync(planPath)) };
      fresh.revisions[revisionId] = revision;
      fresh.currentRevisionId = revisionId;
      fresh.currentBuildId = null;
      fresh.state = 'awaiting_approval';
      return { storyboardSha256: revision.storyboardSha256, links: artifactLinks(id, revision) };
    };
  }

  async #buildMotion(project, job, directory, plan) {
    const provider = project.mode === 'mock' ? sampleMotion : this.#provider(project);
    const assets = this.#motionAssets(project);
    if (JSON.stringify(assets.map(asset => asset.sha256)) !== JSON.stringify(plan.assetHashes)) {
      throw conflict('asset_changed', 'An attachment no longer matches the approved storyboard.');
    }
    const validateMotion = async choreography => {
      const html = await motionHtml(plan, assets, choreography);
      writeFileSync(join(directory, 'animation.html'), html);
      this.#phase(project.id, job, 'validating_animation');
      const frames = await this.#work('validate', directory);
      return { html, frames };
    };
    const revision = project.revisions[job.revisionId];
    let approvedFrames;
    if (revision.boardFramesSha256) {
      const bytes = readFileSync(this.#path(project.id, 'revisions', job.revisionId, 'board-frames.json'));
      if (sha256(bytes) !== revision.boardFramesSha256) {
        throw conflict('storyboard_changed', 'The stored storyboard frames do not match this revision.');
      }
      approvedFrames = JSON.parse(bytes);
    }
    let diagnostics, choreography, reviewFrames, earlier;
    let local = job.useLocalMotion;
    const keepEarlier = () => {
      writeFileSync(join(directory, 'animation.html'), earlier.html);
      return earlier;
    };
    for (let attempt = 0; attempt < 2; attempt++) {
      if (!local) {
        this.#phase(project.id, job, attempt ? 'repairing_animation' : 'generating_animation');
        try {
          choreography = resolveChoreography(await provider.choreographMotion({
            plan, brief: project.inputs.brief, revisionNotes: revision.notes, approvedFrames,
            diagnostics, previousChoreography: choreography, reviewFrames,
          }), plan);
        } catch (error) {
          if (!(error instanceof ServiceError) || (!error.code.startsWith('claude_') && error.code !== 'invalid_motion_plan')) throw error;
          if (earlier) return keepEarlier();
          if (!attempt && ['invalid_motion_plan','claude_response','claude_incomplete'].includes(error.code)) {
            diagnostics = error.message;
            continue;
          }
          local = true;
        }
      }
      if (local) this.#phase(project.id, job, 'building_local_motion');
      let candidate;
      try {
        candidate = await validateMotion(local ? undefined : choreography);
      } catch (error) {
        if (local || !repairableSceneErrors.has(error.code)) throw error;
        if (earlier) return keepEarlier();
        if (!attempt) {
          diagnostics = error.message;
          continue;
        }
        local = true;
        candidate = await validateMotion();
      }
      const result = { html: candidate.html, motionSource: local ? 'local' : project.mode };
      if (!provider.reviewMotion || (local && !plan.beats[0].actions)) {
        return { ...result, motionReview: { status: 'technical' } };
      }
      this.#phase(project.id, job, 'reviewing_frames');
      let review;
      try { review = await provider.reviewMotion({ plan, ...candidate.frames }); }
      catch (error) {
        if (!(error instanceof ServiceError)) throw error;
        return { ...result, motionReview: { status: 'technical' } };
      }
      if (review.status === 'pass') return { ...result, motionReview: { status: 'reviewed', notes: review.notes } };
      const suggested = { ...result, motionReview: { status: 'revision_suggested', notes: review.notes } };
      if (review.status === 'repair' && !attempt && !local) {
        earlier = suggested;
        diagnostics = review.notes;
        reviewFrames = candidate.frames;
        continue;
      }
      // A structural change goes through a new approval.
      return suggested;
    }

  }

  async #build(project, job, directory) {
    const { id } = project;
    const { revisionId, buildId } = job;
    const approval = project.approvals[revisionId];
    const board = readFileSync(this.#path(id, 'revisions', revisionId, 'storyboard.html'));
    if (approval?.storyboardSha256 !== sha256(board)) {
      throw conflict('storyboard_changed', 'The stored storyboard does not match the recorded approval.');
    }
    const planBytes = readFileSync(this.#path(id, 'revisions', revisionId, 'shot-plan.json'));
    if (sha256(planBytes) !== project.revisions[revisionId].planSha256) {
      throw conflict('storyboard_changed', 'The stored shot plan has changed. Request a new storyboard revision.');
    }
    const approvedStoryboard = JSON.parse(planBytes);
    writeFileSync(join(directory, 'shot-plan.json'), planBytes);
    const saveBuild = (html, motionSource, motionReview) => fresh => {
      const destination = this.#path(id, 'revisions', revisionId, 'builds', buildId);
      mkdirSync(destination, { recursive: true });
      renameSync(join(directory, 'animation.html'), join(destination, 'animation.html'));
      const build = { id: buildId, revisionId, storyboardSha256: approval.storyboardSha256,
        animationSha256: sha256(html), motionSource, motionReview };
      fresh.builds[buildId] = build;
      fresh.currentBuildId = buildId;
      fresh.state = 'preview_ready';
      return { animationSha256: build.animationSha256, motionSource, motionReview, links: artifactLinks(id, fresh.revisions[revisionId], build) };
    };
    if (approvedStoryboard.version === 2) {
      const { html, motionSource = project.mode, motionReview } =
        await this.#buildMotion(project, job, directory, approvedStoryboard);
      return saveBuild(html, motionSource, motionReview);
    }
    const provider = this.#provider(project);
    let motionSource = job.useLocalMotion ? 'local' : project.mode;
    const localMotion = () => {
      this.#phase(id, job, 'building_local_motion');
      return mockProvider.generateAnimation({ approvedStoryboard, renderContract: CLIP });
    };
    if (motionSource !== 'local') this.#phase(id, job, 'generating_animation');
    const generateAndValidate = async repairDiagnostics => {
      let candidate;
      if (motionSource === 'local') {
        candidate = await localMotion();
      } else {
        try {
          candidate = await provider.generateAnimation({ approvedStoryboard, renderContract: CLIP, repairDiagnostics });
        } catch (error) {
          if (project.mode === 'mock' || error.code !== 'claude_declined') throw error;
          motionSource = 'local';
          candidate = await localMotion();
        }
      }
      const html = await animationHtml(candidate, approvedStoryboard);
      writeFileSync(join(directory, 'animation.html'), html);
      this.#phase(id, job, 'validating_animation');
      await this.#work('validate', directory);
      return html;
    };
    let html;
    try {
      html = await generateAndValidate();
    } catch (error) {
      if (motionSource === 'local' || project.mode === 'mock' || !repairableSceneErrors.has(error.code)) throw error;
      this.#phase(id, job, 'repairing_animation');
      html = await generateAndValidate({ code: error.code, message: error.message });
    }
    return saveBuild(html, motionSource);
  }

  async #export(project, job, directory) {
    const { id } = project;
    const { revisionId, buildId } = job;
    const build = project.builds[buildId];
    const html = readFileSync(this.#path(id, 'revisions', revisionId, 'builds', buildId, 'animation.html'));
    if (sha256(html) !== build.animationSha256) throw conflict('animation_changed', 'The stored animation does not match the validated build.');
    const plan = readFileSync(this.#path(id, 'revisions', revisionId, 'shot-plan.json'));
    if (sha256(plan) !== project.revisions[revisionId].planSha256) {
      throw conflict('storyboard_changed', 'The stored shot plan has changed. Request a new storyboard revision.');
    }
    writeFileSync(join(directory, 'shot-plan.json'), plan);
    writeFileSync(join(directory, 'animation.html'), html);
    this.#phase(id, job, 'rendering_mp4');
    const format = await this.#work('export', directory);
    return fresh => {
      const published = fresh.builds[buildId];
      renameSync(join(directory, 'output.mp4'), this.#path(id, 'revisions', revisionId, 'builds', buildId, 'output.mp4'));
      published.export = { jobId: job.jobId, animationSha256: build.animationSha256, format };
      fresh.state = 'export_ready';
      return { animationSha256: build.animationSha256, format, links: artifactLinks(id, fresh.revisions[revisionId], published) };
    };
  }
}
