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

// Same release thresholds as Android's PageTurnMotion. Velocity is in spread widths/s.
export function shouldFinishTurn(progress: number, velocity: number) {
  if (velocity < -.55) return false;
  return velocity > .75 || progress >= .22;
}

export const firstPaint = new WeakMap<HTMLElement, Promise<void>>();

export function waitForSpread(spread: HTMLElement) {
  return Promise.all(Array.from(spread.querySelectorAll<HTMLElement>('.reader-img-box'), box => firstPaint.get(box)));
}

function ready(node: HTMLElement) {
  return Array.from(node.querySelectorAll<HTMLElement>('.reader-img-box')).every(box => box.dataset.ready === 'true');
}

// Work in the peeling direction. Playing the same geometry backwards lays the
// sheet down again. Distances refer to the paper, never the window margins.
export function turnLayout(sheet: number, under: number, t: number) {
  const span = sheet + (under - sheet) * t;
  const travel = (sheet + under) / 2;
  return {
    span, travel,
    slideOut: -travel * t,
    slideIn: travel * (1 - t),
    // Only move the covered page if its right edge would fall short of the seam.
    coverIn: Math.max(0, (span - under) / 2),
    foldX: (sheet - span) / 2,
  };
}

// Reflect the turned part across x = intercept + slope * y. A reflection
// fixes every point on the crease and preserves all distances on the paper.
export function crease(width: number, height: number, t: number, tilt: number) {
  const depth = width * Math.min(t, 1 - t);
  const slope = Math.sign(tilt) * Math.min(Math.abs(tilt), 1.9 * depth / height);
  const top = width * (1 - t) - slope * height / 2;
  const bottom = top + slope * height;
  const k = 2 / (1 + slope * slope);
  return { top, bottom, slope, matrix: [1 - k, k * slope, k * slope, k - 1, k * top, -k * slope * top] };
}

function paperBack(sheet: HTMLElement, width: number, height: number) {
  const back = document.createElement('div');
  back.className = 'turn-back';
  back.setAttribute('aria-hidden', 'true');
  const ink = document.createElement('canvas');
  // One small impression of the decoded pages. Don't copy pixels on each move.
  const scale = Math.min(1, 1024 / Math.max(width, height));
  ink.width = Math.ceil(width * scale);
  ink.height = Math.ceil(height * scale);
  const ctx = ink.getContext('2d');
  if (ctx) {
    ctx.scale(scale, scale);
    const rect = sheet.getBoundingClientRect();
    for (const img of sheet.querySelectorAll<HTMLImageElement | HTMLCanvasElement>('.reader-img')) {
      const box = img.getBoundingClientRect();
      ctx.drawImage(img, box.left - rect.left, box.top - rect.top, box.width, box.height);
    }
    back.append(ink);
  }
  back.style.width = width + 'px';
  back.style.height = height + 'px';
  return back;
}

