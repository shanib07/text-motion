import { execFile, spawn } from 'node:child_process';
import { once } from 'node:events';
import { readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { chromium } from 'playwright-core';
import { CLIP, ServiceError, sha256 } from './contract.mjs';
import { libraryPrefix, sceneCSP, sceneOrigin } from './full-scene.mjs';

const exec = promisify(execFile);
const CHROME = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const TIMEOUT = 10000;
const geometryError = 'Invalid accent geometry';
let browserPid;
let finished = false;

process.on('disconnect', () => {
  if (finished) return;
  if (browserPid) {
    try { process.kill(-browserPid, 'SIGKILL'); } catch (error) {
      if (error.code !== 'ESRCH') console.error(error.message);
    }
  }
  process.kill(-process.pid, 'SIGKILL');
});

function renderingError(code, message, retryable = true) {
  return new ServiceError(422, code, message, retryable);
}

async function withPage(html, url, action, fullScene = false) {
  let browser;
  try {
    browser = await chromium.launch({
      executablePath: CHROME,
      headless: true,
      chromiumSandbox: true,
      timeout: TIMEOUT,
      args: [
        '--proxy-server=http://127.0.0.1:1', '--proxy-bypass-list=<-loopback>',
        '--host-resolver-rules=MAP * ~NOTFOUND', '--force-webrtc-ip-handling-policy=disable_non_proxied_udp',
      ],
    });
  } catch (error) {
    console.error(error.message);
    throw renderingError('chrome_unavailable', 'Chrome could not start. Check the local Chrome installation.');
  }

  try {
    const cdp = await browser.newBrowserCDPSession();
    const { processInfo } = await cdp.send('SystemInfo.getProcessInfo');
    browserPid = processInfo.find(process => process.type === 'browser')?.id;
    if (browserPid) process.send?.({ browserPid });
    await cdp.detach();

    const context = await browser.newContext({
      viewport: { width: 440, height: 820 }, acceptDownloads: false, serviceWorkers: 'block',
    });
    context.setDefaultTimeout(TIMEOUT);
    let page;
    let delivered = false;
    let violation = false;
    const pageErrors = [];
    const check = () => {
      if (violation) throw renderingError('browser_restriction', 'The page attempted to load content outside its animation.');
      if (pageErrors.length > 0) {
        if (pageErrors.some(message => message.includes('invalid_motion_function'))) {
          throw renderingError('invalid_motion_plan', 'A custom motion expression produced a non-finite value.');
        }
        if (pageErrors.some(message => message.includes('copy_does_not_fit'))) {
          throw renderingError('copy_does_not_fit', 'Shorten the exact copy to fit the composition.', false);
        }
        if (pageErrors.some(message => message.includes(geometryError))) {
          throw renderingError('invalid_scene_geometry', 'Draw the accent with finite dimensions and a center inside the frame.');
        }
        const detail = fullScene ? ` ${pageErrors[0].slice(0, 300)}` : '';
        throw renderingError('animation_error', `The page produced a browser error.${detail}`);
      }
    };
    await context.route('**/*', async route => {
      const request = route.request();
      if (!delivered && request.url() === url && request.method() === 'GET' && request.isNavigationRequest() &&
          request.frame() === page.mainFrame()) {
        delivered = true;
        const headers = fullScene ? { 'Content-Security-Policy': sceneCSP } : undefined;
        await route.fulfill({ contentType: 'text/html; charset=utf-8', headers, body: html });
        return;
      }
      const requested = new URL(request.url());
      if (fullScene && request.method() === 'GET' && request.resourceType() === 'script' &&
          requested.origin === sceneOrigin && requested.pathname.startsWith(libraryPrefix)) {
        const module = requested.pathname.slice(libraryPrefix.length);
        if (/^(?:build|examples\/jsm)\/(?:[a-z0-9][\w.-]*\/)*[a-z0-9][\w.-]*\.js$/i.test(module)) {
          const root = new URL('../', import.meta.resolve('three'));
          try {
            const path = fileURLToPath(new URL(module, root));
            await route.fulfill({ contentType: 'text/javascript; charset=utf-8', path });
            return;
          } catch {
            // A missing module is handled like any other unavailable scene dependency.
          }
        }
      }
      violation = true;
      await route.abort('blockedbyclient');
    });
    await context.routeWebSocket('**/*', async socket => {
      violation = true;
      await socket.close();
    });
    page = await context.newPage();
    page.on('popup', popup => { violation = true; void popup.close().catch(() => {}); });
    page.on('download', download => { violation = true; void download.cancel().catch(() => {}); });
    page.on('framenavigated', frame => {
      if (frame !== page.mainFrame() || frame.url() !== url) violation = true;
    });
    page.on('pageerror', error => pageErrors.push(error.message));
    page.on('console', message => { if (message.type() === 'error') pageErrors.push(message.text()); });
    await page.goto(url, { waitUntil: 'load' });
    if (!delivered) throw renderingError('page_unavailable', 'The local page could not be loaded.');
    try {
      const result = await action(page, check);
      check();
      return result;
    } catch (error) {
      if (error.message.includes('invalid_motion_function')) {
        throw renderingError('invalid_motion_plan', 'A custom motion expression produced a non-finite value.');
      }
      throw error;
    }
  } finally {
    await browser.close();
  }
}

async function verifyStoryboard(page) {
  if (await page.locator('img.frame').count()) {
    const images = await page.locator('img.frame').evaluateAll(frames => frames.map(img => [img.complete, img.naturalWidth, img.naturalHeight]));
    if (images.length < 5 || images.length > 10 || images.some(([loaded, width, height]) => !loaded || !width || !height)) {
      throw renderingError('invalid_frames', 'The storyboard could not display its shot stills.');
    }
    return;
  }
  const fit = await page.locator('.frame').evaluateAll(frames => frames.length === 5 && frames.every(frame => {
    const title = frame.querySelector('.frame-copy').getBoundingClientRect();
    const bounds = frame.getBoundingClientRect();
    return title.top >= bounds.top + bounds.height * 0.08 &&
      title.bottom <= bounds.top + bounds.height * 0.58;
  }));
  if (!fit) throw renderingError('copy_does_not_fit', 'Shorten the exact copy to fit the storyboard frames.', false);
}

async function ready(page, check, { scale = 1, clip = CLIP, count = 5 } = {}) {
  check();
  const contract = await page.evaluate(async () => {
    if (typeof window.ready?.then !== 'function' || typeof window.renderAt !== 'function' ||
        typeof window.preview?.seek !== 'function' || !(document.getElementById('c') instanceof HTMLCanvasElement)) {
      return null;
    }
    try {
      await window.ready;
    } catch (error) {
      return { error: error.message };
    }
    const canvas = document.getElementById('c');
    return { width: canvas.width, height: canvas.height, total: window.TOTAL, layouts: window.motionLayout() };
  });
  if (contract?.error === 'copy_does_not_fit') {
    throw renderingError('copy_does_not_fit', 'Shorten the exact copy to fit the composition.', false);
  }
  if (contract?.error === 'invalid_vector') {
    throw renderingError('invalid_frames', 'A vector layer has an empty or invalid SVG path. Give each path a visible length.');
  }
  if (contract?.error === geometryError) {
    throw renderingError('invalid_scene_geometry', 'Draw the accent with finite dimensions and a center inside the frame.');
  }
  if (contract?.width !== Math.round(clip.width * scale) || contract.height !== Math.round(clip.height * scale) ||
      contract.total !== clip.durationMs / 1000 || contract.layouts.length !== count) {
    throw renderingError('invalid_render_contract', 'The animation did not initialize with the required canvas and duration.');
  }
  check();
  return contract;
}

async function frame(page, time) {
  const data = await page.evaluate(t => {
    window.renderAt(t);
    return document.getElementById('c').toDataURL('image/png');
  }, time);
  const prefix = 'data:image/png;base64,';
  if (!data.startsWith(prefix)) throw renderingError('frame_capture_failed', 'Chrome could not capture a canvas frame.');
  return Buffer.from(data.slice(prefix.length), 'base64');
}

async function fullSceneClip(page, check) {
  try {
    await page.waitForFunction(() => window.ready === true || typeof window.ready?.then === 'function');
  } catch {
    check();
    throw renderingError('invalid_render_contract', 'The HTML did not set window.ready.');
  }
  const scene = await page.evaluate(async () => {
    try {
      await window.ready;
      window.pause?.();
      if (typeof window.renderAt !== 'function') return null;
      window.renderAt(0);
      const canvas = document.getElementById('c');
      if (!(canvas instanceof HTMLCanvasElement)) return null;
      return { width: canvas.width, height: canvas.height, seconds: window.TOTAL, fps: window.FPS ?? 25 };
    } catch {
      return null;
    }
  });
  check();
  if (!scene || scene.width !== CLIP.width || scene.height !== CLIP.height ||
      ![24, 25, 30].includes(scene.fps) || !Number.isFinite(scene.seconds) || scene.seconds < 1 || scene.seconds > 20) {
    throw renderingError('invalid_render_contract',
      'The scene must draw to canvas #c at 1080×1920 and expose renderAt(seconds) and TOTAL (1–20 seconds). FPS may be 24, 25, or 30.');
  }
  return { width: scene.width, height: scene.height, durationMs: Math.round(scene.seconds * 1000), fps: scene.fps };
}

async function validateFullScene(page, check) {
  const clip = await fullSceneClip(page, check);
  const { durationMs, fps } = clip;
  const frames = Math.round(durationMs * fps / 1000);
  const first = sha256(await frame(page, 0));
  const hashes = [first];
  for (const position of [.25, .5, .75, 1]) {
    hashes.push(sha256(await frame(page, Math.round(position * (frames - 1)) / fps)));
  }
  if (new Set(hashes).size < 2 || first !== sha256(await frame(page, 0))) {
    throw renderingError('invalid_frames', 'The scene did not produce distinct frames or could not redraw the opening frame consistently.');
  }
  return clip;
}

async function validate(page, check, plan) {
  const { layouts } = await ready(page, check);
  const fits = layouts.every(({ copy, size, width, height }, index) => copy === plan.beats[index].copy &&
    size >= 48 && width <= CLIP.width * 0.82 && height <= CLIP.height * 0.23);
  if (!fits) throw renderingError('invalid_render_copy', 'The animation did not preserve the approved copy and layout.');

  const drawError = await page.evaluate(({ fps, durationMs }) => {
    try {
      for (let frame = 0; frame <= fps * durationMs / 1000; frame++) window.renderAt(frame / fps);
      return null;
    } catch (error) {
      return error.message;
    }
  }, CLIP);
  if (drawError === geometryError) {
    throw renderingError('invalid_scene_geometry', 'Draw the accent with finite dimensions and a center inside the frame.');
  }
  if (drawError) throw renderingError('animation_error', 'The animation could not draw the full timeline.');

  const stills = [];
  for (const beat of plan.beats) stills.push(sha256(await frame(page, beat.stillAtMs / 1000)));
  for (const beat of plan.beats.slice(0, -1)) {
    for (const ms of [0, 175, 350]) await frame(page, (beat.endMs + ms) / 1000);
  }
  const repeat = sha256(await frame(page, plan.beats[0].stillAtMs / 1000));
  if (repeat !== stills[0] || new Set(stills).size < 2) {
    throw renderingError('invalid_frames', 'The animation returned blank or inconsistent frames.');
  }
}

async function validateMotion(page, check, plan, storyboard) {
  const { clip, beats } = plan;
  const { layouts } = await ready(page, check, { clip, count: beats.length, scale: storyboard ? .25 : 1 });
  if (layouts.some((layout, i) => {
    const beat = beats[i];
    const expected = beat.layers.filter(layer => layer.kind === 'text').map(layer => ({
      id: layer.id, copy: layer.part < 0 ? beat.copy : beat.copy.split(/\r\n|\r|\n/u)[layer.part] ?? '',
    }));
    return layout.copy !== beat.copy || JSON.stringify(layout.text) !== JSON.stringify(expected);
  })) throw renderingError('invalid_render_copy', 'The animation did not preserve the approved copy.');

  const samples = beats.flatMap((beat, i) => {
    const hold = { shot: beat.number, phase: 'hold', ms: beat.stillAtMs };
    if (storyboard) {
      return i ? [{ shot: beat.number, phase: 'handoff', ms: beat.startMs + Math.round(beats[i - 1].transition.ms / 2) }, hold] : [hold];
    }
    const incoming = beats[i - 1]?.transition.ms ?? 0;
    const start = beat.startMs + incoming;
    const actions = (beat.actions ?? []).slice(0, 2).map(({ kind, span }) => ({
      shot: beat.number, phase: kind, ms: Math.round(start + (span[0] + span[1]) / 2 * (beat.endMs - start)),
    }));
    if (!i) return [hold, ...actions];
    return [
      { shot: beat.number, phase: 'before', ms: beat.startMs - Math.ceil(1000 / clip.fps) },
      ...[0, .5, 1].map((t, j) => ({ shot: beat.number, phase: ['start', 'middle', 'end'][j],
        ms: Math.round(beat.startMs + incoming * t) })),
      hold, ...actions,
    ];
  });
  const result = await page.evaluate(({ clip, samples, storyboard }) => {
    const source = document.getElementById('c');
    const frame = document.createElement('canvas');
    frame.width = storyboard ? 270 : 162;
    frame.height = storyboard ? 480 : 288;
    const pen = frame.getContext('2d', { willReadFrequently: true });
    const stillAt = (ms, includeBuild = true) => {
      window.renderAt(ms / 1000, includeBuild);
      pen.drawImage(source, 0, 0, frame.width, frame.height);
      return frame.toDataURL('image/jpeg', .85).split(',')[1];
    };
    const first = stillAt(samples[0].ms);
    if (!storyboard) {
      const count = clip.fps * clip.durationMs / 1000;
      for (let i = 0; i <= count; i++) window.renderAt(i / clip.fps);
    }
    const stills = [];
    const contactSheet = [];
    const visible = [];
    let preservesHolds = true;
    const groupSize = 16;
    for (let offset = 0; offset < samples.length; offset += groupSize) {
      const group = samples.slice(offset, offset + groupSize);
      const sheet = document.createElement('canvas');
      sheet.width = frame.width * 4;
      sheet.height = (frame.height + 22) * Math.ceil(group.length / 4);
      const grid = sheet.getContext('2d');
      grid.fillStyle = '#111522';
      grid.fillRect(0, 0, sheet.width, sheet.height);
      grid.fillStyle = '#fff';
      grid.font = '12px sans-serif';
      for (const [i, sample] of group.entries()) {
        const still = stillAt(sample.ms);
        if (sample.phase === 'hold') {
          stills.push(still);
          const pixels = pen.getImageData(0, 0, frame.width, frame.height).data;
          let different = false;
          for (let i = 4; i < pixels.length; i += 36) {
            if (Math.abs(pixels[i] - pixels[0]) + Math.abs(pixels[i + 1] - pixels[1]) +
                Math.abs(pixels[i + 2] - pixels[2]) > 20) { different = true; break; }
          }
          visible.push(different);
          if (!storyboard && still !== stillAt(sample.ms, false)) preservesHolds = false;
        }
        const x = (i % 4) * frame.width;
        const y = Math.floor(i / 4) * (frame.height + 22);
        grid.drawImage(frame, x, y);
        grid.fillText(`#${sample.shot} ${sample.phase} ${(sample.ms / 1000).toFixed(2)}s`, x + 4, y + frame.height + 15);
      }
      contactSheet.push(sheet.toDataURL('image/jpeg', .78).split(',')[1]);
    }
    return { stills, contactSheet, visible, preservesHolds, deterministic: first === stillAt(samples[0].ms) };
  }, { clip, samples, storyboard });
  check();
  if (!result.preservesHolds) {
    throw renderingError('invalid_frames', 'The build changed a representative frame from the approved storyboard.');
  }
  if (!result.deterministic || result.stills.length !== beats.length || !result.visible.every(Boolean)) {
    throw renderingError('invalid_frames', 'A shot produced an empty or inconsistent representative frame.');
  }
  return storyboard ? { stills: result.stills, contactSheet: result.contactSheet } : { contactSheet: result.contactSheet, samples };
}

async function verifyEncodedFrames(page, output, plan) {
  const { fps, durationMs } = plan.clip;
  const last = Math.round(durationMs * fps / 1000) - 1;
  const times = plan.version === 3
    ? [.25, .5, .75].map(position => durationMs * position)
    : plan.beats.flatMap(beat => beat.transition
      ? [beat.stillAtMs, beat.endMs + beat.transition.ms / 2] : [beat.stillAtMs]);
  const indices = [...new Set([0, ...times.map(ms => Math.min(last, Math.round(ms * fps / 1000))), last])].sort((a, b) => a - b);
  const width = 72, height = 128, stride = width * height * 3;
  const filter = "select='" + indices.map(index => 'eq(n,' + index + ')').join('+') + "',scale=72:128:flags=area";
  const { stdout } = await exec('ffmpeg', ['-v','error','-i',output,'-vf',filter,'-fps_mode','passthrough',
    '-f','rawvideo','-pix_fmt','rgb24','pipe:1'], { encoding: 'buffer', maxBuffer: stride * indices.length + 1024 });
  const references = await page.evaluate(({ indices, fps, width, height }) => {
    const sample = document.createElement('canvas');
    sample.width = width;
    sample.height = height;
    const pen = sample.getContext('2d', { willReadFrequently: true });
    pen.imageSmoothingQuality = 'high';
    return indices.map(index => {
      window.renderAt(index / fps);
      pen.drawImage(document.getElementById('c'), 0, 0, width, height);
      const pixels = pen.getImageData(0, 0, width, height).data;
      return btoa(String.fromCharCode(...pixels.filter((_, i) => i % 4 !== 3)));
    });
  }, { indices, fps, width, height });
  if (stdout.length !== stride * indices.length || references.some((frame, i) => {
    const reference = Buffer.from(frame, 'base64');
    let error = 0;
    for (let j = 0; j < stride; j++) error += Math.abs(reference[j] - stdout[i * stride + j]);
    return error / stride > 14;
  })) throw renderingError('invalid_mp4', 'The encoded video did not match the approved preview at the sampled times.');
}

async function exportVideo(page, check, output, plan) {
  const clip = [2, 3].includes(plan?.version) ? plan.clip : CLIP;
  if (plan?.version === 3) {
    const actual = await fullSceneClip(page, check);
    if (Object.keys(actual).some(key => actual[key] !== clip[key])) {
      throw renderingError('invalid_render_contract', 'The scene initialized with a different format during export.');
    }
  } else await ready(page, check, { clip, count: plan?.beats.length ?? 5 });
  const { fps, durationMs, width, height } = clip;
  const frames = Math.round(fps * durationMs / 1000);
  const encoder = spawn('ffmpeg', [
    '-hide_banner', '-loglevel', 'error', '-nostdin', '-n',
    '-f', 'image2pipe', '-framerate', String(fps), '-c:v', 'png', '-i', 'pipe:0',
    '-c:v', 'libx264', '-preset', 'fast', '-crf', '16', '-pix_fmt', 'yuv420p', '-an',
    '-movflags', '+faststart', '-frames:v', String(frames), output,
  ], { stdio: ['pipe', 'ignore', 'pipe'] });
  let stderr = '';
  encoder.stderr.on('data', chunk => { stderr = (stderr + chunk).slice(-4000); });
  const finished = new Promise(resolve => {
    encoder.once('error', error => resolve({ error }));
    encoder.once('close', code => resolve({ code }));
  });
  encoder.stdin.on('error', () => {});
  try {
    await once(encoder, 'spawn');
    for (let index = 0; index < frames; index++) {
      const png = await frame(page, index / fps);
      check();
      await new Promise((resolve, reject) => encoder.stdin.write(png, error => error ? reject(error) : resolve()));
    }
    encoder.stdin.end();
    const { code, error } = await finished;
    if (error || code !== 0) throw error ?? new Error(stderr);
  } catch (error) {
    encoder.kill();
    await finished;
    if (error instanceof ServiceError) throw error;
    console.error(stderr || error.message);
    throw renderingError('encode_failed', 'FFmpeg could not finish the export. The animation is available to retry.');
  }

  let report;
  try {
    const { stdout } = await exec('ffprobe', [
      '-v', 'error', '-count_frames', '-show_streams', '-show_format', '-of', 'json', output,
    ]);
    report = JSON.parse(stdout);
  } catch (error) {
    console.error(error.message);
    throw renderingError('probe_failed', 'ffprobe could not verify the exported MP4.');
  }
  const [video] = report.streams;
  const seconds = Number(report.format.duration);
  if (report.streams.length !== 1 || video.codec_type !== 'video' || video.codec_name !== 'h264' ||
      video.pix_fmt !== 'yuv420p' || video.width !== width || video.height !== height ||
      video.avg_frame_rate !== `${fps}/1` || Number(video.nb_read_frames) !== frames ||
      !report.format.format_name.split(',').includes('mp4') || !Number.isFinite(seconds) ||
      Math.abs(seconds - durationMs / 1000) > 1 / fps) {
    throw renderingError('invalid_mp4', 'The exported video failed the format or duration check.');
  }
  if ([2, 3].includes(plan?.version)) await verifyEncodedFrames(page, output, plan);
  return { width, height, codec: video.codec_name, pixelFormat: video.pix_fmt, fps, frames, seconds };
}

async function sendResult(message) {
  if (!process.send || !process.connected) return;
  await new Promise((resolve, reject) => process.send(message, error => error ? reject(error) : resolve()));
}

try {
  const [mode, directory] = process.argv.slice(2);
  const storyboard = mode === 'storyboard';
  const name = storyboard ? 'storyboard.html' : 'animation.html';
  const html = await readFile(join(directory, name), 'utf8');
  const plan = storyboard ? null : JSON.parse(await readFile(join(directory, 'shot-plan.json'), 'utf8'));
  const url = `${sceneOrigin}/${name}${storyboard ? '' : `?t=0&scale=${mode === 'motion-stills' ? .25 : 1}`}`;
  const result = await withPage(html, url, async (page, check) => {
    if (storyboard) return verifyStoryboard(page);
    if (mode === 'motion-stills') return validateMotion(page, check, plan, true);
    if (mode === 'validate') {
      if (plan.version === 3) return validateFullScene(page, check);
      return plan.version === 2 ? validateMotion(page, check, plan, false) : validate(page, check, plan);
    }
    if (mode === 'export') return exportVideo(page, check, join(directory, 'output.mp4'), plan);
    throw new Error('Unknown renderer mode');
  }, plan?.version === 3);
  const isImageResult = mode === 'motion-stills' || (mode === 'validate' && plan?.version === 2);
  if (isImageResult) {
    await writeFile(join(directory, 'motion-worker-result.json'), JSON.stringify(result), { mode: 0o600 });
  }
  await sendResult({ result: isImageResult ? { imagesSaved: true } : result ?? {} });
} catch (error) {
  if (!(error instanceof ServiceError)) console.error(error.message);
  await sendResult({ error: {
    code: error.code ?? 'render_failed', message: error instanceof ServiceError ? error.message : 'Chrome could not finish rendering the page.',
    retryable: error.retryable ?? true,
  } });
  process.exitCode = 1;
} finally {
  finished = true;
  process.disconnect?.();
}
