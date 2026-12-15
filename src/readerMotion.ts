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

// Translate inside the page area so neither sheet flashes in the side margins.
function animateTurn(stage: HTMLElement, old: HTMLElement, next: HTMLElement, direction: number,
                     effect: AppSettings['page_turn'], done: () => void) {
  const forward = direction > 0;
  const moving = forward ? old : next;
  const still = forward ? next : old;
  moving.style.zIndex = '1';
  const timing: KeyframeAnimationOptions = {
    duration: effect === 'curl' ? 235 : 170,
    easing: 'cubic-bezier(.23,.6,.32,1)',
    direction: forward ? 'normal' : 'reverse',
    fill: 'both',
  };
  const shift = (x: number) => ({ transform: 'translate3d(' + x + '%,0,0)' });
  const animations: Animation[] = [];
  if (effect === 'curl') {
    // Animate transform and opacity, keeping the gradient and clip static.
    moving.classList.add('turn-fold');
    animations.push(moving.animate([
      { transform: 'perspective(2400px) rotateY(0deg) scaleX(1)' },
      { transform: 'perspective(2400px) rotateY(42deg) scaleX(.83)', offset: .45 },
      { transform: 'perspective(2400px) rotateY(90deg) scaleX(.45)' },
    ], timing));
    animations.push(moving.animate([{ opacity: 0 }, { opacity: 1, offset: .4 }, { opacity: .75 }],
      { ...timing, pseudoElement: '::after' }));
  } else {
    if (effect === 'cover') moving.classList.add('turn-cover');
    animations.push(moving.animate([shift(0), shift(-100)], timing));
    if (effect === 'slide') animations.push(still.animate([shift(100), shift(0)], timing));
  }
  let finished = false;
  function finish() {
    if (finished) return;
    finished = true;
    old.remove();
    next.classList.remove('turn-cover', 'turn-fold');
    next.style.zIndex = '';
    stage.classList.remove('turning');
    stage.style.removeProperty('--turn-width');
    for (const animation of animations) {
      animation.onfinish = null;
      animation.cancel();
    }
    done();
  }
  animations[0].onfinish = finish;
  return {
    finish,
    hurry: () => animations.forEach(animation => animation.updatePlaybackRate(2.5)),
  };
}

export function bindReaderMotion(stage: HTMLElement, settings: () => AppSettings, step: (n: number) => void,
                                 releaseAnchor: () => void) {
  let zoom = 1;
  let turn: ReturnType<typeof animateTurn> | undefined;
  let pending: (() => void) | undefined;
  function interrupt() {
    pending = undefined;
    turn?.finish();
  }
  const label = document.getElementById('zoom-percent')!;
  const range = document.querySelector<HTMLInputElement>('#reader-zoom')!;
  const plus = document.querySelector<HTMLButtonElement>('#zoom-plus')!;
  const minus = document.querySelector<HTMLButtonElement>('#zoom-minus')!;
  const current = () => stage.querySelector<HTMLElement>('.reader-spread');
  const webtoon = () => settings().reader_mode === 'webtoon';

  function layout(spread = current()) {
    if (!spread) return;
    const images = Array.from(spread.querySelectorAll('img'));
    const sizes = images.map(img => ({ width: img.naturalWidth || 260, height: img.naturalHeight || 350 }));
    const scale = pageScale(sizes, { width: stage.clientWidth, height: stage.clientHeight }, settings().fit_mode, zoom);
    images.forEach((img, i) => {
      img.style.width = Math.floor(scale * sizes[i].width) + 'px';
      img.style.height = Math.floor(scale * sizes[i].height) + 'px';
    });
  }
  const observer = new ResizeObserver(() => { if (!turn) layout(); });
  observer.observe(stage);
  stage.addEventListener('load', event => {
    if ((event.target as Element).closest('.reader-spread')) layout();
  }, true);

  function setZoom(value: number, x = stage.clientWidth / 2, y = stage.clientHeight / 2) {
    const scale = clampZoom(value);
    if (zoom === scale) return;
    turn?.finish();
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

  function commit(next: HTMLElement, direction: number) {
    if (turn) {
      pending = () => commit(next, direction);
      return;
    }
    const old = current();
    const effect = settings().page_turn;
    const ready = (node: HTMLElement) => Array.from(node.querySelectorAll('img')).every(i => i.naturalWidth > 0);
    const animate = old && direction && zoom === 1 && effect !== 'none' && !reducedMotion()
      && ready(old) && ready(next);
    layout(next);
    if (animate && old) {
      const width = Math.max(old.offsetWidth, Array.from(next.querySelectorAll('img'))
        .reduce((sum, img) => sum + parseFloat(img.style.width) + 4, -4));
      const top = old.getBoundingClientRect().top;
      stage.style.setProperty('--turn-width', width + 'px');
      stage.classList.add('turning');
      old.className = 'reader-outgoing';
      old.inert = true;
      old.style.top = top + 'px';
      stage.append(next);
      stage.scrollTo(0, 0);
      turn = animateTurn(stage, old, next, direction, effect, () => {
        turn = undefined;
        const deliver = pending;
        pending = undefined;
        deliver?.();
      });
    } else {
      stage.replaceChildren(next);
      stage.scrollTo(0, 0);
    }
  }

  return {
    dispose: () => { observer.disconnect(); interrupt(); },
    prepare: (direction: number) => {
      pending = undefined;
      if (!direction) interrupt();
      else turn?.hurry();
    },
    reset: () => setZoom(1),
    zoomed: () => zoom !== 1,
    zoomBy: (factor: number) => setZoom(factor ? zoom * factor : 1),
    commit,
  };
}
