import type { Gallery, TagGroup } from './types';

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

type TagList = readonly { key: string; color: number | null }[];
const colorIndexes = new WeakMap<TagList, Map<string, number | null>>();

function catalogColor(catalog: TagList | undefined, key: string) {
  if (!catalog?.length) return undefined;
  let colors = colorIndexes.get(catalog);
  if (!colors) {
    colors = new Map();
    for (const tag of catalog) if (!colors.has(tag.key)) colors.set(tag.key, tag.color);
    colorIndexes.set(catalog, colors);
  }
  return colors.get(key);
}

const tagKey = (namespace: string, tag: string) => (namespace + ':' + tag.trim()).replaceAll('_', ' ').toLowerCase();

export function tagColor(group: { namespace: string; colors?: Record<string, number> }, tag: string, catalog?: TagList) {
  return group.colors?.[tag] ?? catalogColor(catalog, tagKey(group.namespace, tag));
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

export function taggedGallery(gallery: Gallery, groups: TagGroup[], source?: Gallery, palette: Record<string, number> = {}): Gallery {
  const known = source?.url === gallery.url ? source.list_tags : undefined;
  const tags = groups.flatMap(group => group.tags.map(tag => {
    const key = tagKey(group.namespace, tag);
    const color = group.colors?.[tag] ?? catalogColor(known, key) ?? palette[key] ?? null;
    return { key, label: group.translations?.[tag] ?? tag, color };
  }));
  return { ...gallery, list_tags: tags.length ? tags : known ?? gallery.list_tags };
}

export function localTags(gallery: Gallery, palette: Record<string, number>): Gallery {
  const raw = gallery.tags?.length ? gallery.tags : gallery.language ? ['language:' + gallery.language] : [];
  const saved = gallery.list_tags?.length ? gallery.list_tags : raw.map(tag => {
    const key = tag.trim().replaceAll('_', ' ').toLowerCase();
    const label = key === 'language:chinese' ? '汉语' : key === 'language:japanese' ? '日语' : tag.slice(tag.indexOf(':') + 1);
    return { key, label };
  });
  const tags = saved.map(({ key, label }) => ({ key, label, color: palette[key] ?? null }));
  const marked = tags.filter(t => t.color != null);
  return {
    ...gallery,
    list_tags: [...marked, ...tags.filter(t => t.color == null)],
    highlights: [...new Set(marked.map(t => t.color!))].slice(0, 4),
  };
}
