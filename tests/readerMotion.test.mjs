import { test } from 'node:test';
import assert from 'node:assert/strict';
import { clampZoom, crease, firstPaint, turnLayout, pageScale, shouldFinishTurn, turnDirection, waitForSpread } from '../src/readerMotion.ts';

test('zoom bounds and reset', () => {
  assert.deepEqual([0, .75, 1, 6.1, NaN].map(clampZoom), [.35, .75, 1, 6, 1]);
});

test('mixed page sizes preserve aspect ratio, gap and zoom', () => {
  const pages = [{ width: 300, height: 550 }, { width: 600, height: 800 }];
  const viewport = { width: 904, height: 400 };
  assert.equal(pageScale(pages, viewport, 'contain', 1), .5);
  assert.equal(pageScale(pages, viewport, 'width', 2), 2);
  assert.equal(pageScale(pages, viewport, 'original', 1.5), 1.5);
  assert.equal(pageScale(pages.slice(0, 1), { width: 150, height: 600 }, 'contain', 6), 3);
});

test('animate adjacent spreads only, reverse for RTL', () => {
  assert.equal(turnDirection(1, 'single'), 1);
  assert.equal(turnDirection(-2, 'double-ltr'), -1);
  assert.equal(turnDirection(2, 'double-rtl'), -1);
  assert.equal(turnDirection(-2, 'double-rtl'), 1);
  assert.equal(turnDirection(4, 'double-rtl'), 0);
  assert.equal(turnDirection(0, 'single'), 0);
  assert.equal(turnDirection(1, 'webtoon'), 0);
});

test('release respects distance, quick flick and reverse velocity as on Android', () => {
  assert.equal(shouldFinishTurn(.21, 0), false);
  assert.equal(shouldFinishTurn(.22, 0), true);
  assert.equal(shouldFinishTurn(.08, .8), true);
  assert.equal(shouldFinishTurn(.65, -.6), false);
});

test('mixed-width sheets meet for both travel directions without a gutter', () => {
  for (const [a, b] of [[475, 1242], [1242, 335], [615, 615]]) {
    for (let i = 0; i <= 100; i++) {
      const t = i / 100;
      const { span, slideOut, slideIn, coverIn, foldX } = turnLayout(a, b, t);
      const seam = a / 2 + slideOut;
      assert.ok(Math.abs(seam - (slideIn - b / 2)) < 1e-8);
      assert.ok(Math.abs(seam - (foldX + a * (.5 - t))) < 1e-8);
      assert.ok(coverIn - b / 2 <= seam + 1e-8);
      assert.ok(coverIn + b / 2 >= span / 2 - 1e-8);
    }
  }
});

test('reflection fixes the crease, preserves length and keeps corners inside the paper', () => {
  for (const tilt of [-.35, 0, .25]) {
    for (const t of [0, .01, .25, .6, .98, 1]) {
      const { top, bottom, matrix: [a, b, c, d, e, f] } = crease(335, 840, t, tilt);
      assert.ok(Math.abs(a * d - b * c + 1) < 1e-8);
      assert.ok(Math.abs(Math.hypot(a, b) - 1) < 1e-8);
      for (const [x, y] of [[top, 0], [bottom, 840]]) {
        assert.ok(x >= 0 && x <= 335);
        assert.ok(Math.abs(a * x + c * y + e - x) < 1e-8);
        assert.ok(Math.abs(b * x + d * y + f - y) < 1e-8);
      }
    }
  }
});

test('double-page turns wait for both first paints, not the full image downloads', async () => {
  const boxes = [{}, {}];
  const spread = {
    querySelectorAll(selector) {
      assert.equal(selector, '.reader-img-box');
      return boxes;
    },
  };
  const pages = boxes.map(() => Promise.withResolvers());
  boxes.forEach((box, i) => firstPaint.set(box, pages[i].promise));
  let shown = false;
  const turn = waitForSpread(spread).then(() => { shown = true; });
  pages[1].resolve();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(shown, false);
  pages[0].resolve();
  await turn;
  assert.equal(shown, true);
});
