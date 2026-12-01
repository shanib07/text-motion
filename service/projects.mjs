import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import {
  lstatSync, mkdirSync, readFileSync, readdirSync, realpathSync, renameSync, rmSync, writeFileSync,
} from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { CLIP, ID, SHA256, ServiceError, resolveShotPlan, sha256, validateInputs } from './contract.mjs';
import { animationHtml, mockProvider, storyboardHtml } from './provider.mjs';

const renderer = fileURLToPath(new URL('./render.mjs', import.meta.url));
const busyStates = new Set(['storyboarding', 'revising', 'building', 'exporting']);
const repairableSceneErrors = new Set([
  'invalid_scene', 'invalid_animation', 'invalid_render_contract', 'invalid_render_copy',
  'invalid_frames', 'invalid_scene_geometry', 'animation_error', 'claude_incomplete',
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
  const links = { storyboard: `${revisionUrl}/storyboard.html` };
  if (build) {
    const buildUrl = `${revisionUrl}/builds/${build.id}`;
    links.animation = `${buildUrl}/animation.html`;
    if (build.export) links.mp4 = `${buildUrl}/output.mp4`;
  }
  return links;
}

function runWorker(mode, directory) {
  const duration = mode === 'export' ? 300000 : 30000;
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
  #replays = new Map();
  #renderQueue = Promise.resolve();

  constructor(root, { mode = 'mock', claude } = {}) {
    this.#mode = mode;
    this.#claude = claude;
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
    project.state = { storyboard: 'storyboarding', revision: 'revising', build: 'building', export: 'exporting' }[kind];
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
    const project = {
      id: randomUUID(), mode: this.#mode, inputs, state: null, activeJobId: null,
      currentRevisionId: null, currentBuildId: null, revisions: {}, approvals: {}, builds: {}, jobs: {}, replays: [],
    };
    mkdirSync(this.#path(project.id), { mode: 0o700 });
    return this.#enqueue(project, 'storyboard', { revisionId: randomUUID() }, replay);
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

  build(projectId, revisionId, { storyboardSha256 }, replay) {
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
    return this.#enqueue(project, 'build', { revisionId, buildId: randomUUID(), useLocalMotion }, replay);
  }

  export(projectId, revisionId, buildId, replay) {
    const project = this.#load(projectId);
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
      motionSource: build?.motionSource,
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
    const next = this.#renderQueue.then(() => runWorker(mode, directory));
    this.#renderQueue = next.catch(() => {});
    return next;
  }

  #active(projectId, job) {
    const fresh = this.#load(projectId);
    const active = fresh.jobs[job.jobId];
    const revisionMatches = job.kind === 'storyboard' ||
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
      build: 'build_failed', export: 'preview_ready' }[job.kind];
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
      const publish = job.kind === 'storyboard' || job.kind === 'revision'
        ? await this.#storyboard(project, job, directory)
        : job.kind === 'build' ? await this.#build(project, job, directory) : await this.#export(project, job, directory);
      const fresh = this.#active(projectId, job);
      if (!fresh) return;
      const result = publish(fresh);
      Object.assign(fresh.jobs[jobId], { status: 'succeeded', phase: 'complete', result });
      fresh.activeJobId = null;
      this.#save(fresh);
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

  async #storyboard(project, job, directory) {
    const { id, inputs } = project;
    const { revisionId, baseRevisionId, notes } = job;
    const previousPlan = baseRevisionId && JSON.parse(readFileSync(this.#path(id, 'revisions', baseRevisionId, 'shot-plan.json'), 'utf8'));
    this.#phase(id, job, 'generating_storyboard');
    const plan = resolveShotPlan(await this.#provider(project).generateStoryboard({
      ...inputs, revisionNotes: notes, previousPlan,
    }), inputs.exactCopy);
    const html = await storyboardHtml(plan);
    writeFileSync(join(directory, 'storyboard.html'), html);
    this.#phase(id, job, 'validating_storyboard');
    await this.#work('storyboard', directory);
    return fresh => {
      const destination = this.#path(id, 'revisions', revisionId);
      mkdirSync(destination, { recursive: true });
      const planPath = join(destination, 'shot-plan.json');
      atomicJson(planPath, plan);
      renameSync(join(directory, 'storyboard.html'), join(destination, 'storyboard.html'));
      const revision = { id: revisionId, baseRevisionId, notes,
        storyboardSha256: sha256(html), planSha256: sha256(readFileSync(planPath)) };
      fresh.revisions[revisionId] = revision;
      fresh.currentRevisionId = revisionId;
      fresh.currentBuildId = null;
      fresh.state = 'awaiting_approval';
      return { storyboardSha256: revision.storyboardSha256, links: artifactLinks(id, revision) };
    };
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
    return fresh => {
      const destination = this.#path(id, 'revisions', revisionId, 'builds', buildId);
      mkdirSync(destination, { recursive: true });
      renameSync(join(directory, 'animation.html'), join(destination, 'animation.html'));
      const build = { id: buildId, revisionId, storyboardSha256: approval.storyboardSha256, animationSha256: sha256(html), motionSource };
      fresh.builds[buildId] = build;
      fresh.currentBuildId = buildId;
      fresh.state = 'preview_ready';
      return { animationSha256: build.animationSha256, motionSource, links: artifactLinks(id, fresh.revisions[revisionId], build) };
    };
  }

  async #export(project, job, directory) {
    const { id } = project;
    const { revisionId, buildId } = job;
    const build = project.builds[buildId];
    const html = readFileSync(this.#path(id, 'revisions', revisionId, 'builds', buildId, 'animation.html'));
    if (sha256(html) !== build.animationSha256) throw conflict('animation_changed', 'The stored animation does not match the validated build.');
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
