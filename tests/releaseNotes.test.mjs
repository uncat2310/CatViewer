import { test } from 'node:test';
import assert from 'node:assert/strict';
import { releaseNotes } from '../src/releaseNotes.ts';

test('update summary uses at most four short points without hashes or Markdown', () => {
  const body = '### 更新\r\n- **同步**\r\n- 修复\n<details>\n<summary>SHA-256</summary>\n123\n</details>';
  assert.equal(releaseNotes(body), '• 同步\n• 修复');
  assert.equal(releaseNotes('- A\n- B\n- C\n- D\n- E'), '• A\n• B\n• C\n• D');
});
test('missing notes, links, long titles and non-checksum details', () => {
  assert.equal(releaseNotes('  '), '');
  assert.equal(releaseNotes('[说明](https://example.org)'), '说明');
  assert.equal(releaseNotes('📚'.repeat(60)), '📚'.repeat(55) + '…');
  assert.match(releaseNotes('<details><summary>修复</summary>滚动</details>'), /滚动/);
});
