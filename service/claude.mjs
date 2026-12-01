import { readFile } from 'node:fs/promises';
import { animationCandidate, copyRanges } from './provider.mjs';
import { CLIP, ServiceError } from './contract.mjs';
import { validateSceneCode } from './scene-code.mjs';

export const CLAUDE_MODEL = 'claude-opus-5-5';
const anthro = { origin: 'https://api.anthropic.com', version: '2026-10-21', setup: 'claude', dashboard: 'the Claude Console' };
const opustokens = { origin: 'https://api-router.opustokens.workers.dev', version: '2023-06-01', setup: 'opustokens', dashboard: 'OpusTokens' };
const prompt = name => readFile(new URL(`./prompts/${name}.md`, import.meta.url), 'utf8');

function object(properties) {
  return { type: 'object', properties, required: Object.keys(properties), additionalProperties: false };
}

const text = { type: 'string' };
const storyboardSchema = object({ beats: { type: 'array', items: object({
  endMs: { type: 'integer' }, copy: text, anchorY: { type: 'number' }, background: text,
  foreground: text, accent: text, motionNote: text, transitionNote: text,
}) } });
const animationSchema = object({ scene: text });

async function readMessageStream(response) {
  const decoder = new TextDecoder();
  const content = [];
  let stopReason;
  let pending = '';
  let bytes = 0;
  const incomplete = () => new ServiceError(502, 'claude_incomplete', 'The gateway did not complete the response. Try again.', true);

  for await (const chunk of response.body) {
    bytes += chunk.byteLength;
    if (bytes > 1024 * 1024) throw incomplete();
    pending += decoder.decode(chunk, { stream: true });
    let lineEnd;
    while ((lineEnd = pending.indexOf('\n')) !== -1) {
      const line = pending.slice(0, lineEnd).trimEnd();
      pending = pending.slice(lineEnd + 1);
      if (!line.startsWith('data:')) continue;
      const event = JSON.parse(line.slice(5));
      if (event.type === 'error') throw incomplete();
      if (event.content_block?.type === 'text') content.push(event.content_block.text);
      if (event.delta?.type === 'text_delta') content.push(event.delta.text);
      if (event.type === 'message_delta' && event.delta?.stop_reason) stopReason = event.delta.stop_reason;
      if (event.type === 'message_stop') {
        if (!stopReason) throw incomplete();
        return { stop_reason: stopReason, content: [{ type: 'text', text: content.join('') }] };
      }
    }
  }
  throw incomplete();
}

async function providerError(response, { setup, dashboard }) {
  const { status } = response;
  if (status === 401) return new ServiceError(502, 'claude_auth', `${dashboard} rejected the credential. Run npm run setup:${setup} again, then restart the service.`);
  if (status === 403 || status === 404) return new ServiceError(502, 'claude_access', `Check access to Claude Opus 5.5 in ${dashboard}.`);
  if (status === 429) return new ServiceError(503, 'claude_rate_limit', 'Claude is rate-limited. Wait a moment and try again.', true);
  if (status >= 500) return new ServiceError(503, 'claude_unavailable', 'Claude is temporarily unavailable. Try again shortly.', true);
  const error = await response.json().catch(() => null);
  if (status === 402 || /credit balance|billing|payment required/i.test(error?.error?.message ?? '')) {
    return new ServiceError(502, 'claude_billing', `Check the API credit balance and billing in ${dashboard}.`);
  }
  return new ServiceError(502, 'claude_request', 'Claude could not accept the request. Check the service setup.');
}

export function claudeProvider({ apiKey, send = fetch } = {}) {
  if (typeof apiKey !== 'string' || !/^sk-ant-[A-Za-z0-9_-]+$/.test(apiKey)) {
    throw new ServiceError(500, 'claude_key_missing', 'Run npm run setup:claude to enter your Claude API key, then start the service again.');
  }
  return messagesProvider(apiKey, anthro, send);
}

export function opusTokensProvider({ token, send = fetch } = {}) {
  if (typeof token !== 'string' || !/^sk-[A-Za-z0-9_-]+$/.test(token) || token.startsWith('sk-ant-')) {
    throw new ServiceError(500, 'opustokens_key_missing', 'Run npm run setup:opustokens to enter your gateway token, then start the service again.');
  }
  return messagesProvider(token, opustokens, send);
}

export function configuredClaudeProvider(mode) {
  if (mode === 'claude') return claudeProvider({ apiKey: process.env.ANTHROPIC_API_KEY });
  if (mode === 'opustokens') return opusTokensProvider({ token: process.env.OPUSTOKENS_AUTH_TOKEN });
  throw new Error('Set MOTION_PROVIDER to claude or opustokens for model access.');
}

