import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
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
const desktopReferences = new Set([
  'format.md', 'storyboard.md', 'storyboard-format.md', 'plugin-installation.md', 'skill-lifecycle.md',
]);
const skillPaths = ['SKILL.md', ...readdirSync(new URL('references/', skillRoot), { recursive: true })
  .filter(path => path.endsWith('.md') && !desktopReferences.has(path))
  .map(path => 'references/' + path).sort()];
const skillSections = skillPaths.map(path =>
  `----- skills/hyperframes/${path} -----\n${readFileSync(new URL(path, skillRoot), 'utf8')}`);
const hyperMotionRequests = new Map();
const voiceForFixture = '6WwXjDDEMyNmFG95zycZ';
const voiceFixtureKey = 'text-motion-elevenlabs-fixture';
const firstVoiceLine = 'यह उत्पाद गति में है।';
const shorterVoiceLine = 'देखिए, यह चलता है।';
const secondVoiceLine = 'अब नया रंग देखिए।';
const cartesiaVoice = 'db6b0ed5-d5d3-463d-ae85-518a07d3c2b4';
const cartesiaFixtureKey = 'Bearer text-motion-cartesia-fixture';
const cartesiaLines = ['Take a breath.', 'Ready to focus.'];
const cartesiaFitLines = ['An international transaction begins.', 'Routed instantly across borders.'];
const budgetLines = ['Plants use sunlight.', 'Water and carbon dioxide become sugar.', 'Oxygen is released.'];
const denseBudgetLines = [
  ['Photosynthesis.', 0.3, 1.0],
  ['Plants capture light energy from the sun.', 1.2, 3.0],
  ['They take in carbon dioxide and water.', 3.3, 4.8],
  ['Inside the chloroplast, the magic happens.', 5.0, 6.6],
  ['Oxygen is released into the air.', 6.9, 8.1],
  ['And glucose is formed to feed the plant.', 8.4, 9.8],
];
const generatedSpeech = new Map();

function fixtureSpeech(frequency, lead, length) {
  const key = `${frequency}:${lead}:${length}`;
  if (!generatedSpeech.has(key)) {
    const audio = execFileSync('ffmpeg', ['-v', 'error', '-f', 'lavfi', '-i',
      `sine=frequency=${frequency}:sample_rate=24000:duration=${length}`,
      '-af', `adelay=${Math.round(lead * 1000)},apad=pad_dur=0.18`, '-c:a', 'pcm_s16le',
      '-f', 's16le', 'pipe:1']);
    generatedSpeech.set(key, audio);
  }
  return generatedSpeech.get(key);
}

function answerJSON(res, status, data) {
  res.writeHead(status, { 'Content-Type': 'application/json' });
  return res.end(JSON.stringify(data));
}

function answerStream(res, data) {
  res.writeHead(200, { 'Content-Type': 'text/event-stream' });
  res.write(`data: ${JSON.stringify({ choices: [{ delta: { content: JSON.stringify(data) }, finish_reason: 'stop' }] })}\n\n`);
  return res.end('data: [DONE]\n\n');
}

