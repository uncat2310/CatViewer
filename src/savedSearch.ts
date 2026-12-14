export interface SavedSearch {
  query: string;
  mask: number;
}

export function validSearch(item: SavedSearch, allBits: number): boolean {
  return !!item && typeof item.query === 'string' && Number.isInteger(item.mask)
    && item.mask >= 0 && item.mask < allBits && (item.mask !== 0 || !!item.query.trim());
}

export function readSearches(data: string | null, allBits: number): SavedSearch[] {
  try {
    const list = JSON.parse(data ?? '[]');
    return Array.isArray(list) ? list.filter(item => validSearch(item, allBits)) : [];
  } catch {
    return [];
  }
}

export function tagPaint(rgb: unknown) {
  if (typeof rgb !== 'number' || !Number.isInteger(rgb) || rgb < 0 || rgb > 0xffffff) return null;
  const [r, g, b] = [16, 8, 0].map(shift => {
    const value = ((rgb >> shift) & 255) / 255;
    return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
  });
  return {
    background: '#' + rgb.toString(16).padStart(6, '0'),
    foreground: 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.179 ? 'black' : 'white',
  };
}
