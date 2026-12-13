// Run with Node 22.18+. Compare 2.1.15's sort-per-page with the current index, without DOM or I/O.
import assert from 'node:assert/strict';
import { performance } from 'node:perf_hooks';
import { LibraryIndex } from '../src/indexes.ts';

const data = Array.from({ length: 10_000 }, (_, i) => ({
  gallery: { url: String(i) }, page: i + 1, visited: (i * 7919) % 10_000,
}));
const entries = new Map(data.map(e => [e.gallery.url, e]));
const index = new LibraryIndex();
const before = () => [...entries.values()].filter(e => e.page > 0).sort((a, b) => b.visited - a.visited);
const after = () => index.list('history');
function run(read) {
  const start = performance.now();
  let sum = 0;
  for (let i = 0; i < 120; i++) {
    const items = read().slice(i * 60, i * 60 + 60);
    for (const item of items) sum += item.page;
  }
  return { elapsed: performance.now() - start, sum };
}
const oldTimes = [], newTimes = [];
for (let i = 0; i < 12; i++) {
  index.replace(data);
  const old = run(before);
  const updated = run(after);
  assert.equal(old.sum, updated.sum);
  if (i >= 3) {
    oldTimes.push(old.elapsed);
    newTimes.push(updated.elapsed);
  }
}
const median = times => times.sort((a, b) => a - b)[4];
console.log('120 history pages including first sort, median ms:', median(oldTimes), '->', median(newTimes));