function messagesProvider(token, settings, send) {
  const gateway = settings === opustokens;

  async function request(path, payload) {
    let response;
    try {
      response = await send(`${settings.origin}${path}`, {
        method: payload ? 'POST' : 'GET',
        headers: {
          Authorization: `Bearer ${token}`, 'anthropic-version': settings.version, 'Content-Type': 'application/json',
          ...(payload?.stream ? { Accept: 'text/event-stream' } : {}),
        },
        body: payload ? JSON.stringify(payload) : undefined,
        redirect: 'error', signal: AbortSignal.timeout(60000),
      });
    } catch (error) {
      if (error.name === 'TimeoutError') throw new ServiceError(504, 'claude_timeout', 'Claude took too long to respond. Try again.', true);
      throw new ServiceError(502, 'claude_connection', 'The Mac could not reach the Claude API. Try again when connected.', true);
    }
    if (!response.ok) throw await providerError(response, settings);
    try {
      if (payload?.stream && response.headers.get('content-type')?.includes('text/event-stream')) {
        return await readMessageStream(response);
      }
      return await response.json();
    } catch (error) {
      if (error instanceof ServiceError) throw error;
      if (error.name === 'AbortError' || error.name === 'TimeoutError') {
        throw new ServiceError(504, 'claude_timeout', 'Claude took too long to respond. Try again.', true);
      }
      throw new ServiceError(502, 'claude_response', 'Claude returned an unreadable response. Try again.', true);
    }
  }

  async function generate(instructions, input, schema, effort) {
    const system = gateway
      ? `${instructions}\n\nReturn only a JSON object conforming to this schema.\n${JSON.stringify(schema)}`
      : instructions;
    const response = await request(gateway ? '/v1/messages?beta=true' : '/v1/messages', {
      model: CLAUDE_MODEL,
      max_tokens: 4096,
      system,
      messages: [{ role: 'user', content: JSON.stringify(input) }],
      ...(gateway ? { stream: true } : { output_config: { effort, format: { type: 'json_schema', schema } } }),
    });
    if (response?.stop_reason === 'refusal') {
      throw new ServiceError(422, 'claude_declined', 'Claude could not generate this result. Try revising the brief or storyboard.');
    }
    if (response?.stop_reason !== 'end_turn') {
      throw new ServiceError(502, 'claude_incomplete', 'Claude returned an incomplete result. Try again.', true);
    }
    const answer = Array.isArray(response.content)
      ? response.content.filter(block => block?.type === 'text').map(block => block.text).join('').trim()
      : '';
    // The gateway can relay an upstream 429 as a successful stream with a plain-text retry message.
    if (gateway && /^429\s+(?:重试|retry|too many requests)[.!。]?$/i.test(answer.replace(/\p{Cf}/gu, '').trim())) {
      throw new ServiceError(503, 'claude_rate_limit', 'OpusTokens is rate-limited. Wait a moment and try again.', true);
    }
    try {
      const fenced = gateway ? /^```(?:json)?[ \t]*\r?\n([\s\S]*?)\r?\n```$/i.exec(answer) : null;
      return JSON.parse(fenced?.[1] ?? answer);
    } catch {
      throw new ServiceError(502, 'claude_response', 'Claude did not return the required structured result. Try again.', true);
    }
  }

  return {
    async checkAccess() {
      const result = await request(gateway ? '/v1/models' : `/v1/models/${CLAUDE_MODEL}`);
      const available = gateway
        ? Array.isArray(result?.data) && result.data.some(model => model?.id === CLAUDE_MODEL)
        : result?.id === CLAUDE_MODEL;
      if (!available) throw new ServiceError(502, 'claude_access', `Could not verify access to Claude Opus 5.5 in ${settings.dashboard}.`);
    },

    async generateStoryboard({ brief, style, exactCopy, revisionNotes, previousPlan }) {
      const ranges = exactCopy === undefined ? null : copyRanges(exactCopy);
      const bytes = ranges && Buffer.from(exactCopy);
      const exactCopyBeats = ranges?.map(({ start, end }) => bytes.subarray(start, end).toString('utf8'));
      const response = await generate(await prompt('storyboard'), { brief, style, exactCopyBeats, revisionNotes, previousPlan }, storyboardSchema, 'low');
      if (!Array.isArray(response?.beats) || response.beats.length !== 5 ||
          response.beats.some(beat => !beat || typeof beat !== 'object')) {
        throw new ServiceError(422, 'invalid_plan', 'Claude must return exactly five storyboard beats. Try again.', true);
      }
      if (!ranges && (typeof response.beats[4].copy !== 'string' || !response.beats[4].copy.trim())) {
        throw new ServiceError(422, 'invalid_plan', 'Claude did not supply a closing title. Try revising the brief.', true);
      }
      let startMs = 0;
      const beats = response.beats.map((beat, index) => {
        const { endMs, copy, anchorY, background, foreground, accent, motionNote, transitionNote } = beat;
        const result = {
          number: index + 1, startMs, endMs, stillAtMs: startMs + 900,
          ...(ranges ? { copyRange: ranges[index] } : { copy }),
          layout: { anchorY, background, foreground, accent },
          motion: { kind: 'word_rise', note: motionNote },
          transition: index === 4 ? null : { kind: 'carry', durationMs: 350, note: transitionNote },
        };
        startMs = endMs;
        return result;
      });
      return { beats };
    },

    async generateAnimation({ approvedStoryboard, renderContract, repairDiagnostics }) {
      if (approvedStoryboard.durationMs !== CLIP.durationMs) throw new Error('Invalid approved duration');
      const response = await generate(await prompt('animation'), { approvedStoryboard, renderContract, repairDiagnostics }, animationSchema, 'medium');
      const scene = validateSceneCode(response?.scene);
      const wrapper = await readFile(new URL('./templates/claude-scene.js', import.meta.url), 'utf8');
      return animationCandidate(`${scene}\n${wrapper}`);
    },
  };
}
