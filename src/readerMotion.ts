import type { AppSettings } from './types';

type Size = { width: number; height: number };
export function clampZoom(value: number) {
  return Number.isFinite(value) ? Math.min(6, Math.max(.35, value)) : 1;
}

export function pageScale(pages: Size[], viewport: Size, fit: AppSettings['fit_mode'], zoom: number) {
  if (fit === 'original' || !pages.length) return zoom;
  const width = pages.reduce((sum, page) => sum + page.width, 0);
  const height = Math.max(...pages.map(page => page.height));
  const scale = Math.max(1, viewport.width - 4 * (pages.length - 1)) / Math.max(1, width);
  return zoom * (fit === 'width' ? scale : Math.min(scale, viewport.height / Math.max(1, height)));
}

export function turnDirection(delta: number, mode: AppSettings['reader_mode']) {
  const stride = mode.startsWith('double') ? 2 : 1;
  if (mode === 'webtoon' || Math.abs(delta) !== stride) return 0;
  return mode === 'double-rtl' ? -Math.sign(delta) : Math.sign(delta);
}

function reducedMotion() {
  return matchMedia('(prefers-reduced-motion: reduce)').matches;
}

// Animate decoded nodes only. The old spread is removed on interruption, too.
function animateTurn(stage: HTMLElement, old: HTMLElement, next: HTMLElement, rect: DOMRect,
                     direction: number, effect: AppSettings['page_turn']) {
  const dest = next.getBoundingClientRect();
  const forward = direction > 0;
  const moving = forward ? old : next;
  const still = forward ? next : old;
  old.className = 'reader-outgoing';
  old.inert = true;
  Object.assign(old.style, { position: 'fixed', top: rect.top + 'px', left: rect.left + 'px' });
  stage.append(old);
  stage.classList.add('turning');
  moving.style.zIndex = '1';
  const timing: KeyframeAnimationOptions = {
    duration: effect === 'curl' ? 315 : 205,
    easing: 'cubic-bezier(.24,.68,.26,1)',
    direction: forward ? 'normal' : 'reverse',
    fill: 'both',
  };
  const distance = Math.ceil((rect.width + dest.width) / 2);
  const shift = (x: number) => ({ transform: 'translate3d(' + x + 'px,0,0)' });
  let frames: Keyframe[] = [shift(0), shift(-distance)];
  let second: Animation | undefined;
  if (effect === 'slide') {
    second = still.animate([shift(distance), shift(0)], timing);
  } else if (effect === 'curl') {
    moving.classList.add('turn-fold');
    frames = [
      { transform: 'perspective(1800px) rotateY(0deg)', clipPath: 'polygon(0 0, 100% 0, 100% 100%, 0 100%)' },
      { transform: 'perspective(1800px) rotateY(-15deg)', clipPath: 'polygon(0 0, 62% 0, 44% 100%, 0 100%)', offset: .48 },
      { transform: 'perspective(1800px) rotateY(-48deg)', clipPath: 'polygon(0 0, 0 0, 0 100%, 0 100%)' },
    ];
    second = moving.animate([{ transform: 'translateX(115%)' }, { transform: 'translateX(-56%)' }],
      { ...timing, pseudoElement: '::after' });
  } else {
    moving.classList.add('turn-cover');
  }
  const primary = moving.animate(frames, timing);
  const cleanup = () => {
    second?.cancel();
    old.remove();
    if (next.parentElement !== stage) return;
    next.classList.remove('turn-cover', 'turn-fold');
    next.style.zIndex = '';
    stage.classList.remove('turning');
    primary.onfinish = null;
    primary.cancel();
  };
  primary.onfinish = cleanup;
  return cleanup;
}

