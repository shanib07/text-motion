import { execFile, spawn } from 'node:child_process';
import { once } from 'node:events';
import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { promisify } from 'node:util';
import { chromium } from 'playwright-core';
import { CLIP, ServiceError, sha256 } from './contract.mjs';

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

async function withPage(html, url, action) {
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
        if (pageErrors.some(message => message.includes('copy_does_not_fit'))) {
          throw renderingError('copy_does_not_fit', 'Shorten the exact copy to fit the composition.', false);
        }
        if (pageErrors.some(message => message.includes(geometryError))) {
          throw renderingError('invalid_scene_geometry', 'Draw the accent with finite dimensions and a center inside the frame.');
        }
        throw renderingError('animation_error', 'The page produced a browser error.');
      }
    };
    await context.route('**/*', async route => {
      const request = route.request();
      if (!delivered && request.url() === url && request.method() === 'GET' && request.isNavigationRequest() &&
          request.frame() === page.mainFrame()) {
        delivered = true;
        await route.fulfill({ contentType: 'text/html; charset=utf-8', body: html });
        return;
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
    const result = await action(page, check);
    check();
    return result;
  } finally {
    await browser.close();
  }
}

async function verifyStoryboard(page) {
  const fit = await page.locator('.frame').evaluateAll(frames => frames.length === 5 && frames.every(frame => {
    const title = frame.querySelector('.frame-copy').getBoundingClientRect();
    const bounds = frame.getBoundingClientRect();
    return title.top >= bounds.top + bounds.height * 0.08 &&
      title.bottom <= bounds.top + bounds.height * 0.58;
  }));
  if (!fit) throw renderingError('copy_does_not_fit', 'Shorten the exact copy to fit the storyboard frames.', false);
}

async function ready(page, check, scale = 1) {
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
  if (contract?.error === geometryError) {
    throw renderingError('invalid_scene_geometry', 'Draw the accent with finite dimensions and a center inside the frame.');
  }
  if (contract?.width !== CLIP.width * scale || contract.height !== CLIP.height * scale ||
      contract.total !== CLIP.durationMs / 1000 || contract.layouts.length !== 5) {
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

async function exportVideo(page, check, output) {
  await ready(page, check);
  const { fps, durationMs, width, height } = CLIP;
  const frames = fps * durationMs / 1000;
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
  return { width, height, codec: video.codec_name, pixelFormat: video.pix_fmt, fps, frames, seconds };
}

try {
  const [mode, directory] = process.argv.slice(2);
  const storyboard = mode === 'storyboard';
  const name = storyboard ? 'storyboard.html' : 'animation.html';
  const html = await readFile(join(directory, name), 'utf8');
  const url = `https://motion.invalid/${name}${storyboard ? '' : '?t=0&scale=1'}`;
  const result = await withPage(html, url, async (page, check) => {
    if (storyboard) return verifyStoryboard(page);
    if (mode === 'validate') {
      const plan = JSON.parse(await readFile(join(directory, 'shot-plan.json'), 'utf8'));
      return validate(page, check, plan);
    }
    if (mode === 'export') return exportVideo(page, check, join(directory, 'output.mp4'));
    throw new Error('Unknown renderer mode');
  });
  process.send?.({ result: result ?? {} });
} catch (error) {
  if (!(error instanceof ServiceError)) console.error(error.message);
  process.send?.({ error: {
    code: error.code ?? 'render_failed', message: error instanceof ServiceError ? error.message : 'Chrome could not finish rendering the page.',
    retryable: error.retryable ?? true,
  } });
  process.exitCode = 1;
} finally {
  finished = true;
  process.disconnect?.();
}
