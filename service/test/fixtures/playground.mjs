import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { createServer } from 'node:http';
import { formaScene } from './forma-scene.mjs';

const port = Number(process.env.TEXT_MOTION_PLAYGROUND_TEST_PORT ?? 18893);
const initialBoard = {
  title: 'Live Playground fixture',
  duration: 5,
  shots: [{
    start: 0, end: 5, copy: 'Five finishes', composition: 'Centered product finish',
    motion: 'Sweep across the finishes', transition: 'Hold the last finish',
    stillSVG: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1080 1920"><rect width="1080" height="1920" fill="#643af7"/></svg>',
  }],
};
const revisedBoard = {
  ...initialBoard,
  shots: [{ ...initialBoard.shots[0], transition: 'Revised closing hold' }],
};
const html = ' ```html\n' + `<!DOCTYPE html><html><head><title>Fixture animation</title>
<meta name="viewport" content="width=1080,initial-scale=1">
<style>html,body{width:100%;height:100%;overflow:hidden;background:#000}canvas{display:block;width:1080px;height:1920px}</style>
<script type="importmap">{"imports":{}}</script></head><body>
<canvas id="c" width="1080" height="1920"></canvas>
<script>
window.TOTAL = 5;
window.ready = Promise.resolve();
window.renderAt = time => {
  const context = document.querySelector('canvas').getContext('2d');
  context.fillStyle = 'hsl(' + (time * 50) + ' 60% 45%)';
  context.fillRect(0, 0, 1080, 1920);
};
</script></body></html>` + '\n```';
const issuedBoards = new Map();
let editableBuilds = 0;
const hyperMotionHTML = readFileSync(new URL('./hypermotion/index.html', import.meta.url), 'utf8');
const skillRoot = new URL('../../../app/HyperFramesSkill/', import.meta.url);
const skillPaths = ['SKILL.md', ...readdirSync(new URL('references/', skillRoot), { recursive: true })
  .filter(path => path.endsWith('.md')).map(path => 'references/' + path).sort()];
const skillSections = skillPaths.map(path =>
  `----- skills/hyperframes/${path} -----\n${readFileSync(new URL(path, skillRoot), 'utf8')}`);
const hyperMotionRequests = new Map();

function hyperMotionResponse(body, inputs, res) {
  assert.ok(['qwen4-max', 'qwen/qwen3.8-max:free'].includes(body.model));
  const system = body.messages[0].content;
  assert.ok(system.endsWith(skillSections.join('\n\n')), 'Send every upstream document verbatim, in path order');
  assert.equal(inputs.approvedStoryboard, undefined);
  assert.equal(inputs.previousStoryboard, undefined);
  assert.equal(body.messages[1].content.length, inputs.assets.length + 1);
  inputs.assets.forEach((asset, index) => {
    assert.equal(asset.index, index);
    assert.equal(asset.path, `assets/reference-${index + 1}.png`);
    assert.match(body.messages[1].content[index + 1].image_url.url, /^data:image\/png;base64,/);
  });
  const { previousHtml, diagnostics, ...original } = inputs;
  const originalMessage = { ...original, images: body.messages[1].content.slice(1) };
  if (inputs.brief.includes('verbatim')) assert.equal(inputs.exactCopy, 'Café  Motion\nMake it clear.');
  let answer = hyperMotionHTML;
  if (inputs.brief.includes('ordered images')) {
    assert.deepEqual(inputs.assets.map(asset => asset.name), ['hyper-motion-first.png', 'hyper-motion-second.png']);
    assert.notEqual(originalMessage.images[0].image_url.url, originalMessage.images[1].image_url.url);
    answer = answer.replace('</main>', inputs.assets.map((asset, index) =>
      `<img src="${asset.path}" alt="HyperMotion reference ${index + 1}" style="position:absolute;top:1200px;left:${200 + 430 * index}px;width:130px;height:130px">`
    ).join('\n') + '</main>');
  }
  if (inputs.brief.includes('bad root')) answer = answer.replace('data-width="1080"', 'data-width="100"');
  if (inputs.brief.includes('runtime error')) {
    answer = answer.replace('const timeline', 'throw new Error("fixture motion failed");\nconst timeline');
  }
  if (diagnostics) {
    const previous = hyperMotionRequests.get(inputs.brief);
    assert.deepEqual(originalMessage, previous?.message);
    assert.equal(previousHtml, previous?.answer.trimEnd());
    assert.match(diagnostics, /1080 × 1920 HyperFrames root|fixture motion failed|A composition script failed/);
    answer = hyperMotionHTML;
  }
  if (!diagnostics && !inputs.brief.includes('cancel')) {
    assert.equal(hyperMotionRequests.has(inputs.brief), false, 'A complete generation needs only one request');
  }
  hyperMotionRequests.set(inputs.brief, { message: originalMessage, answer });
  res.writeHead(200, { 'Content-Type': 'text/event-stream', 'x-request-id': 'playground-hypermotion' });
  const write = value => res.write(`data: ${JSON.stringify(value)}\n\n`);
  write({ choices: [{ delta: { reasoning_content: 'Fixture HyperMotion reasoning' } }] });
  write({ choices: [{ delta: { content: answer.slice(0, 80) } }] });
  setTimeout(() => {
    if (res.destroyed) return;
    write({ choices: [{ delta: { content: answer.slice(80) }, finish_reason: 'stop' }] });
    write({ choices: [], usage: { prompt_tokens: 16000, completion_tokens: 800, total_tokens: 16800 } });
    res.end('data: [DONE]\n\n');
  }, inputs.brief.includes('cancel') ? 5_000 : 100);
}

