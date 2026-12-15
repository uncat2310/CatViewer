// Release bodies are untrusted text. The full Markdown and checksums stay on the release page.
export function releaseNotes(body: string) {
  const text = body
    .replace(/<details\b[^>]*>\s*<summary>[^<]*(?:SHA-?256|校验值)[^<]*<\/summary>[\s\S]*?<\/details>/gi, '')
    .replace(/<\/?(?:details|summary)\b[^>]*>/gi, '\n')
    .replace(/\[([^\]\n]+)\]\(https?:\/\/[^)\n]*\)/g, '$1')
    .replace(/\*\*([^*\n]+)\*\*|`([^`\n]+)`/g, '$1$2')
    .replace(/^[ \t]*#{1,6}[ \t]+/gm, '')
    .replace(/^[ \t]*[-*+][ \t]+/gm, '• ')
    .replace(/\r/g, '').replace(/\n{3,}/g, '\n\n').trim();
  const lines = text.split('\n').map(line => line.trim()).filter(Boolean);
  const bullets = lines.filter(line => line.startsWith('• '));
  return (bullets.length ? bullets : lines).slice(0, 4).map(line => {
    const chars = Array.from(line);
    return chars.length > 56 ? chars.slice(0, 55).join('') + '…' : line;
  }).join('\n');
}