function hyperMotionResponse(body, inputs, res) {
  assert.ok(['qwen4-max', 'qwen/qwen3.8-max:free'].includes(body.model));
  if (body.model === 'qwen4-max') assert.equal(body.enable_thinking, true);
  const system = body.messages[0].content;
  assert.ok(system.endsWith(skillSections.join('\n\n')), 'Send the bundled authoring references in path order');
  assert.doesNotMatch(system, /----- skills\/hyperframes\/references\/(plugin-installation|skill-lifecycle)\.md -----/);
  assert.doesNotMatch(system, /npx hyperframes events --skill=hyperframes|## The HyperFrames desktop app|## dotLottie browser setup/);
  assert.match(system, /The iPhone output rules in this section take priority/);
  const landscape = inputs.brief.includes('landscape export fixture');
  const square = inputs.brief.includes('square export fixture');
  const fullSquare = inputs.brief.includes('full square export fixture');
  const portrait = inputs.brief.includes('portrait export fixture');
  const ratio = landscape ? '16:9' : square ? '1:1' : '9:16';
  const width = landscape ? 1920 : 1080;
  const height = landscape || square ? 1080 : 1920;
  const squareDuration = Number(system.match(/Required app settings: 1:1, 1080 × 1080 pixels, exactly (\d+) seconds\./)?.[1]);
  if (square) assert.ok(squareDuration > 6 && squareDuration < 40);
  const duration = landscape || portrait || inputs.brief.includes('short slot fixture') ? 6
    : square ? squareDuration : inputs.brief.includes('long slot fixture') ? 40 : 10;
  assert.ok(system.includes(`Required app settings: ${ratio}, ${width} × ${height} pixels, exactly ${duration} seconds.`));
  assert.ok(system.includes(`data-duration="${duration}" data-width="${width}" data-height="${height}"`));
  if (landscape || square || portrait) {
    assert.ok(inputs.brief.includes('99-second portrait video'));
    assert.ok(!system.includes('99-second portrait video'), 'Keep the creative brief in the user message');
  }
  assert.equal(inputs.approvedStoryboard, undefined);
  assert.equal(inputs.previousStoryboard, undefined);
  assert.equal(body.messages[1].content.length, inputs.assets.length + 1);
  inputs.assets.forEach((asset, index) => {
    assert.equal(asset.index, index);
    assert.equal(asset.path, `assets/reference-${index + 1}.png`);
    assert.match(body.messages[1].content[index + 1].image_url.url, /^data:image\/png;base64,/);
  });
  const { previousHtml, diagnostics, currentHtml, revisionNotes, ...original } = inputs;
  const originalMessage = { ...original, model: body.model, system, images: body.messages[1].content.slice(1) };
  if (inputs.brief.includes('verbatim')) assert.equal(inputs.exactCopy, 'Café  Motion\nMake it clear.');
  const wrongSquareRatio = square && !fullSquare;
  const returnedDuration = fullSquare ? 6.5 : square ? 5.5 : portrait ? 7 : duration;
  const returnedWidth = wrongSquareRatio ? 1920 : width;
  const returnedHeight = wrongSquareRatio ? 960 : height;
  let composition = hyperMotionHTML.replace('data-duration="10" data-width="1080" data-height="1920"',
    `data-duration="${returnedDuration}" data-width="${returnedWidth}" data-height="${returnedHeight}"`)
    .replace('data-duration="9.4"', `data-duration="${(returnedDuration - 0.6).toFixed(1)}"`);
  if (landscape || square || portrait) {
    // The corner colors make a shifted or clipped snapshot detectable in decoded MP4 frames.
    const markers = [
      ['top:0;left:0', '#ef3030'], ['top:0;right:0', '#21d144'],
      ['bottom:0;left:0', '#256aff'], ['bottom:0;right:0', '#f5dc2e'],
    ].map(([placement, color]) =>
      `<span aria-hidden="true" style="position:absolute;width:12%;height:12%;${placement};background:${color}"></span>`
    ).join('');
    composition = composition.replace('</main>', markers + '</main>');
  }
  let answer = composition;
  if (inputs.brief.includes('voiceover budget fixture')) {
    answer = answer.replace('{"time":3.6,"label":"Final reveal"}',
        '{"time":3.3,"label":"Water and carbon dioxide"},{"time":7.65,"label":"Oxygen release"}');
  }
  if (inputs.brief.includes('ordered images')) {
    assert.deepEqual(inputs.assets.map(asset => asset.name), ['hyper-motion-first.png', 'hyper-motion-second.png']);
    assert.notEqual(originalMessage.images[0].image_url.url, originalMessage.images[1].image_url.url);
    answer = answer.replace('</main>', inputs.assets.map((asset, index) =>
      `<img src="${asset.path}" alt="HyperMotion reference ${index + 1}" style="position:absolute;top:1200px;left:${200 + 430 * index}px;width:130px;height:130px">`
    ).join('\n') + '</main>');
  }
  if (inputs.brief.includes('bad root')) answer = answer.replace('data-composition-id="launch"', '');
  if (inputs.brief.includes('runtime error')) {
    answer = answer.replace('const timeline', 'throw new Error("fixture motion failed");\nconst timeline');
  }
  const previous = hyperMotionRequests.get(inputs.brief);
  let playableAnswer = answer;
  if (revisionNotes) {
    assert.match(system, /When revisionNotes are present, edit the full document in currentHtml/);
    assert.deepEqual(originalMessage, previous?.message);
    assert.equal(currentHtml, previous?.playableAnswer.trimEnd(), 'Send the complete last playable document');
    if (revisionNotes === 'Change the closing copy to “Make it vivid.”') {
      assert.equal(previousHtml, undefined);
      assert.equal(diagnostics, undefined);
      assert.equal(inputs.exactCopy, 'Café  Motion\nMake it clear.');
      answer = currentHtml.replace('Make it clear.', 'Make it vivid.');
      playableAnswer = answer;
    } else {
      assert.equal(revisionNotes, 'Make the accent blue.');
      assert.match(currentHtml, /Make it vivid\./);
      answer = currentHtml.replace('#6cf0c2', '#486bff');
      if (diagnostics) {
        assert.equal(previousHtml, previous?.answer);
        assert.match(diagnostics, /one top-level HyperFrames composition/);
        playableAnswer = answer;
      } else {
        assert.equal(previousHtml, undefined);
        answer = answer.replace('data-composition-id="launch"', '');
        playableAnswer = currentHtml;
      }
    }
  } else if (diagnostics) {
    assert.equal(currentHtml, undefined);
    assert.deepEqual(originalMessage, previous?.message);
    assert.equal(previousHtml, previous?.answer.trimEnd());
    assert.match(diagnostics, /one top-level HyperFrames composition|fixture motion failed|A composition script failed/);
    answer = composition;
    playableAnswer = answer;
  } else if (!inputs.brief.includes('cancel')) {
    assert.equal(previous, undefined, 'A complete generation needs only one request');
  }
  hyperMotionRequests.set(inputs.brief, { message: originalMessage, answer, playableAnswer });
  res.writeHead(200, { 'Content-Type': 'text/event-stream', 'x-request-id': 'playground-hypermotion' });
  const write = value => res.write(`data: ${JSON.stringify(value)}\n\n`);
  write({ choices: [{ delta: { reasoning_content: 'Fixture HyperMotion reasoning' } }] });
  write({ choices: [{ delta: { content: answer.slice(0, 80) } }] });
  setTimeout(() => {
    if (res.destroyed) return;
    write({ choices: [{ delta: { content: answer.slice(80) }, finish_reason: 'stop' }] });
    write({ choices: [], usage: { prompt_tokens: 16000, completion_tokens: 800, total_tokens: 16800 } });
    res.end('data: [DONE]\n\n');
  }, inputs.brief.includes('background fixture') ? 8_000 : inputs.brief.includes('cancel') ? 5_000 : 100);
}

function assertAudioModel(body, compositionModel) {
  assert.ok(compositionModel, 'Generate a composition before requesting audio');
  if (compositionModel === 'qwen4-max') {
    assert.equal(body.model, 'qwen3.8-max');
    assert.equal(body.enable_thinking, false);
  } else {
    assert.equal(body.model, 'qwen/qwen3.8-max:free');
    assert.equal(Object.hasOwn(body, 'reasoning_effort'), false);
  }
}

createServer(async (req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1');
  if (url.pathname === '/v2/voices') {
    assert.equal(req.method, 'GET');
    assert.equal(req.headers['xi-api-key'], voiceFixtureKey);
    return answerJSON(res, 401, { detail: { status: 'missing_permissions' } });
  }
  if (url.pathname === '/voices') {
    assert.equal(req.method, 'GET');
    assert.equal(req.headers.authorization, cartesiaFixtureKey);
    assert.equal(req.headers['cartesia-version'], '2026-08-14');
    return answerJSON(res, 200, { data: [{
      id: cartesiaVoice, name: 'Fixture Narrator', language: 'en', gender: 'feminine',
      tagline: 'Calm product narration', accents: [{ accent: 'american', locale: 'en-US' }],
    }], has_more: false, next_page: null });
  }
  assert.equal(req.method, 'POST');
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const body = JSON.parse(Buffer.concat(chunks));
  if (url.pathname === '/tts/sse') {
    assert.equal(req.headers.authorization, cartesiaFixtureKey);
    assert.equal(req.headers['cartesia-version'], '2026-08-14');
    assert.equal(body.model_id, 'sonic-3.6');
    assert.equal(body.voice, cartesiaVoice);
    assert.equal(body.language, 'en');
    assert.equal(body.generation_config.emotion, 'calm');
    assert.equal(body.add_timestamps, true);
    assert.deepEqual(body.output_format, { container: 'raw', encoding: 'pcm_s16le', sample_rate: 24000 });
    const fitting = cartesiaFitLines.includes(body.transcript);
    const budgeted = budgetLines.includes(body.transcript);
    const index = (budgeted ? budgetLines : fitting ? cartesiaFitLines : cartesiaLines).indexOf(body.transcript);
    assert.ok(index >= 0, 'Send each requested phrase as its own line');
    const lead = index ? 0.34 : 0.26;
    const length = budgeted ? [0.95, 2.2, 1.0][index] : fitting ? (index ? 0.90 : 2.60) : (index ? 0.50 : 1.08);
    const pcm = fixtureSpeech([610, 890, 1100][index], lead, length);
    res.writeHead(200, { 'Content-Type': 'text/event-stream' });
    const event = value => res.write('data: ' + JSON.stringify(value) + '\r\n\r\n');
    const words = body.transcript.split(' ');
    const step = length / words.length;
    event({ type: 'chunk', data: pcm.subarray(0, 4800).toString('base64') });
    for (const [position, word] of words.entries()) {
      event({ type: 'timestamps', word_timestamps: {
        words: [word], start: [lead + position * step], end: [lead + (position + 1) * step],
      } });
    }
    event({ type: 'chunk', data: pcm.subarray(4800).toString('base64') });
    event({ type: 'done' });
    return res.end();
  }
  if (url.pathname === `/v1/text-to-speech/${voiceForFixture}/with-timestamps`) {
    assert.equal(req.headers['xi-api-key'], voiceFixtureKey);
    assert.equal(url.searchParams.get('output_format'), 'pcm_24000');
    assert.equal(body.language_code, 'hi');
    assert.equal(body.model_id, 'eleven_v4');
    const line = body.text.slice(body.text.indexOf(']') + 2);
    const long = line === firstVoiceLine;
    const second = line === secondVoiceLine;
    if (second) {
      assert.equal(body.text, '[bright and upbeat] ' + secondVoiceLine);
      assert.equal(body.previous_text, shorterVoiceLine);
    } else {
      assert.ok(long || line === shorterVoiceLine);
      assert.equal(body.text, '[warm and conversational] ' + line);
      assert.equal(body.next_text, secondVoiceLine);
    }
    const characters = Array.from(body.text);
    const tagCount = characters.indexOf(']') + 2;
    const lead = second ? 0.34 : 0.26;
    const length = long ? 3.0 : second ? 0.50 : 0.41;
    const ends = characters.map((_, index) => index < tagCount ? 0.01 :
      lead + length * (index - tagCount + 1) / (characters.length - tagCount));
    return answerJSON(res, 200, {
      audio_base64: fixtureSpeech(second ? 890 : 610, lead, length).toString('base64'),
      alignment: {
        characters,
        character_start_times_seconds: characters.map((_, index) => index === tagCount ? lead : ends[index - 1] ?? 0),
        character_end_times_seconds: ends,
      },
    });
  }
  assert.equal(req.url, '/chat/completions');
  assert.equal(req.headers.authorization, 'Bearer sk-text-motion-ui-fixture');
  const inputs = JSON.parse(body.messages[1].content[0].text);
  const streams = ['moonshotai/kimi-k3.1-pro', 'stepfun-ai/step-5-preview', 'qwen4-max', 'qwen3.8-max',
    'qwen/qwen3.8-max:free'].includes(body.model);
  assert.equal(req.headers.accept, streams ? 'text/event-stream' : 'application/json');
  if (body.messages[0].content.startsWith('You are HyperMotion')) return hyperMotionResponse(body, inputs, res);
  if (body.messages[0].content.startsWith('Plan narration')) {
    assertAudioModel(body, hyperMotionRequests.get(inputs.brief)?.message.model);
    assert.ok(!inputs.brief.includes('effects-only voiceover fixture'), 'Effects generation never requests a script');
    assert.match(body.messages[0].content, /user explicitly asked to generate a voiceover/);
    assert.match(body.messages[0].content, /overrides earlier silence/);
    const budgetTest = inputs.brief.includes('voiceover budget fixture');
    const longSlots = inputs.brief.includes('long slot fixture');
    const shortSlots = inputs.brief.includes('short slot fixture');
    assert.equal(inputs.duration, longSlots ? 40 : shortSlots ? 6 : 10);
    assert.equal(inputs.speechBudget.speakingSeconds, inputs.duration * 0.8);
    assert.ok(inputs.onScreenCopy.some(line => line.includes('Café')));
    assert.ok(inputs.timedCopy.some(clip => clip.text.includes('Café') && clip.start === 0.6));
    const firstWindow = inputs.windows[0];
    assert.deepEqual(inputs.opening, {
      slot: firstWindow.slot,
      cues: inputs.cues.filter(cue => cue.time < firstWindow.end),
      timedCopy: inputs.timedCopy.filter(clip => clip.start < firstWindow.end),
    });
    if (longSlots || shortSlots) {
      const windows = inputs.windows;
      assert.equal(windows.length, longSlots ? 13 : 2);
      assert.ok(windows.every((window, index) => window.start >= 0 && window.end <= inputs.duration &&
        window.end > window.start && (index === 0 || window.start - windows[index - 1].end >= 0.12)));
      return answerStream(res, { voiceover: { language: 'en', voiceID: cartesiaVoice, lines: [
        { slot: 1, text: 'Let us start by taking a moment to breathe deeply and release the tension that tends to build up during a busy day.',
          compactText: cartesiaLines[0], delivery: 'calm' },
        { slot: windows.length, text: cartesiaLines[1], delivery: 'calm' },
      ] } });
    }
    if (budgetTest) {
      assert.equal(inputs.speechBudget.suggestedLineCount, 3);
      assert.ok(inputs.cues.some(cue => cue.time === 7.65));
      const retry = body.messages[0].content.includes('This is a retry');
      if (retry) {
        assert.ok(inputs.fitFeedback.some(item => item.includes('full script')));
        assert.ok(inputs.fitFeedback.some(item => item.includes('Line 3')));
      }
      const lines = retry
        ? [[budgetLines[0], 0.65, 2.05], [budgetLines[1], 3.3, 6.3], [budgetLines[2], 7.65, 9.2]]
        : denseBudgetLines;
      return answerStream(res, { voiceover: { language: 'en', voiceID: cartesiaVoice,
        lines: lines.map(([text, start, end]) => ({ text, start, end, delivery: 'calm', verbatim: false })),
      } });
    }
    if (inputs.brief.includes('Cartesia timed fixture')) {
      assert.ok(inputs.voices.some(voice => voice.voice_id === cartesiaVoice));
      assert.deepEqual(inputs.requestedLines.map(({text, start, end}) => [text, start, end]),
        [[cartesiaLines[0], 0.65, 1.55], [cartesiaLines[1], 3.55, 4.68]]);
      return answerStream(res, { voiceover: {
        language: 'en', voiceID: cartesiaVoice,
        lines: [{ text: cartesiaLines.join(' '), start: 0, end: 2, delivery: 'calm', verbatim: false }],
      } });
    }
    if (inputs.brief.includes('Cartesia fit fixture')) {
      assert.ok(inputs.voices.some(voice => voice.voice_id === cartesiaVoice));
      return answerStream(res, { voiceover: { language: 'en', voiceID: cartesiaVoice, lines: [
        { text: cartesiaFitLines[0], start: 0.5, end: 2.3, delivery: 'calm', verbatim: false },
        { text: cartesiaFitLines[1], start: 2.7, end: 4.2, delivery: 'calm', verbatim: false },
      ] } });
    }
    assert.ok(inputs.voices.some(voice => voice.voice_id === voiceForFixture));
    if (inputs.brief.includes('originally silent') && !body.messages[0].content.includes('This is a retry')) {
      return answerStream(res, { voiceover: null });
    }
    return answerStream(res, { voiceover: {
      language: 'hi', voiceID: voiceForFixture,
      lines: [
        { text: firstVoiceLine, start: 0.65, end: 2.25, delivery: 'warm', verbatim: false },
        { text: secondVoiceLine, start: 3.55, end: 4.68, delivery: 'upbeat', verbatim: false },
      ],
    } });
  }
  if (body.messages[0].content.startsWith('Shorten this one voiceover line')) {
    assertAudioModel(body, 'qwen4-max');
    assert.equal(inputs.language, 'hi');
    assert.equal(inputs.text, firstVoiceLine);
    assert.ok(inputs.measuredSeconds > inputs.availableSeconds);
    return answerStream(res, { text: shorterVoiceLine });
  }
  if (body.messages[0].content.startsWith('Design a sound effects pass')) {
    assertAudioModel(body, hyperMotionRequests.get(inputs.brief)?.message.model);
    assert.equal(inputs.duration, 10);
    assert.deepEqual(inputs.cues.map(cue => cue.time), [1.2, 3.6]);
    assert.equal(inputs.sounds.length, 34);
    assert.ok(inputs.sounds.every(sound => sound.sound.startsWith('rensei-')));
    const effects = inputs.notes
      ? inputs.currentEffects.map(effect => effect.sound === 'rensei-granular-button-25'
        ? { ...effect, sound: 'rensei-beatbox-click', label: 'Softer snap', volume: 0.22 }
        : effect)
      : [
        { sound: 'rensei-granular-button-25', label: 'Phone snaps', start: 1.2, volume: 0.5 },
        { sound: 'rensei-enter', label: 'Final reveal', start: 3.6, volume: 0.35 },
      ];
    return answerStream(res, { effects });
  }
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
