import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ReaderImages } from '../src/readerImages.ts';

function fixture() {
  const { promise, resolve, reject } = Promise.withResolvers();
  const image = {
    isConnected: false,
    releases: 0,
    decodes: 0,
    decode() { this.decodes++; return promise; },
    removeAttribute(key) { assert.equal(key, 'src'); this.releases++; },
  };
  return { image, resolve, reject };
}

test('a spread adopts the native element and in-flight decode exactly once', async () => {
  const pages = new ReaderImages();
  const { image, resolve } = fixture();
  pages.warm('a.gif', () => image);
  pages.warm('a.gif', () => assert.fail('duplicate request'));
  const entry = pages.take('a.gif');
  assert.equal(entry.image, image);
  assert.equal(entry.ready, false);
  resolve();
  assert.equal(await entry.decoded, true);
  assert.equal(entry.ready, true);
  assert.equal(image.decodes, 1);
  pages.clear();
  assert.equal(image.releases, 0);
});

test('evict only abandoned preloads, never clear the visible page', () => {
  const pages = new ReaderImages();
  const [visible, kept, stale] = [fixture(), fixture(), fixture()];
  visible.image.isConnected = true;
  for (const [key, item] of Object.entries({visible, kept, stale})) pages.warm(key, () => item.image);
  pages.retain(new Set(['kept']));
  assert.equal(visible.image.releases, 0);
  assert.equal(stale.image.releases, 1);
  assert.equal(kept.image.releases, 0);
  pages.clear();
  assert.equal(kept.image.releases, 1);
});

test('a late decode failure cannot remove a newer reload', async () => {
  const pages = new ReaderImages();
  const old = fixture();
  const fresh = fixture();
  pages.warm('image', () => old.image);
  pages.drop('image');
  pages.warm('image', () => fresh.image);
  old.reject(new Error('aborted'));
  fresh.resolve();
  await Promise.resolve();
  assert.equal(pages.take('image').image, fresh.image);
  assert.equal(old.image.releases, 1);
});
