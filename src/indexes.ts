import type { DownloadItem, Entry, Gallery } from './types';

type Shelf = 'favorites' | 'history';

// The library replaces entries on write. Keep the two sorted views only until a write.
export class LibraryIndex {
  private readonly entries = new Map<string, Entry>();
  private sorted: Partial<Record<Shelf, Entry[]>> = {};

  get(url: string) {
    return this.entries.get(url);
  }

  put(entry: Entry) {
    this.entries.set(entry.gallery.url, entry);
    this.sorted = {};
  }

  delete(url: string) {
    if (this.entries.delete(url)) this.sorted = {};
  }

  replace(entries: Entry[]) {
    this.sorted = {};
    this.entries.clear();
    for (const entry of entries) this.entries.set(entry.gallery.url, entry);
  }

  list(kind: Shelf): readonly Entry[] {
    return this.sorted[kind] ??= [...this.entries.values()]
      .filter((entry) => kind === 'favorites' ? entry.favorite : entry.page > 0)
      .sort((a, b) => b.visited - a.visited);
  }
}

export class DownloadIndex {
  private readonly items = new Map<number, DownloadItem>();
  private active = 0;

  get activeCount() { return this.active; }
  get(id: number) { return this.items.get(id); }
  values() { return this.items.values(); }

  put(item: DownloadItem) {
    const id = item.gallery.gid;
    if (this.get(id)?.status === 'downloading') this.active--;
    if (item.status === 'downloading') this.active++;
    this.items.set(id, item);
  }

  delete(id: number) {
    if (this.get(id)?.status === 'downloading') this.active--;
    this.items.delete(id);
  }
}

// The index has exactly the lifetime of one tab's gallery array, including restored tabs.
const byCatalog = new WeakMap<Gallery[], Map<string, Gallery>>();

export function galleryByUrl(items: Gallery[]) {
  let index = byCatalog.get(items);
  if (!index) {
    index = new Map();
    for (const item of items) index.set(item.url, item);
    byCatalog.set(items, index);
  }
  return index;
}

export function appendGalleries(items: Gallery[], batch: Gallery[]) {
  const index = galleryByUrl(items);
  const fresh: Gallery[] = [];
  for (const item of batch) {
    if (index.has(item.url)) continue;
    index.set(item.url, item);
    items.push(item);
    fresh.push(item);
  }
  return fresh;
}

export function removeGallery(items: Gallery[], position: number) {
  items.splice(position, 1);
  byCatalog.delete(items);
}

// Page starts are ordered by grid row. Several pages may start on the same row.
export function lastVisibleBoundary(count: number, visible: (index: number) => boolean) {
  let lo = 0;
  let hi = count;
  while (lo < hi) {
    const mid = (lo + hi) >>> 1;
    if (visible(mid)) lo = mid + 1;
    else hi = mid;
  }
  return Math.max(0, lo - 1);
}
