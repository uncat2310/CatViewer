import { api, thumbSrc } from './api';
import type { Detail, PreviewItem } from './types';

type Sheet = { image: HTMLImageElement; ready: Promise<void> };

// One reader owns a small window of decoded contact sheets. No page bytes or
// login data are copied to persistent storage by the preview path.
export class ReaderPreviews {
  private groups = new Map<number, Promise<Detail>>();
  private sheets = new Map<string, Sheet>();
  private disposed = false;

  constructor(private book: Detail) {}

  dispose() {
    this.disposed = true;
    this.groups.clear();
    this.sheets.clear();
  }

  group(index: number) {
    if (index === this.book.current_overview_page) return Promise.resolve(this.book);
    const cached = this.groups.get(index);
    if (cached) return cached;
    const job = api.detail(this.book.gallery.url, index, false).then(detail => {
      if (detail.gallery.gid !== this.book.gallery.gid || detail.current_overview_page !== index) {
        throw new Error('预览页不匹配');
      }
      return detail;
    });
    this.groups.set(index, job);
    if (this.groups.size > 3) this.groups.delete(this.groups.keys().next().value!);
    void job.catch(() => { if (this.groups.get(index) === job) this.groups.delete(index); });
    return job;
  }

  private async item(page: number) {
    const group = Math.floor((page - 1) / Math.max(1, this.book.page_size));
    if (group < 0 || group >= this.book.total_overview_pages) return;
    const detail = await this.group(group);
    const item = detail.previews[page];
    if (!this.disposed && item?.page === page && item.thumb_url) return item;
  }

  private sheet(item: PreviewItem) {
    const url = thumbSrc(item.thumb_url!, this.book.gallery.url);
    const cached = this.sheets.get(url);
    if (cached) return cached;
    const image = new Image();
    image.decoding = 'async';
    image.src = url;
    const sheet = { image, ready: image.decode() };
    this.sheets.set(url, sheet);
    if (this.sheets.size > 6) this.sheets.delete(this.sheets.keys().next().value!);
    void sheet.ready.catch(() => { if (this.sheets.get(url) === sheet) this.sheets.delete(url); });
    return sheet;
  }

  warm(page: number) {
    if (page < 1 || page > this.book.total) return;
    void this.item(page).then(item => item && this.sheet(item).ready).catch(() => {});
  }

  async draw(page: number) {
    const item = await this.item(page);
    if (!item || this.disposed) return;
    const { image, ready } = this.sheet(item);
    await ready;
    if (this.disposed) return;
    const x = -(item.sprite_x ?? 0);
    const y = -(item.sprite_y ?? 0);
    const width = item.width ?? image.naturalWidth;
    const height = item.height ?? image.naturalHeight;
    if (x < 0 || y < 0 || width <= 0 || height <= 0 ||
        x + width > image.naturalWidth || y + height > image.naturalHeight) return;
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    canvas.className = 'reader-img reader-preview';
    canvas.setAttribute('aria-label', '第 ' + page + ' 页预览');
    const context = canvas.getContext('2d');
    if (!context) return;
    context.drawImage(image, x, y, width, height, 0, 0, width, height);
    return canvas;
  }
}
