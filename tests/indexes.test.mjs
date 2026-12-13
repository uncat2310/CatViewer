// Node 22.18+ supports direct import of erasable TypeScript without a test bundler.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  LibraryIndex, DownloadIndex, appendGalleries, galleryByUrl, removeGallery, lastVisibleBoundary,
} from '../src/indexes.ts';

const gallery = gid => ({ gid, url: 'book:' + gid });
const entry = (gid, visited, favorite = true, page = 1) =>
  ({ gallery: gallery(gid), visited, favorite, page });

test('shelf order is stable across tied timestamps, and changes invalidate cached pages', () => {
  const index = new LibraryIndex();
  const a = entry(1, 7);
  const b = entry(2, 9, true, 0);
  const c = entry(3, 7, false);
  index.replace([a, b, c]);
  assert.deepEqual(index.list('history'), [a, c]);
  assert.deepEqual(index.list('favorites'), [b, a]);
  assert.equal(index.list('favorites'), index.list('favorites'));
  const updated = entry(3, 11);
  index.put(updated);
  assert.deepEqual(index.list('history'), [updated, a]);
  assert.deepEqual(index.list('favorites'), [updated, b, a]);
  index.delete(a.gallery.url);
  assert.deepEqual(index.list('history'), [updated]);
  index.replace([b]);
  assert.deepEqual(index.list('history'), []);
  assert.deepEqual(index.list('favorites'), [b]);
});

test('repeated progress events and removals cannot double count active downloads', () => {
  const downloads = new DownloadIndex();
  for (const id of [1, 1, 2]) downloads.put({ gallery: gallery(id), status: 'downloading' });
  assert.equal(downloads.activeCount, 2);
  downloads.put({ gallery: gallery(1), status: 'paused' });
  downloads.delete(2);
  downloads.delete(2);
  assert.equal(downloads.activeCount, 0);
});

test('independent feeds deduplicate overlapping pages and allow re-adding a removed title', () => {
  const feed = Array.from({ length: 2000 }, (_, id) => gallery(id));
  const other = [];
  const batch = [gallery(0), gallery(2000), gallery(2000)];
  assert.deepEqual(appendGalleries(feed, batch), [batch[1]]);
  assert.equal(galleryByUrl(feed).get('book:0'), feed[0]);
  removeGallery(feed, 0);
  assert.equal(galleryByUrl(feed).has('book:0'), false);
  assert.equal(appendGalleries(other, batch).length, 2);
  assert.equal(appendGalleries(feed, batch).length, 1);
});

test('floating page lookup matches a reverse scan, including shared rows and empty tails', () => {
  const rows = [0, 12, 12, 14, 33, Infinity];
  for (const anchor of [-1, 0, 11, 12, 13, 32, 33, 100]) {
    assert.equal(lastVisibleBoundary(rows.length, i => rows[i] <= anchor),
      Math.max(0, rows.findLastIndex(y => y <= anchor)));
  }
  let probes = 0;
  assert.equal(lastVisibleBoundary(10000, i => { probes++; return i <= 42; }), 42);
  assert.ok(probes <= 14);
});