function animateTurn(stage: HTMLElement, old: HTMLElement, next: HTMLElement, direction: number,
                     effect: AppSettings['page_turn'], interactive: boolean, done: () => void) {
  const stageBox = stage.getBoundingClientRect();
  const top = old.getBoundingClientRect().top - stageBox.top;
  const scrollTop = stage.scrollTop;
  stage.classList.add('turning');
  old.className = 'reader-outgoing';
  old.inert = true;
  old.style.top = top + 'px';
  // Clip only the sheets. The margins must remain clickable during a turn,
  // including the first pointerdown of a second swipe.
  const layer = document.createElement('div');
  layer.className = 'reader-turn-layer';
  layer.append(old, next);
  stage.append(layer);
  stage.scrollTo(0, 0);

  const forward = direction > 0;
  const moving = forward ? old : next;
  const still = forward ? next : old;
  const sheet = moving.getBoundingClientRect();
  const under = still.getBoundingClientRect();
  const width = Math.max(1, (sheet.width + under.width) / 2);
  const back = effect === 'curl' ? paperBack(moving, sheet.width, sheet.height) : null;
  const shade = back ? document.createElement('div') : null;
  if (back && shade) {
    back.style.left = (sheet.left - stageBox.left) + 'px';
    back.style.top = (sheet.top - stageBox.top) + 'px';
    shade.className = 'turn-shade';
    shade.style.height = sheet.height + 'px';
    layer.append(back, shade);
  }
  if (effect === 'cover') moving.classList.add('turn-cover');
  moving.style.zIndex = '1';
  const shift = (x: number) => 'translate3d(' + x + 'px,0,0)';
  let tilt = -.12;
  let accepted = !interactive;
  let finished = false;
  let frame = 0;
  let progress = 0;
  function finish() {
    if (finished) return;
    finished = true;
    cancelAnimationFrame(frame);
    const kept = accepted ? next : old;
    layer.replaceWith(kept);
    kept.classList.remove('turn-cover');
    kept.style.zIndex = kept.style.clipPath = kept.style.transform = '';
    stage.classList.remove('turning');
    if (!accepted) {
      old.className = 'reader-spread';
      old.inert = false;
      old.style.top = '';
      stage.scrollTop = scrollTop;
    }
    done();
    kept.dispatchEvent(new Event('turnend'));
  }
  function seek(value: number, startY?: number, dy = 0) {
    progress = Math.min(1, Math.max(0, value));
    const t = forward ? progress : 1 - progress;
    const layout = turnLayout(sheet.width, under.width, t);
    layer.style.clipPath = 'inset(0 ' + Math.max(0, (stageBox.width - layout.span) / 2) + 'px)';
    still.style.transform = shift(effect === 'slide' ? layout.slideIn : layout.coverIn);
    if (effect === 'slide') {
      moving.style.transform = shift(layout.slideOut);
      return;
    }
    let edge = sheet.right + layout.slideOut;
    let slope = 0;
    if (back && shade) {
      if (startY !== undefined) {
        const grip = Math.min(1, Math.max(0, (startY - sheet.top) / sheet.height));
        tilt = Math.min(.35, Math.max(-.35, (.5 - grip) * .42 + dy / Math.max(160, width * .55)));
      }
      const fold = crease(sheet.width, sheet.height, t, tilt);
      const line = fold.top + 'px 0, ' + fold.bottom + 'px 100%';
      moving.style.transform = shift(layout.foldX);
      moving.style.clipPath = 'polygon(0 0,' + line + ',0 100%)';
      back.style.clipPath = 'polygon(100% 0,' + line + ',100% 100%)';
      const matrix = fold.matrix;
      matrix[4] += layout.foldX;
      back.style.transform = 'matrix(' + matrix.join(',') + ')';
      slope = fold.slope;
      edge = sheet.left + layout.foldX + fold.top;
      shade.style.transform = 'translate3d(' + (edge - stageBox.left) + 'px,' +
        (sheet.top - stageBox.top) + 'px,0) skewX(' + Math.atan(slope) + 'rad) translateX(-50%)';
      shade.style.opacity = String(Math.min(1, Math.min(t, 1 - t) * 12));
    } else {
      moving.style.transform = shift(layout.slideOut);
    }
    // Mask the covered side as well, so a taller page can't peek out above the old one.
    const x = edge - under.left - layout.coverIn + slope * (under.top - sheet.top) - 1;
    still.style.clipPath = 'polygon(' + x + 'px 0,100% 0,100% 100%,' + (x + slope * under.height) + 'px 100%)';
  }
  function settle(commit: boolean, velocity: number) {
    accepted = commit;
    const start = progress;
    const distance = (commit ? 1 : 0) - start;
    if (Math.abs(distance) < .001 || reducedMotion()) return finish();
    // Match release velocity and decelerate to rest without overshooting either edge.
    const base = !interactive ? (back ? 260 : 180) : commit ? (effect === 'curl' ? 310 : 245) : 175;
    const ms = Math.max(85, base * Math.abs(distance) / (1 + .12 * Math.abs(velocity)));
    const slope = Math.min(3, Math.max(0, velocity * ms / (1000 * distance)));
    const begin = performance.now();
    function tick(now: number) {
      const t = Math.max(0, (now - begin) / ms);
      if (t >= 1) return finish();
      seek(start + distance * (t * t * (3 - 2 * t) + slope * t * (1 - t) ** 2));
      frame = requestAnimationFrame(tick);
    }
    frame = requestAnimationFrame(tick);
  }
  seek(0);
  if (!interactive) settle(true, 0);
  return { next, width, finish, seek, settle, hurry: finish };
}

