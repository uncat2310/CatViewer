export function namedFirst<T extends { slot: number; name: string }>(folders: T[]): T[] {
  const standard = (f: T) => ['', `Favorites ${f.slot}`, `收藏夹 ${f.slot + 1}`].includes(f.name.trim());
  return [...folders].sort((a, b) => Number(standard(a)) - Number(standard(b)) || a.slot - b.slot);
}

export function readFolderOrder(raw: string | null): number[] | null {
  if (!raw || !/^\d{10}$/.test(raw) || new Set(raw).size !== 10) return null;
  return Array.from(raw, Number);
}

export function sortFolders<T extends { slot: number; name: string }>(folders: T[], order: number[] | null) {
  if (!order) return namedFirst(folders);
  const bySlot = new Map(folders.map(folder => [folder.slot, folder]));
  return order.flatMap(slot => bySlot.has(slot) ? [bySlot.get(slot)!] : []);
}

export function moveFolder(order: number[], slot: number, delta: number) {
  const from = order.indexOf(slot);
  const to = from + delta;
  if (from < 0 || to < 0 || to >= order.length) return order;
  const next = order.slice();
  next.splice(from, 1);
  next.splice(to, 0, slot);
  return next;
}

// Keep a whole number of buttons, including the current selection.
export function visibleFolders(widths: number[], space: number, selected: number, gap: number, menu: number) {
  if (widths.reduce((sum, w) => sum + w + gap, -gap) <= space) return widths.map((_, i) => i);
  const shown: number[] = [];
  let remaining = space - menu;
  if (selected >= 0 && selected < widths.length) {
    shown.push(selected);
    remaining -= widths[selected] + gap;
  }
  for (let i = 0; i < widths.length; i++) {
    if (i === selected) continue;
    remaining -= widths[i] + gap;
    if (remaining < 0) break;
    shown.push(i);
  }
  return shown.sort((a, b) => a - b);
}

export function bindFolderStrip(strip: HTMLElement, show: (opener: HTMLButtonElement, items: HTMLButtonElement[]) => void) {
  const buttons = () => [...strip.querySelectorAll<HTMLButtonElement>('[data-fav-folder]')];
  const more = strip.querySelector<HTMLButtonElement>('.folder-more')!;
  const update = () => {
    const current = buttons();
    const gap = parseFloat(getComputedStyle(strip).columnGap);
    const shown = visibleFolders(current.map(b => b.getBoundingClientRect().width), Math.floor(strip.getBoundingClientRect().width),
      current.findIndex(b => b.classList.contains('active')), gap, more.getBoundingClientRect().width);
    more.classList.toggle('folded', shown.length === current.length);
    current.forEach((b, i) => b.classList.toggle('folded', !shown.includes(i)));
  };
  more.onclick = event => {
    // The native popover target prevents light dismissal before this click.
    // Let the shared context menu handle the toggle and focus exactly once.
    event.preventDefault();
    show(more, buttons().filter(b => b.classList.contains('folded')));
  };
  const observer = new ResizeObserver(update);
  observer.observe(strip);
  for (const button of buttons()) observer.observe(button);
  update();
  return { update, disconnect: () => observer.disconnect() };
}

// Keep the DOM order stable during the gesture. Only the moving range needs a transform.
export function bindFolderDrag(list: HTMLElement, commit: (slot: number, delta: number) => void) {
  const handles = () => Array.from(list.querySelectorAll<HTMLButtonElement>('[data-handle]'));
  let cancel: (() => void) | undefined;
  list.onkeydown = event => {
    const handle = (event.target as HTMLElement).closest<HTMLButtonElement>('[data-handle]');
    if (!handle || cancel) return;
    const items = handles();
    const index = items.indexOf(handle);
    const to = ({ ArrowUp: index - 1, ArrowDown: index + 1, Home: 0, End: items.length - 1 } as Record<string, number>)[event.key];
    if (to === undefined) return;
    event.preventDefault();
    if (to >= 0 && to < items.length && to !== index) commit(Number(handle.dataset.handle), to - index);
  };

  list.onpointerdown = event => {
    const handle = (event.target as HTMLElement).closest<HTMLButtonElement>('[data-handle]');
    if (!handle || !event.isPrimary || event.button !== 0 || cancel) return;
    const items = handles();
    const rows = items.map(item => item.closest<HTMLElement>('.folder-option')!);
    const from = items.indexOf(handle);
    const lifted = rows[from];
    // A second drag can start while the previous drop is still settling.
    for (const row of rows) for (const animation of row.getAnimations()) animation.finish();
    const rects = rows.map(row => row.getBoundingClientRect());
    const bounds = list.getBoundingClientRect();
    const start = rects[from];
    const stride = start.height + parseFloat(getComputedStyle(list).rowGap);
    const scroll = list.scrollTop;
    const id = event.pointerId;
    let y = event.clientY;
    let target = from;
    let frame = 0;
    let lastTime = performance.now();
    handle.setPointerCapture(id);
    lifted.classList.add('dragging');

    function update() {
      const dy = Math.min(rects[rects.length - 1].bottom - start.bottom,
        Math.max(rects[0].top - start.top, y - event.clientY + list.scrollTop - scroll));
      lifted.style.transform = `translateY(${dy}px)`;
      let next = from;
      while (next > 0 && start.top + dy < rects[next - 1].top + rects[next - 1].height / 2) next--;
      while (next + 1 < rows.length && start.bottom + dy > rects[next + 1].top + rects[next + 1].height / 2) next++;
      if (next === target) return;
      target = next;
      rows.forEach((row, i) => {
        if (i === from) return;
        const shift = i > from && i <= target ? -stride : i >= target && i < from ? stride : 0;
        row.style.transform = shift ? `translateY(${shift}px)` : '';
      });
    }

    function tick(now: number) {
      const edge = Math.min(42, bounds.height / 4);
      const speed = Math.min(1, Math.max(-1, Math.min(0, y - bounds.top - edge) / edge
        + Math.max(0, y - bounds.bottom + edge) / edge));
      const before = list.scrollTop;
      if (speed) list.scrollTop += speed * Math.min(40, now - lastTime) * 0.48;
      lastTime = now;
      update();
      frame = speed && list.scrollTop !== before ? requestAnimationFrame(tick) : 0;
    }
    handle.onpointermove = move => {
      if (move.pointerId !== id) return;
      y = move.clientY;
      if (!frame) {
        lastTime = performance.now() - 16;
        frame = requestAnimationFrame(tick);
      }
    };
    function finish(save: boolean) {
      cancelAnimationFrame(frame);
      cancel = undefined;
      handle!.onpointermove = handle!.onpointerup = handle!.onpointercancel = handle!.onlostpointercapture = null;
      if (handle!.hasPointerCapture(id)) handle!.releasePointerCapture(id);
      lifted.classList.remove('dragging');
      if (save && target !== from) commit(Number(handle!.dataset.handle), target - from);
      else rows.forEach(row => { row.style.transform = ''; });
    }
    cancel = () => finish(false);
    handle.onpointercancel = handle.onlostpointercapture = cancel;
    handle.onpointerup = up => {
      if (up.pointerId !== id) return;
      y = up.clientY;
      update();
      finish(true);
    };
  };
  return () => cancel?.();
}
