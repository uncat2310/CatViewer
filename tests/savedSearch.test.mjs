import { test } from 'node:test';
import assert from 'node:assert/strict';
import { localTags, taggedGallery, readSearches, tagColor, tagPaint, validSearch } from '../src/savedSearch.ts';

test('tag color indexes preserve the first match and follow palette replacements', () => {
  const group = { namespace: 'artist' };
  const items = [{ key: 'artist:a', color: 0 }, { key: 'artist:a', color: 25 }];
  assert.equal(tagColor(group, 'A', items), 0);
  assert.equal(tagColor(group, 'A', items.slice(1)), 25);
  assert.equal(tagColor(group, 'A', items), 0);
});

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

test('account colors follow only the original tag and namespace, with detail taking precedence', () => {
  const catalog = [{ key: 'language:chinese', color: 0x149b79 }, { key: 'artist:some name', color: 0xabc }];
  const group = { namespace: 'language' };
  assert.equal(tagColor(group, 'chinese', catalog), 0x149b79);
  assert.equal(tagColor(group, 'chinese'), undefined);
  assert.equal(tagColor(group, '中文', catalog), undefined);
  assert.equal(tagColor({ namespace: 'artist' }, 'Some_Name', catalog), 0xabc);
  assert.equal(tagColor({ namespace: 'character' }, 'Some_Name', catalog), undefined);
  assert.equal(tagColor({ ...group, colors: { chinese: 0 } }, 'chinese', catalog), 0);
});

test('history uses account rules after reload, never colors a same-name tag in another group', () => {
  const book = {url:'example', language:'Chinese', tags:[]};
  const palette = {'language:chinese': 0x149b79};
  assert.deepEqual(localTags(book, palette).highlights, [0x149b79]);
  const saved = taggedGallery(book, [
    {namespace:'artist', tags:['chinese']},
    {namespace:'language', tags:['chinese'], translations:{chinese:'汉语'}},
  ]);
  const restored = localTags(JSON.parse(JSON.stringify(saved)), palette);
  assert.equal(restored.list_tags[0].label, '汉语');
  assert.equal(restored.list_tags[1].color, null);
  assert.deepEqual(localTags(restored, {}).highlights, []);
});
