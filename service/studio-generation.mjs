import { createServer } from 'node:http';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { pathToFileURL } from 'node:url';

const route = '/editrr/generate';
const payloadLimit = 13 * 1024 * 1024;
const imageLimit = Math.ceil(2 * 1024 * 1024 / 3) * 4;
const systemLimit = 512 * 1024;
const textLimit = 3 * 1024 * 1024;
const audioPromptPrefixes = ['Design a sound effects pass', 'Plan narration', 'Shorten this one voiceover line'];

class ServiceError extends Error {
  constructor(status) {
    super('Invalid generation request');
    this.status = status;
  }
}

function respond(res, status) {
  res.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify({ error: status === 429 ? 'Generation is busy. Try again later.' : 'Generation request unavailable.' }));
}

async function readRequest(req) {
  let size = 0;
  const chunks = [];
  for await (const chunk of req.iterator({ destroyOnReturn: false })) {
    size += chunk.length;
    if (size > payloadLimit) throw new ServiceError(413);
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks, size).toString());
  } catch {
    throw new ServiceError(400);
  }
}

function makeProviderRequest(input) {
  const { operation, messages } = input ?? {};
  const audio = operation === 'audio';
  if ((operation !== 'composition' && !audio) || !Array.isArray(messages) || messages.length !== 2) {
    throw new ServiceError(400);
  }
  const [system, user] = messages;
  if (system?.role !== 'system' || typeof system.content !== 'string' || system.content.length > systemLimit ||
      user?.role !== 'user' || !Array.isArray(user.content) || user.content.length < 1 ||
      user.content.length > (audio ? 1 : 5)) throw new ServiceError(400);

  const isExpectedPrompt = audio ? audioPromptPrefixes.some(prefix => system.content.startsWith(prefix)) :
    system.content.startsWith('You are HyperMotion in Text Motion for iPhone.');
  if (!isExpectedPrompt) throw new ServiceError(400);

  const [description, ...images] = user.content;
  if (description?.type !== 'text' || typeof description.text !== 'string' ||
      !description.text.length || description.text.length > textLimit) throw new ServiceError(400);
  const content = [{ type: 'text', text: description.text }];
  for (const image of images) {
    const url = image?.image_url?.url;
    if (image?.type !== 'image_url' || typeof url !== 'string' || url.length > imageLimit + 22 ||
        !/^data:image\/png;base64,[a-zA-Z0-9+/]+={0,2}$/.test(url)) throw new ServiceError(400);
    content.push({ type: 'image_url', image_url: { url } });
  }

  return {
    model: audio ? 'qwen3.8-max' : 'qwen4-max',
    enable_thinking: !audio,
    stream: true,
    messages: [{ role: 'system', content: system.content }, { role: 'user', content }],
  };
}

export function studioGeneration({ apiKey, workspace, send = fetch, dailyLimit = 80, concurrency = 4 }) {
  if (!/^[!-~]+$/.test(apiKey ?? '') || !/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(workspace ?? '') || workspace.length > 63) {
    throw new Error('Set DASHSCOPE_API_KEY and DASHSCOPE_WORKSPACE_ID in the generation service environment.');
  }
  if (![dailyLimit, concurrency].every(value => Number.isSafeInteger(value) && value > 0)) {
    throw new Error('Set positive integer values for the generation request limits.');
  }

  const endpoint = `https://${workspace}.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1/chat/completions`;
  let active = 0;
  let count = 0;
  let day = '';

  return async function handleGeneration(req, res) {
    if (req.url !== route) return respond(res, 404);
    if (req.method !== 'POST') return respond(res, 405);
    if (!req.headers['content-type']?.toLowerCase().startsWith('application/json')) return respond(res, 415);
    if (Number(req.headers['content-length']) > payloadLimit) return respond(res, 413);
    if (active >= concurrency) return respond(res, 429);

    active += 1;
    const controller = new AbortController();
    const cancel = () => controller.abort();
    const timeout = AbortSignal.timeout(24 * 60 * 1000);
    res.once('close', cancel);
    try {
      const request = makeProviderRequest(await readRequest(req));
      const today = new Date().toISOString().slice(0, 10);
      if (day !== today) {
        day = today;
        count = 0;
      }
      if (count >= dailyLimit) return respond(res, 429);
      count += 1;

      const response = await send(endpoint, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${apiKey}`,
          'Content-Type': 'application/json',
          Accept: 'text/event-stream',
        },
        redirect: 'error',
        signal: AbortSignal.any([controller.signal, timeout]),
        body: JSON.stringify(request),
      });
      if (!response.ok || !response.body || !response.headers.get('content-type')?.includes('text/event-stream')) {
        await response.body?.cancel();
        return respond(res, response.status === 429 ? 429 : 502);
      }
      res.writeHead(200, {
        'Content-Type': 'text/event-stream',
        'Cache-Control': 'no-store, no-transform',
        'X-Accel-Buffering': 'no',
      });
      res.flushHeaders();
      await pipeline(Readable.fromWeb(response.body), res, { signal: controller.signal });
    } catch (error) {
      if (res.destroyed) return;
      if (res.headersSent) res.destroy();
      else respond(res, error instanceof ServiceError ? error.status : timeout.aborted ? 504 : 502);
    } finally {
      res.off('close', cancel);
      active -= 1;
    }
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const host = process.env.EDITRR_HOST ?? '127.0.0.1';
  const port = Number(process.env.PORT ?? 8789);
  const server = createServer(studioGeneration({
    apiKey: process.env.DASHSCOPE_API_KEY,
    workspace: process.env.DASHSCOPE_WORKSPACE_ID,
    dailyLimit: Number(process.env.EDITRR_DAILY_REQUEST_LIMIT ?? 80),
    concurrency: Number(process.env.EDITRR_MAX_CONCURRENT_REQUESTS ?? 4),
  }));
  server.listen(port, host, () => console.log(`Flow Motion generation listening on ${host}:${port}`));
}
