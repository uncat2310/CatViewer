import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readSearches, tagPaint, validSearch } from '../src/savedSearch.ts';

test('saved searches keep the original tag operators and category mask', () => {
  const saved = [{ query: 'language:"japanese$" artist:one', mask: 17 }, { query: '', mask: 2 }];
  assert.deepEqual(readSearches(JSON.stringify(saved), 1023), saved);
  assert.deepEqual(readSearches('bad', 1023), []);
  assert.deepEqual(readSearches('[null,{},{"query":" ","mask":0}]', 1023), []);
  assert.equal(validSearch({ query: 'book', mask: 1023 }, 1023), false);
});

test('only numeric tag colors become CSS, with legible text on both backgrounds', () => {
  assert.deepEqual(tagPaint(0x7f0000), { background: '#7f0000', foreground: 'white' });
  assert.equal(tagPaint(0xeeeeee).foreground, 'black');
  assert.equal(tagPaint('red;display:none'), null);
  assert.equal(tagPaint(-1), null);
});
