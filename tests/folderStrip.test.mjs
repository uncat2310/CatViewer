import { test } from 'node:test';
import assert from 'node:assert/strict';
import { bindFolderDrag, namedFirst, visibleFolders, readFolderOrder, moveFolder, sortFolders } from '../src/folderStrip.ts';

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

test('saved slot order survives consecutive renames, moves, missing rows and corrupt storage', () => {
  const rows = Array.from({ length: 10 }, (_, slot) => ({ slot, name: slot === 2 ? 'A' : '' }));
  const original = namedFirst(rows).map(f => f.slot);
  const order = moveFolder(original, 9, -9);
  rows[5].name = rows[9].name = 'A';
  const saved = readFolderOrder(order.join(''));
  assert.deepEqual(sortFolders(rows, saved).map(f => f.slot), [9,2,0,1,3,4,5,6,7,8]);
  assert.deepEqual(sortFolders([rows[2], rows[9]], saved), [rows[9], rows[2]]);
  assert.deepEqual(moveFolder(order, 9, 9), original);
  assert.equal(moveFolder(order, 9, -1), order);
  for (const invalid of [null, '', '0000000000', '012345678x']) assert.equal(readFolderOrder(invalid), null);
});

test('handle previews adjacent shifts, restores on cancel and commits a single move on release', t => {
  const frames = new Map();
  const frame = fn => { frames.set(1, fn); return 1; };
  const globals = { requestAnimationFrame: frame, cancelAnimationFrame: id => frames.delete(id),
    getComputedStyle: () => ({ rowGap: '2px' }) };
  for (const [key, value] of Object.entries(globals)) {
    const previous = Object.getOwnPropertyDescriptor(globalThis, key);
    t.after(() => previous ? Object.defineProperty(globalThis, key, previous) : delete globalThis[key]);
    globalThis[key] = value;
  }
  const rows = [7, 0, 2].map((slot, i) => ({
    style: {}, classList: new Set(), getAnimations: () => [],
    getBoundingClientRect: () => ({ top: i * 42, bottom: i * 42 + 40, height: 40 }),
    slot
  }));
  const handles = rows.map(row => {
    row.classList.remove = row.classList.delete;
    return {
      dataset: { handle: String(row.slot) }, setPointerCapture() {}, hasPointerCapture: () => false,
      closest(selector) { return selector === '.folder-option' ? row : this; }
    };
  });
  const list = { scrollTop: 0, querySelectorAll: () => handles,
    getBoundingClientRect: () => ({ top: -50, bottom: 200, height: 250 }) };
  const moves = [];
  const cancel = bindFolderDrag(list, (...args) => moves.push(args));
  const down = { target: handles[0], clientY: 20, pointerId: 11, isPrimary: true, button: 0 };
  list.onpointerdown(down);
  handles[0].onpointermove({ ...down, clientY: 110 });
  frames.get(1)(performance.now());
  assert.deepEqual(rows.map(r => r.style.transform), ['translateY(84px)', 'translateY(-42px)', 'translateY(-42px)']);
  cancel();
  assert.ok(rows.every(r => r.style.transform === ''));
  assert.deepEqual(moves, []);
  list.onpointerdown(down);
  handles[0].onpointerup({ ...down, clientY: 105 });
  assert.deepEqual(moves, [[7, 2]]);
  const key = { target: handles[1], preventDefault() {} };
  list.onkeydown({ ...key, key: 'Home' });
  list.onkeydown({ ...key, key: 'End' });
  assert.deepEqual(moves.slice(1), [[0, -1], [0, 1]]);
});
