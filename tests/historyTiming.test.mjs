import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cachePollDelay, progressDelay } from '../src/historyTiming.ts';

test('cache checks back off during idle reading and reset after progress', () => {
  assert.deepEqual([0, 1, 2, 3, 4, 5, 6, 500, 0].map(cachePollDelay),
    [2000, 2000, 2000, 4000, 8000, 16000, 30000, 30000, 2000]);
});

test('page turns debounce, coalesce frequent writes and still reach a deadline', () => {
  assert.equal(progressDelay(100000, 100000), 2000);
  assert.equal(progressDelay(102000, 102000, 100000), 10000);
  assert.equal(progressDelay(119000, 100000, 99000), 1000);
  assert.equal(progressDelay(121000, 100000), 0);
});
