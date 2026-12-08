import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import { chromium } from 'playwright-core';

const helper = fileURLToPath(new URL('../../app/TextMotion/puppet.js', import.meta.url));
const chrome = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

test('the iPhone puppet helper bends part of the cutout and survives seeking', async t => {
  const browser = await chromium.launch({ executablePath: chrome, chromiumSandbox: true,
    args: ['--enable-unsafe-swiftshader'] });
  t.after(() => browser.close());

  for (const disableWebGL of [false, true]) {
    await t.test(disableWebGL ? 'Canvas fallback' : 'WebGL', async () => {
      const page = await browser.newPage();
      try {
        await page.evaluate(disableWebGL => {
          const getContext = HTMLCanvasElement.prototype.getContext;
          HTMLCanvasElement.prototype.getContext = function(kind, options) {
            const context = kind === 'webgl2' && disableWebGL ? null : getContext.call(this, kind, options);
            if (kind === 'webgl2' && context) {
              const drawArrays = context.drawArrays;
              context.drawArrays = function(...args) {
                window.puppetDrewWebGL = true;
                return drawArrays.apply(this, args);
              };
            }
            return context;
          };
        }, disableWebGL);
        await page.addScriptTag({ path: helper });
        const result = await page.evaluate(async () => {
          const art = document.createElement('canvas');
          art.width = 144;
          art.height = 192;
          const pen = art.getContext('2d');
          pen.fillStyle = '#ee2530';
          pen.fillRect(48, 52, 40, 120);
          pen.fillStyle = '#34e050';
          pen.fillRect(79, 65, 44, 16);
          const image = new Image();
          image.src = art.toDataURL();
          await image.decode();

          const canvas = document.createElement('canvas');
          canvas.width = 1080;
          canvas.height = 1920;
          const ctx = canvas.getContext('2d', { willReadFrequently: true });
          const rig = window.Puppet.create(image, [{ x: 118, y: 73 }, { x: 81, y: 73 }, { x: 68, y: 156 }]);
          const draw = dy => {
            ctx.clearRect(0, 0, canvas.width, canvas.height);
            rig.draw(ctx, [{ dy }, {}, {}], 108, 220, 6);
            const hand = ctx.getImageData(790, 470, 32, 260).data;
            const firstGreen = hand.findIndex((_, index) => index % 4 === 1 && hand[index] > 175 && hand[index + 2] > 230);
            return {
              hand,
              handY: firstGreen < 0 ? null : Math.floor(firstGreen / (32 * 4)),
              planted: Array.from(ctx.getImageData(498, 1150, 1, 1).data),
              background: ctx.getImageData(2, 2, 1, 1).data[3],
            };
          };

          const rest = draw(0);
          const lifted = draw(-22);
          const sought = draw(0);
          const soughtLift = draw(-22);
          return {
            usesWebGL: window.puppetDrewWebGL === true,
            lift: rest.handY !== null && lifted.handY !== null ? rest.handY - lifted.handY : 0,
            restFoot: rest.planted,
            liftedFoot: lifted.planted,
            transparent: rest.background === 0 && lifted.background === 0,
            deterministic: rest.hand.every((value, index) => value === sought.hand[index]) &&
              lifted.hand.every((value, index) => value === soughtLift.hand[index]),
          };
        });
        assert.equal(result.usesWebGL, !disableWebGL);
        assert.ok(result.lift >= 70, JSON.stringify(result));
        assert.deepEqual(result.restFoot, [238, 37, 48, 255]);
        assert.deepEqual(result.liftedFoot, result.restFoot);
        assert.equal(result.transparent, true);
        assert.equal(result.deterministic, true);
      } finally {
        await page.close();
      }
    });
  }
});
