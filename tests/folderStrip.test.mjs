import { test } from 'node:test';
import assert from 'node:assert/strict';
import { namedFirst, visibleFolders } from '../src/folderStrip.ts';

test('named folders come first and keep their server IDs', () => {
  const folders = [{ slot: 9, name: 'Favorites 9' }, { slot: 5, name: 'Art' }, { slot: 0, name: '' }, { slot: 2, name: 'Travel' }];
  assert.deepEqual(namedFirst(folders).map(f => f.slot), [2, 5, 0, 9]);
  assert.equal(folders[0].slot, 9);
});

test('folder overflow honors exact fits and keeps the active folder visible', () => {
  const widths = [80, 90, 102, 85, 190, 86, 125, 148, 90, 108];
  const total = widths.reduce((n, w) => n + w + 6, -6);
  for (let current = -1; current < 10; current++) {
    for (let width = 230; width <= total + 10; width++) {
      const slots = visibleFolders(widths, width, current, 6, 32);
      if (current >= 0) assert.ok(slots.includes(current));
      assert.deepEqual([...new Set(slots)].sort((a, b) => a - b), slots);
      const occupied = slots.reduce((n, i) => n + widths[i] + 6, slots.length < 10 ? 32 : -6);
      assert.ok(occupied <= width);
      assert.equal(slots.length === 10, width >= total);
    }
  }
});
