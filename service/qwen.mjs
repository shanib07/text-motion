import { readFile } from 'node:fs/promises';
import { ServiceError } from './contract.mjs';
import { requestsForma } from './forma-scene.mjs';

const model = 'qwen4-max';
const guidance = ['full-scene.md', 'saas-animation/style-rules.md'];
const directGeneration = 'Build the motion graphic requested by Generate Video. Plan the shots internally and return the finished scene in this response. The host checks and exports it. Implement any character articulation inside the HTML.';

export function qwenProvider({ apiKey, workspace, send = fetch } = {}) {
  if (!apiKey?.trim() || !/^[a-z0-9-]+$/.test(workspace ?? '')) {
    throw new ServiceError(500, 'qwen_setup', 'Run npm run setup:qwen on the Mac to enter your Model Studio workspace ID and API key.');
  }
  const endpoint = `https://${workspace}.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1/chat/completions`;
  let instructions;
  let formaGuide;

  return async function generateScene({ brief, exactCopy, assets, previousHtml, diagnostics }) {
    instructions ??= directGeneration + '\n\n' + (await Promise.all(guidance.map(name =>
      readFile(new URL(`./prompts/${name}`, import.meta.url), 'utf8')))).join('\n\n');
    let systemPrompt = instructions;
    if (requestsForma(brief)) {
      formaGuide ??= await readFile(new URL('./prompts/saas-animation/forma.md', import.meta.url), 'utf8');
      systemPrompt += '\n\n' + formaGuide;
    }
    const input = {
      brief, exactCopy, assets: assets.map(({ index, name, width, height }) => ({ index, name, width, height })),
      previousHtml, diagnostics,
    };
    const content = [{ type: 'text', text: JSON.stringify(input) }, ...assets.map(({ bytes }) => ({
      type: 'image_url', image_url: { url: `data:image/png;base64,${bytes.toString('base64')}` },
    }))];
    let response;
    const signal = AbortSignal.timeout(240000);
    try {
      response = await send(endpoint, {
        method: 'POST',
        headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
        redirect: 'error',
        signal,
        body: JSON.stringify({
          model, enable_thinking: true,
          messages: [{ role: 'system', content: systemPrompt }, { role: 'user', content }],
        }),
      });
    } catch (error) {
      if (signal.aborted || error.name === 'TimeoutError') {
        throw new ServiceError(504, 'qwen_timeout', 'Qwen took too long to finish the scene.', true);
      }
      throw new ServiceError(502, 'qwen_connection', 'The Mac could not connect to Qwen.', true);
    }
    if (!response.ok) {
      if ([401, 403, 404].includes(response.status)) {
        throw new ServiceError(502, 'qwen_access', 'Check the workspace ID, API key, and Qwen4 Max access in Model Studio.');
      }
      if (response.status === 429) throw new ServiceError(503, 'qwen_rate_limit', 'Qwen is rate limited. Try again shortly.', true);
      if (response.status === 402) throw new ServiceError(502, 'qwen_billing', 'Check your Model Studio quota or credits.');
      throw new ServiceError(502, 'qwen_request', 'Qwen could not complete the scene request.', response.status >= 500);
    }
    const result = await response.json().catch(error => {
      if (signal.aborted || error.name === 'TimeoutError') {
        throw new ServiceError(504, 'qwen_timeout', 'Qwen took too long to finish the scene.', true);
      }
      throw new ServiceError(502, 'qwen_response', 'Qwen did not finish sending a readable response.', true);
    });
    const choice = result?.choices?.[0];
    if (choice?.finish_reason === 'length') {
      throw new ServiceError(502, 'qwen_incomplete', 'Qwen ran out of room before finishing the HTML. Use fewer secondary effects and return a smaller complete scene.', true);
    }
    if (choice?.finish_reason === 'content_filter') {
      throw new ServiceError(422, 'qwen_declined', 'Qwen could not generate a scene for this brief.');
    }
    return sceneDocument(choice?.message?.content);
  };
}

function sceneDocument(content) {
  const source = typeof content === 'string' ? content.trim() : '';
  const start = source.search(/<!doctype\s+html\s*>/i);
  const end = source.toLowerCase().lastIndexOf('</html>');
  if (start >= 0 && end > start && end - start <= 1024 * 1024) return source.slice(start, end + 7);
  throw new ServiceError(422, 'invalid_scene_html', 'Qwen did not return a complete HTML scene.', true);
}
