import { test } from 'node:test';
import assert from 'node:assert/strict';
import { clampZoom, pageScale, shouldFinishTurn, turnDirection } from '../src/readerMotion.ts';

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
