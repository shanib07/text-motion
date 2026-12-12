import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright-core';

const player = new URL('../node_modules/@hyperframes/player/dist/', import.meta.url);
const host = new URL('../../app/TextMotion/hypermotion-host.js', import.meta.url);
const chrome = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

test('HyperMotion keeps the export crop over the whole canvas when the preview resizes', async t => {
  const [fixture, runtime, gsap] = await Promise.all([
    readFile(new URL('./fixtures/hypermotion/index.html', import.meta.url), 'utf8'),
    readFile(new URL('hyperframe.runtime.iife.js', player), 'utf8'),
    readFile(new URL('../node_modules/gsap/dist/gsap.min.js', import.meta.url), 'utf8'),
  ]);
  const browser = await chromium.launch({ executablePath: chrome, chromiumSandbox: true });
  t.after(() => browser.close());

  for (const [width, height] of [[1920, 1080], [1080, 1080], [1080, 1920]]) {
    await t.test(`${width} × ${height}`, async () => {
      const page = await browser.newPage({ viewport: { width: 408, height: 375 } });
      try {
        const url = 'http://127.0.0.1/hypermotion-capture';
        await page.route(url, route => route.fulfill({ contentType: 'text/html', body: `
          <!doctype html><html><head>
          <style>html,body,hyperframes-player{margin:0;width:100%;height:100%;display:block}</style>
          </head><body>
          <template id="hyperMotionPlayer"><hyperframes-player controls sandbox-origin="opaque"></hyperframes-player></template>
          </body></html>
        ` }));
        await page.goto(url);
        await page.addScriptTag({ path: fileURLToPath(new URL('hyperframes-player.global.js', player)) });
        await page.addScriptTag({ path: fileURLToPath(host) });
        const source = fixture.replace('data-width="1080" data-height="1920"', `data-width="${width}" data-height="${height}"`);
        const crop = await page.evaluate(async ({ source, runtime, gsap }) => {
          await window.loadHyperMotion(source, {}, { runtime, gsap, imports: {} }, false);
          return window.hyperMotionCapture.begin();
        }, { source, runtime, gsap });

        await page.setViewportSize({ width: 408, height: 540 });
        const frame = await page.evaluate(async () => {
          await window.hyperMotionCapture.frame(2);
          return document.querySelector('hyperframes-player').iframeElement.getBoundingClientRect().toJSON();
        });
        for (const edge of ['x', 'y', 'width', 'height']) {
          assert.ok(Math.abs(crop[edge] - frame[edge]) < 0.05, `${edge} moved during export`);
        }
        assert.ok(Math.abs(frame.width / frame.height - width / height) < 0.001);

        const restored = await page.evaluate(() => {
          window.hyperMotionCapture.end();
          const player = document.querySelector('hyperframes-player');
          return player.hasAttribute('controls') && player.style.position !== 'fixed';
        });
        assert.ok(restored);
      } finally {
        await page.close();
      }
    });
  }
});
