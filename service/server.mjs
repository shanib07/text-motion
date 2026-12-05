import { createReadStream } from 'node:fs';
import { stat } from 'node:fs/promises';
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';
import { ServiceError, sha256 } from './contract.mjs';
import { Projects } from './projects.mjs';
import { configuredClaudeProvider } from './claude.mjs';
import { qwenProvider } from './qwen.mjs';
import { maxCreateBody } from './motion.mjs';

const HOST = '127.0.0.1';
const PORT = Number(process.env.PORT ?? 8787);
const DATA = process.env.MOTION_DATA_DIR ?? fileURLToPath(new URL('./data', import.meta.url));
const mode = process.env.MOTION_PROVIDER ?? 'mock';
const modeLabels = new Map([['mock', 'mock'], ['claude', 'Claude'], ['opustokens', 'Claude via OpusTokens'], ['qwen', 'Qwen4 Max']]);

function json(response, status, body) {
  response.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
  response.end(JSON.stringify(body));
}

async function requestBody(request, limit = 32 * 1024) {
  let size = 0;
  const chunks = [];
  for await (const chunk of request) {
    size += chunk.length;
    if (size <= limit) chunks.push(chunk);
  }
  if (size > limit) throw new ServiceError(400, 'request_too_large', 'The request is too large.');
  if (size === 0) return {};
  if (request.headers['content-type']?.split(';')[0].trim() !== 'application/json') {
    throw new ServiceError(400, 'expected_json', 'Send the request body as application/json.');
  }
  try {
    const body = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    if (body && typeof body === 'object' && !Array.isArray(body)) return body;
  } catch {
    // A single response covers invalid JSON and unsupported JSON values.
  }
  throw new ServiceError(400, 'invalid_json', 'Send a JSON object.');
}

async function sendArtifact(response, path, name) {
  const type = name === 'output.mp4' ? 'video/mp4' : 'text/html; charset=utf-8';
  const details = await stat(path);
  if (!details.isFile()) throw new ServiceError(404, 'not_found', 'The requested artifact is unavailable.');
  response.writeHead(200, { 'Content-Type': type, 'Content-Length': details.size });
  const stream = createReadStream(path);
  stream.on('error', error => response.destroy(error));
  response.on('close', () => stream.destroy());
  stream.pipe(response);
}

function mutation(projects, route, body, replay) {
  const [, projectId, group, revisionId, builds, buildId, action] = route;
  if (route.length === 1) return projects.create(body, replay);
  if (route.length === 3 && group === 'revisions') return projects.revise(projectId, body, replay);
  if (group === 'revisions' && builds === 'builds') {
    if (route.length === 5) return projects.build(projectId, revisionId, body, replay);
    if (route.length === 7 && action === 'export') return projects.export(projectId, revisionId, buildId, replay);
  }
  throw new ServiceError(404, 'not_found', 'This operation is unavailable.');
}

function read(projects, response, route) {
  const [, projectId, group, revisionId, artifact, buildId, name] = route;
  if (route.length === 1) return json(response, 200, { directVideo: mode === 'qwen' });
  if (route.length === 2) return json(response, 200, projects.snapshot(projectId));
  if (route.length === 4 && group === 'jobs') return json(response, 200, projects.job(projectId, revisionId));
  if (group === 'revisions') {
    if (route.length === 5 && artifact === 'storyboard.html') {
      return sendArtifact(response, projects.artifact(projectId, revisionId, undefined, artifact), artifact);
    }
    if (route.length === 7 && artifact === 'builds' && ['animation.html', 'output.mp4'].includes(name)) {
      const path = projects.artifact(projectId, revisionId, buildId, name);
      if (name === 'animation.html' && projects.snapshot(projectId).mode === 'qwen') {
        response.setHeader('Content-Disposition', 'attachment; filename="animation.html"');
      }
      return sendArtifact(response, path, name);
    }
  }
  throw new ServiceError(404, 'not_found', 'This route is unavailable.');
}

let projects;
const server = createServer(async (request, response) => {
  response.setHeader('Cache-Control', 'no-store');
  response.setHeader('X-Content-Type-Options', 'nosniff');
  try {
    const host = `${HOST}:${server.address().port}`;
    if (request.headers.host !== host) throw new ServiceError(400, 'invalid_host', 'Use the local service address.');
    const path = new URL(request.url, `http://${host}`).pathname;
    const route = path.split('/').slice(1);
    if (route[0] !== 'projects') throw new ServiceError(404, 'not_found', 'This route is unavailable.');
    if (request.method === 'GET') return await read(projects, response, route);
    if (request.method !== 'POST') throw new ServiceError(405, 'method_not_allowed', 'Use GET or POST for this API.');
    const key = request.headers['idempotency-key'];
    if (typeof key !== 'string' || !/^[a-zA-Z0-9._-]{1,128}$/.test(key)) {
      throw new ServiceError(400, 'missing_idempotency_key', 'Supply an Idempotency-Key for this request.');
    }
    const body = await requestBody(request, route.length === 1 ? maxCreateBody : undefined);
    const fingerprint = sha256(`${path}\n${JSON.stringify(body)}`);
    const result = projects.replay(key, fingerprint) ?? mutation(projects, route, body, { key, fingerprint });
    return json(response, result.status, result.body);
  } catch (error) {
    if (response.headersSent) {
      response.destroy();
      return;
    }
    if (error.code === 'ENOENT') return json(response, 404, { error: { code: 'not_found', message: 'The requested artifact is unavailable.', retryable: false } });
    if (error instanceof ServiceError) {
      return json(response, error.status, { error: { code: error.code, message: error.message, retryable: error.retryable } });
    }
    console.error(error.message);
    return json(response, 500, { error: { code: 'internal_error', message: 'The local service could not complete the request.', retryable: true } });
  }
});

server.on('error', error => { console.error(error.message); process.exitCode = 1; });
try {
  if (!modeLabels.has(mode)) throw new Error('Set MOTION_PROVIDER to mock, claude, opustokens or qwen.');
  const claude = ['claude', 'opustokens'].includes(mode) ? configuredClaudeProvider(mode) : undefined;
  const qwen = mode === 'qwen'
    ? qwenProvider({ apiKey: process.env.DASHSCOPE_API_KEY, workspace: process.env.DASHSCOPE_WORKSPACE_ID }) : undefined;
  server.listen(PORT, HOST, () => {
    try {
      projects = new Projects(DATA, { mode, claude, qwen });
      console.log(`Text Motion ${modeLabels.get(mode)} service listening at http://${HOST}:${server.address().port}`);
    } catch (error) {
      console.error(error.message);
      process.exitCode = 1;
      server.close();
    }
  });
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