export function bindReaderMotion(stage: HTMLElement, settings: () => AppSettings, step: (n: number) => void,
                                 releaseAnchor: () => void) {
  let zoom = 1;
  let stopTurn: (() => void) | undefined;
  const label = document.getElementById('zoom-percent')!;
  const range = document.querySelector<HTMLInputElement>('#reader-zoom')!;
  const plus = document.querySelector<HTMLButtonElement>('#zoom-plus')!;
  const minus = document.querySelector<HTMLButtonElement>('#zoom-minus')!;
  const current = () => stage.querySelector<HTMLElement>('.reader-spread');
  const webtoon = () => settings().reader_mode === 'webtoon';

  function layout() {
    const spread = current();
    if (!spread) return;
    const images = Array.from(spread.querySelectorAll('img'));
    const sizes = images.map(img => ({ width: img.naturalWidth || 260, height: img.naturalHeight || 350 }));
    const scale = pageScale(sizes, { width: stage.clientWidth, height: stage.clientHeight }, settings().fit_mode, zoom);
    images.forEach((img, i) => {
      img.style.width = Math.floor(scale * sizes[i].width) + 'px';
      img.style.height = Math.floor(scale * sizes[i].height) + 'px';
    });
  }
  const observer = new ResizeObserver(layout);
  observer.observe(stage);
  stage.addEventListener('load', event => {
    if ((event.target as Element).closest('.reader-spread')) layout();
  }, true);

  function setZoom(value: number, x = stage.clientWidth / 2, y = stage.clientHeight / 2) {
    const scale = clampZoom(value);
    if (zoom === scale) return;
    if (stage.classList.contains('turning')) stopTurn?.();
    releaseAnchor();
    const target = current() ?? document.elementFromPoint(x, y)?.closest('.webtoon-slot')
      ?? document.elementFromPoint(stage.clientWidth / 2, y)?.closest('.webtoon-slot');
    const before = target?.getBoundingClientRect();
    zoom = scale;
    stage.style.setProperty('--reader-zoom', String(zoom));
    stage.classList.toggle('zoomed', zoom !== 1);
    label.textContent = Math.round(zoom * 100) + '%';
    range.value = String(Math.round(zoom * 100));
    minus.disabled = zoom <= .35;
    plus.disabled = zoom >= 6;
    layout();
    if (target && before?.width && before.height) {
      const after = target.getBoundingClientRect();
      stage.scrollBy(after.left - x + (x - before.left) * after.width / before.width,
                     after.top - y + (y - before.top) * after.height / before.height);
    }
  }

  range.oninput = () => setZoom(range.valueAsNumber / 100);
  plus.onclick = () => setZoom(zoom * 1.25);
  minus.onclick = () => setZoom(zoom / 1.25);
  document.getElementById('zoom-reset')!.onclick = () => setZoom(1);
  stage.addEventListener('wheel', e => {
    if (!e.ctrlKey) return;
    e.preventDefault();
    const delta = e.deltaMode === 0 ? e.deltaY : e.deltaY * 32;
    setZoom(zoom * Math.exp(-Math.max(-200, Math.min(200, delta)) * .00223), e.clientX, e.clientY);
  }, { passive: false });

  stage.addEventListener('dblclick', e => {
    if ((e.target as Element).closest('button')) return;
    e.preventDefault();
    const x = e.clientX / stage.clientWidth;
    if (webtoon() || zoom !== 1 || (x >= .32 && x <= .68)) {
      setZoom(zoom === 1 ? 2 : 1, e.clientX, e.clientY);
    }
  });

  let drag: { id: number; x: number; y: number; left: number; top: number; pan: boolean } | undefined;
  let moved = false;
  stage.addEventListener('pointerdown', e => {
    if (!e.isPrimary || e.button !== 0 || (e.target as Element).closest('button')) return;
    moved = false;
    const pan = zoom !== 1 || webtoon() || stage.scrollWidth > stage.clientWidth || stage.scrollHeight > stage.clientHeight;
    drag = { id: e.pointerId, x: e.clientX, y: e.clientY, left: stage.scrollLeft, top: stage.scrollTop, pan };
  });
  stage.addEventListener('pointermove', e => {
    if (!drag || e.pointerId !== drag.id || !(e.buttons & 1)) return;
    const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
    if (!moved && Math.hypot(dx, dy) < 5) return;
    if (!moved) {
      stage.setPointerCapture(e.pointerId);
      stage.classList.add('dragging');
      releaseAnchor();
      moved = true;
    }
    if (drag.pan) stage.scrollTo(drag.left - dx, drag.top - dy);
  });
  function endDrag(e: PointerEvent) {
    if (!drag || e.pointerId !== drag.id) return;
    const dx = e.clientX - drag.x;
    if (moved && !drag.pan && e.type === 'pointerup' && Math.abs(dx) > Math.max(48, Math.abs(e.clientY - drag.y))) {
      step(Math.sign(dx) * (settings().reader_mode === 'double-rtl' ? 1 : -1));
    }
    drag = undefined;
    stage.classList.remove('dragging');
  }
  stage.addEventListener('pointerup', endDrag);
  stage.addEventListener('pointercancel', endDrag);
  stage.addEventListener('click', e => {
    if (!moved || !e.detail || (e.target as Element).closest('button')) return;
    moved = false;
    e.preventDefault();
    e.stopPropagation();
  }, true);

  return {
    dispose: () => { observer.disconnect(); stopTurn?.(); },
    reset: () => setZoom(1),
    zoomed: () => zoom !== 1,
    zoomBy: (factor: number) => setZoom(factor ? zoom * factor : 1),
    commit(next: HTMLElement, direction: number) {
      const old = current();
      const effect = settings().page_turn;
      const ready = (node: HTMLElement) => Array.from(node.querySelectorAll('img')).every(i => i.naturalWidth > 0);
      const rect = direction && old && zoom === 1 && effect !== 'none' && !reducedMotion()
        && !stage.classList.contains('turning') && ready(old) && ready(next) ? old.getBoundingClientRect() : null;
      stopTurn?.();
      stopTurn = undefined;
      stage.replaceChildren(next);
      stage.scrollTo(0, 0);
      layout();
      if (old && rect) stopTurn = animateTurn(stage, old, next, rect, direction, effect);
    },
  };
}