createServer(async (req, res) => {
  assert.equal(req.method, 'POST');
  assert.equal(req.url, '/chat/completions');
  assert.equal(req.headers.authorization, 'Bearer sk-text-motion-ui-fixture');
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const body = JSON.parse(Buffer.concat(chunks));
  const inputs = JSON.parse(body.messages[1].content[0].text);
  const streams = ['moonshotai/kimi-k3.1-pro', 'stepfun-ai/step-5-preview', 'qwen4-max', 'qwen/qwen3.8-max:free'].includes(body.model);
  assert.equal(req.headers.accept, streams ? 'text/event-stream' : 'application/json');
  if (body.messages[0].content.startsWith('You are HyperMotion')) return hyperMotionResponse(body, inputs, res);
  if (inputs.brief.includes('Qwen4 test')) {
    assert.equal(body.model, 'qwen4-max');
    assert.equal(body.enable_thinking, true);
    assert.equal(Object.hasOwn(body, 'thinking_budget'), false);
    assert.equal(Object.hasOwn(body, 'max_completion_tokens'), false);
    assert.equal(body.stream, true);
    assert.equal(body.stream_options.include_usage, true);
  }
  if (inputs.brief.includes('Xkiro test')) {
    assert.equal(body.model, 'qwen/qwen3.8-max:free');
    assert.equal(body.stream, true);
    assert.equal(body.stream_options.include_usage, true);
    assert.equal(body.max_tokens, 36000);
    assert.equal(body.reasoning_effort, 'on');
  }
  if (body.model === 'moonshotai/kimi-k3.1-pro') {
    assert.equal(body.stream, true);
    assert.equal(body.stream_options.include_usage, true);
    assert.equal(body.max_tokens, 16384);
    assert.equal(body.seed, 0);
    assert.equal(body.reasoning_effort, 'low');
  }
  if (inputs.brief === 'Playground fixture outage' ||
      (inputs.brief.includes('backup') && body.model === 'moonshotai/kimi-k3.1-pro')) {
    return res.writeHead(503, { 'Content-Type': 'application/json', 'x-request-id': 'playground-outage' })
      .end('{"error":{"code":"fixture_service_unavailable"}}');
  }

  const key = body.model + ':' + inputs.brief;
  const system = body.messages[0].content;
  const editedPromptTest = inputs.brief.startsWith('Editable prompt fixture.');
  const build = inputs.approvedStoryboard !== undefined;
  const usesForma = inputs.brief.includes('Forma flange test');
  const storyboard = usesForma
    ? { ...initialBoard, shots: [{ ...initialBoard.shots[0], requiresComplexMesh: true }] }
    : initialBoard;
  let answer;
  if (build) {
    assert.deepEqual(inputs.approvedStoryboard, issuedBoards.get(key));
    assert.equal(inputs.revisionNotes, undefined);
    assert.equal(system.includes('# Procedural 3D geometry with Forma'), usesForma);
    if (editedPromptTest) {
      assert.doesNotMatch(system, /BOARD-PROMPT-EDIT/);
      if (editableBuilds++ === 0) assert.match(system, /ANIMATION-PROMPT-EDIT/);
      else {
        assert.match(system, /user approved the storyboard/);
        assert.doesNotMatch(system, /ANIMATION-PROMPT-EDIT/);
      }
    } else {
      assert.match(system, /user approved the storyboard/);
    }
    answer = html;
    if (usesForma && inputs.previousHtml) {
      assert.match(inputs.previousHtml, /<title>Fixture animation<\/title>/);
      assert.match(inputs.diagnostics, /missing the Forma program block/);
      assert.match(body.messages[0].content, /Fix the issue in diagnostics/);
      answer = formaScene({ duration: 5 }).replace(
        '<script id="text-motion-forma" type="text/plain">',
        "<SCRIPT TYPE='text/plain' ID=text-motion-forma>",
      ).replace('move(3, -1.2, 2)', 'move(3, -1.2, 2) | mat("test", color=(1,1,1), metalness=0.3)');
      console.log('Verified the Forma retry contains the previous HTML and exact build error.');
    }
    if (inputs.brief.includes('gradient check')) {
      if (inputs.diagnostics) {
        assert.match(inputs.diagnostics, /renderAt\(2\.500s\).*allowed range/);
        assert.match(inputs.previousHtml, /addColorStop\(1\.5/);
      } else {
        answer = html.replace('context.fillRect', `if (time >= 2.5) {
          context.createLinearGradient(0, 0, 20, 0).addColorStop(1.5, 'red');
        }
        context.fillRect`);
      }
    }
    console.log('Verified build uses the reviewed storyboard and original brief.');
  } else {
    if (editedPromptTest) {
      editableBuilds = 0;
      assert.match(system, /BOARD-PROMPT-EDIT/);
      assert.doesNotMatch(system, /ANIMATION-PROMPT-EDIT/);
    } else {
      assert.match(system, /Decide the ending/);
    }
    if (inputs.previousStoryboard) {
      assert.deepEqual(inputs.previousStoryboard, storyboard);
      assert.match(inputs.revisionNotes, /hold/i);
    }
    const board = inputs.previousStoryboard
      ? { ...storyboard, shots: [{ ...storyboard.shots[0], transition: revisedBoard.shots[0].transition }] }
      : storyboard;
    if (inputs.brief.includes('gradient check') && !inputs.diagnostics) {
      answer = JSON.stringify({ ...board, shots: [{ ...board.shots[0], start: 0.1 }] });
    } else {
      if (inputs.brief.includes('gradient check')) {
        assert.match(inputs.diagnostics, /Shot 1 must start at 0\.0 seconds/);
        assert.match(inputs.previousAnswer, /"start":0\.1/);
      }
      issuedBoards.set(key, board);
      answer = JSON.stringify(board);
    }
  }
  const reasoning = build ? 'Fixture build reasoning' : 'Fixture storyboard reasoning';
  let usage = build
    ? { prompt_tokens: 2400, completion_tokens: 1600, total_tokens: 4000,
        completion_tokens_details: { reasoning_tokens: 700 } }
    : { prompt_tokens: 1200, completion_tokens: 800, total_tokens: 2000,
        completion_tokens_details: { reasoning_tokens: 500 }, prompt_tokens_details: { cached_tokens: 100 } };
  const exhausted = inputs.brief.includes('token limit');
  if (exhausted) usage = { prompt_tokens: 1200, completion_tokens: 16384 };
  if (!streams) {
    return res.writeHead(200, { 'Content-Type': 'application/json' })
      .end(JSON.stringify({ choices: [{ message: { content: answer, reasoning_content: reasoning }, finish_reason: 'stop' }], usage }));
  }
  res.writeHead(200, { 'Content-Type': 'text/event-stream', 'x-request-id': 'playground-stream' });
  const event = value => res.write(`data: ${JSON.stringify(value)}\r\n\r\n`);
  const delta = (content, finishReason = null) => event({ choices: [{ delta: { content }, finish_reason: finishReason }] });
  event({ choices: [{ delta: { reasoning_content: reasoning } }] });
  delta(answer.slice(0, 100));
  if (inputs.brief.includes('partial')) return res.end();
  setTimeout(() => {
    delta(exhausted ? '' : answer.slice(100), exhausted ? 'length' : 'stop');
    event({ choices: [], usage });
    res.end('data: [DONE]\r\n\r\n');
  }, 3_000);
}).listen(port, '127.0.0.1', () => console.log(`Playground fixture on ${port}`));
