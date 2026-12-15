export function namedFirst<T extends { slot: number; name: string }>(folders: T[]): T[] {
  const standard = (f: T) => ['', `Favorites ${f.slot}`, `收藏夹 ${f.slot + 1}`].includes(f.name.trim());
  return [...folders].sort((a, b) => Number(standard(a)) - Number(standard(b)) || a.slot - b.slot);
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
  const buttons = [...strip.querySelectorAll<HTMLButtonElement>('[data-fav-folder]')];
  const more = strip.querySelector<HTMLButtonElement>('.folder-more')!;
  const update = () => {
    const gap = parseFloat(getComputedStyle(strip).columnGap);
    const shown = visibleFolders(buttons.map(b => b.getBoundingClientRect().width), Math.floor(strip.getBoundingClientRect().width),
      buttons.findIndex(b => b.classList.contains('active')), gap, more.getBoundingClientRect().width);
    more.classList.toggle('folded', shown.length === buttons.length);
    buttons.forEach((b, i) => b.classList.toggle('folded', !shown.includes(i)));
  };
  more.onclick = event => {
    // The native popover target prevents light dismissal before this click.
    // Let the shared context menu handle the toggle and focus exactly once.
    event.preventDefault();
    show(more, buttons.filter(b => b.classList.contains('folded')));
  };
  const observer = new ResizeObserver(update);
  observer.observe(strip);
  for (const button of buttons) observer.observe(button);
  update();
  return observer;
}
