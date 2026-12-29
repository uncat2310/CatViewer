type Prepared = {
  image: HTMLImageElement;
  ready: boolean;
  decoded: Promise<boolean>;
};

// Keep the native image element and its one decode operation together. A canvas
// is suitable for a page-turn snapshot, but would flatten a GIF or animated WebP.
export class ReaderImages {
  private readonly pending = new Map<string, Prepared>();

  warm(url: string, create: () => HTMLImageElement) {
    if (this.pending.has(url)) return;
    const image = create();
    const item: Prepared = {
      image,
      ready: false,
      decoded: image.decode().then(() => {
        item.ready = true;
        return true;
      }, () => {
        if (this.pending.get(url) === item) this.pending.delete(url);
        return false;
      }),
    };
    this.pending.set(url, item);
  }

  take(url: string) {
    const item = this.pending.get(url);
    this.pending.delete(url);
    return item;
  }

  drop(url: string) {
    const item = this.take(url);
    if (item && !item.image.isConnected) item.image.removeAttribute('src');
  }

  retain(wanted: ReadonlySet<string>) {
    for (const url of this.pending.keys()) if (!wanted.has(url)) this.drop(url);
  }

  clear() {
    for (const url of this.pending.keys()) this.drop(url);
  }
}