export function bindReaderMotion(stage: HTMLElement, settings: () => AppSettings, step: (n: number, spread?: HTMLElement) => void,
                                 releaseAnchor: () => void, preview: (n: number) => HTMLElement | null) {
  let zoom = 1;
  let turn: ReturnType<typeof animateTurn> | undefined;
  let pending: (() => void) | undefined;
  function interrupt() {
    clearDrag();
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
    const images = Array.from(spread.querySelectorAll<HTMLImageElement | HTMLCanvasElement>('.reader-img'));
    const sizes = images.map(img => img instanceof HTMLCanvasElement
      ? { width: img.width, height: img.height }
      : { width: img.naturalWidth || 260, height: img.naturalHeight || 350 });
    const scale = pageScale(sizes, { width: stage.clientWidth, height: stage.clientHeight }, settings().fit_mode, zoom);
    images.forEach((img, i) => {
      img.style.width = Math.floor(scale * sizes[i].width) + 'px';
      img.style.height = Math.floor(scale * sizes[i].height) + 'px';
    });
  }
  // Fit-width pages acquire a vertical scrollbar after layout. Refit to the new
  // content width, but don't cancel a drag when clipping temporarily hides that bar.
  const observer = new ResizeObserver(() => { if (!turn) layout(); });
  observer.observe(stage);

  function setZoom(value: number, x = stage.clientWidth / 2, y = stage.clientHeight / 2) {
    const scale = clampZoom(value);
    if (zoom === scale) return;
    clearDrag();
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

  type Drag = {
    id: number; x: number; y: number; left: number; top: number;
    pan: boolean; width: number; dx: number; dy: number; time: number; velocity: number;
    direction: number; preview?: HTMLElement;
  };
  let drag: Drag | undefined;
  let moved = false;
  let loading = false;
  function clearDrag() {
    const id = drag?.id;
    drag = undefined;
    stage.classList.remove('dragging');
    if (id !== undefined && stage.hasPointerCapture(id)) stage.releasePointerCapture(id);
  }

  function startTurn(old: HTMLElement, next: HTMLElement, direction: number, interactive: boolean) {
    turn = animateTurn(stage, old, next, direction, settings().page_turn, interactive, () => {
      turn = undefined;
      const deliver = pending;
      pending = undefined;
      deliver?.();
    });
    return turn;
  }

  function previewDrag(d: Drag, direction: number) {
    turn?.finish();
    d.direction = direction;
    d.preview = undefined;
    const old = current();
    if (!direction || loading || !old || !ready(old) || reducedMotion() || settings().page_turn === 'none') return;
    const next = preview(direction * (settings().reader_mode === 'double-rtl' ? -1 : 1));
    if (!next) return;
    d.preview = next;
    // A late decode must never restart a cancelled drag or replace a newer selection.
    const show = () => {
      if (drag !== d || d.preview !== next || !stage.isConnected || !ready(next)) return;
      layout(next);
      const active = startTurn(old, next, direction, true);
      d.width = active.width;
      active.seek(Math.abs(d.dx) / d.width, d.y, d.dy);
    };
    if (ready(next)) show();
    else void waitForSpread(next).then(show);
  }

  stage.addEventListener('pointerdown', e => {
    if (!e.isPrimary || e.button !== 0 || (e.target as Element).closest('button')) return;
    moved = false;
    // Completing the previous release here keeps a fresh press and its click
    // on the same surface even if the outgoing image is about to disappear.
    turn?.finish();
    const pan = zoom !== 1 || webtoon()
      || (settings().fit_mode === 'original' && stage.scrollWidth > stage.clientWidth + 1);
    drag = {
      id: e.pointerId, x: e.clientX, y: e.clientY, left: stage.scrollLeft, top: stage.scrollTop,
      pan, width: Math.max(1, current()?.offsetWidth || stage.clientWidth), dx: 0, dy: 0,
      time: e.timeStamp, velocity: 0, direction: 0,
    };
  });
  stage.addEventListener('pointermove', e => {
    const d = drag;
    if (!d || e.pointerId !== d.id || !(e.buttons & 1)) return;
    const dx = e.clientX - d.x, dy = e.clientY - d.y;
    if (!moved && Math.hypot(dx, dy) < 5) return;
    if (!moved) {
      stage.setPointerCapture(e.pointerId);
      stage.classList.add('dragging');
      releaseAnchor();
      d.pan ||= Math.abs(dy) > Math.abs(dx);
      moved = true;
    }
    if (d.pan) {
      stage.scrollTo(d.left - dx, d.top - dy);
      return;
    }
    const elapsed = e.timeStamp - d.time;
    if (elapsed > 0) {
      const speed = (dx - d.dx) * 1000 / elapsed;
      d.velocity = elapsed > 80 ? 0 : d.velocity + Math.min(1, elapsed / 32) * (speed - d.velocity);
      d.time = e.timeStamp;
    }
    d.dx = dx;
    d.dy = dy;
    const direction = -Math.sign(dx);
    if (direction !== d.direction) previewDrag(d, direction);
    else if (d.preview && turn?.next === d.preview) turn.seek(Math.abs(dx) / d.width, d.y, dy);
  });
  function endDrag(e?: PointerEvent) {
    const d = drag;
    if (!d || (e && e.pointerId !== d.id)) return;
    clearDrag();
    if (!moved || d.pan || !d.direction) return;
    const distance = Math.abs(d.dx);
    const speed = e && e.timeStamp - d.time <= 100 ? -d.direction * d.velocity / d.width : 0;
    const accept = e?.type === 'pointerup' && distance >= 12 && shouldFinishTurn(distance / d.width, speed);
    if (d.preview && turn?.next === d.preview) turn.settle(accept, speed);
    if (accept) step(d.direction * (settings().reader_mode === 'double-rtl' ? -1 : 1), d.preview);
  }
  const cancelDrag = () => endDrag();
  window.addEventListener('blur', cancelDrag);
  stage.addEventListener('pointerup', endDrag);
  stage.addEventListener('pointercancel', endDrag);
  stage.addEventListener('lostpointercapture', endDrag);
  stage.addEventListener('click', e => {
    if (!moved || !e.detail || (e.target as Element).closest('button')) return;
    moved = false;
    e.preventDefault();
    e.stopPropagation();
  }, true);

  function commit(next: HTMLElement, direction: number) {
    loading = false;
    if (turn?.next === next || current() === next) return;
    if (turn) {
      pending = () => commit(next, direction);
      return;
    }
    const old = current();
    const effect = settings().page_turn;
    const animate = old && direction && zoom === 1 && effect !== 'none' && !reducedMotion()
      && ready(old) && ready(next);
    layout(next);
    if (animate && old) {
      startTurn(old, next, direction, false);
    } else {
      stage.replaceChildren(next);
      stage.scrollTo(0, 0);
    }
  }

  return {
    dispose: () => {
      window.removeEventListener('blur', cancelDrag);
      observer.disconnect();
      interrupt();
    },
    prepare: (direction: number, preview?: HTMLElement) => {
      loading = true;
      if (preview && turn?.next === preview) return;
      clearDrag();
      pending = undefined;
      if (!direction) interrupt();
      else turn?.hurry();
    },
    refresh: () => { if (!turn) layout(); },
    reset: () => setZoom(1),
    zoomed: () => zoom !== 1,
    zoomBy: (factor: number) => setZoom(factor ? zoom * factor : 1),
    commit,
  };
}
