// A day-by-day time grid: one column per day shown, blocks placed by their minutes, hours down the side. Plan's week
// and day views and the 보통 주 editor draw with it; Today may too.

import { DAY_NAMES, clock } from '../core/time.js';
import { h, svg } from './ui.js';

/**
 * opts:
 *   days     the days to show, 0..6 from Monday (one for a phone's day view, seven for a week)
 *   heads    per shown day, { text, sub, today, onClick, selected } or null for no header row
 *   lane     optional memo lane below the weekday headings
 *   blocks   [{ day, start, end, kind, title, detail, color, fill, onClick }]; kind is a style: life, free,
 *            rest, buffer, routine, project, applied, event, ghost, missed
 *   now      { day, minute } to draw the current time, or null
 *   onEmpty  (day, minute) for a tap on empty time, minute rounded down to the quarter hour
 *   onMove   (block, day, start) when a block with `drag` set is dropped somewhere else
 *   hour     pixels per hour (default from the --hour CSS variable)
 */
export function timeGrid({ days, heads = null, lane = null, blocks, now = null, onEmpty = null, onMove = null, hour = null, label = '' }) {
  const px = hour ?? (parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--hour')) || 48);
  const root = h('div', { class: `grid${days.length > 1 ? ' grid--week' : ''}`, style: { '--cols': String(days.length) }, 'aria-label': label });
  if (heads) {
    const header = h('div', { class: 'grid__heads' }, h('span'), days.map((d, i) => {
      const head = heads[i];
      return h(head?.onClick ? 'button' : 'span', { class: `grid__head${head?.today ? ' is-today' : ''}`, type: head?.onClick ? 'button' : null, onclick: head?.onClick,
        'aria-pressed': head?.selected == null ? null : String(head.selected) },
        h('span', { class: 'grid__head-day' }, head?.text ?? DAY_NAMES[d][0]), head?.sub ? h('span', { class: 'grid__head-sub' }, head.sub) : null);
    }), lane);
    root.append(header);
    if (blocks.some((block) => block.kind === 'life')) requestAnimationFrame(() => {
      if (root.isConnected) root.style.setProperty('--grid-header-height', `${header.offsetHeight}px`);
    });
  }
  const body = h('div', { class: 'grid__body', style: { height: `${24 * px}px` } });
  const rail = h('div', { class: 'grid__rail' });
  const step = days.length > 1 ? 2 : 1;
  const current = now && days.includes(now.day) ? now.minute : null;
  for (let hr = step; hr < 24; hr += step) {
    if (current == null || Math.abs(current - hr * 60) > 12) rail.append(h('span', { style: { top: `${hr * px}px` } }, clock(hr * 60)));
  }
  if (current != null) rail.append(h('span', { class: 'grid__time-now', style: { top: `${current * px / 60}px` } }, clock(current)));
  body.append(rail);
  for (const d of days) {
    const col = h('div', { class: 'grid__col', data: { day: String(d) } });
    if (onEmpty) {
      col.addEventListener('click', (e) => {
        if (e.target !== col) return;
        const y = e.clientY - col.getBoundingClientRect().top;
        onEmpty(d, Math.max(0, Math.min(1425, Math.floor(y / px * 4) * 15)));
      });
    }
    for (const b of blocks.filter((x) => x.day === d)) {
      const top = b.start / 60 * px, height = Math.max(3, (b.end - b.start) / 60 * px - 2);
      const node = h(b.onClick ? 'button' : 'div', {
        class: `blk blk--${b.kind}${height < 22 ? ' blk--thin' : ''}`, type: b.onClick ? 'button' : null,
        style: { top: `${top + 1}px`, height: `${height}px`, '--fill': b.fill ?? null, '--line': b.color ?? null },
        onclick: b.onClick && ((e) => { e.stopPropagation(); b.onClick(); }),
        'aria-label': b.label ?? (b.onClick && b.title ? [b.title, b.detail].filter(Boolean).join(', ') : null), data: b.drag ? { drag: '1' } : null,
      });
      const title = b.title && (height >= 14 || b.onClick) ? h('span', { class: 'blk__t' }, b.title) : null;
      if (b.kind === 'life') node.append(h('span', { class: 'blk__life-label' }, svg('shield', 14), title));
      else {
        if (title) node.append(title);
        if (b.detail && height >= 38) node.append(h('span', { class: 'blk__d' }, b.detail));
      }
      if (onMove && b.drag) draggable(node, b, px, () => [...body.querySelectorAll('.grid__col')], onMove);
      col.append(node);
    }
    body.append(col);
  }
  if (current != null) body.append(h('div', { class: 'grid__now', 'aria-hidden': 'true', style: { top: `${current / 60 * px}px` } }));
  root.append(body);
  return root;
}

/**
 * Lets a block be moved on the grid in quarter hours, across days when the grid shows several: a mouse drags at once,
 * a finger after holding still for a moment, so a swipe still scrolls. onMove(block, day, start) gets the drop.
 */
function draggable(node, b, px, columns, onMove) {
  let pointer = null, timer = null, active = false, moved = false, x0 = 0, y0 = 0, target = null;
  const quarter = (m) => Math.round(m / 15) * 15;
  const length = b.end - b.start;
  const cancel = () => {
    clearTimeout(timer);
    pointer = null;
    active = false;
    node.classList.remove('is-dragging');
    node.style.transform = '';
    delete node.dataset.time;
  };
  const activate = () => {
    active = true;
    node.classList.add('is-dragging');
    node.setPointerCapture?.(pointer);
    navigator.vibrate?.(10);
  };
  node.addEventListener('pointerdown', (e) => {
    if (e.button !== 0) return;
    pointer = e.pointerId; x0 = e.clientX; y0 = e.clientY; moved = false; target = null;
    if (e.pointerType !== 'mouse') timer = setTimeout(activate, 380);
  });
  node.addEventListener('pointermove', (e) => {
    if (e.pointerId !== pointer) return;
    const dx = e.clientX - x0, dy = e.clientY - y0;
    if (!active) {
      if (e.pointerType === 'mouse' && Math.hypot(dx, dy) > 5) activate();
      else if (e.pointerType !== 'mouse' && Math.hypot(dx, dy) > 8) cancel();
      if (!active) return;
    }
    moved = true;
    const cols = columns();
    const over = cols.find((c) => { const r = c.getBoundingClientRect(); return e.clientX >= r.left && e.clientX < r.right; }) ?? node.parentElement;
    const day = Number(over.dataset.day);
    const start = Math.max(0, Math.min(1440 - length, quarter(b.start + dy / px * 60)));
    const shiftX = over.getBoundingClientRect().left - node.parentElement.getBoundingClientRect().left;
    node.style.transform = `translate(${shiftX}px, ${(start - b.start) / 60 * px}px)`;
    node.dataset.time = `${String(Math.trunc(start / 60)).padStart(2, '0')}:${String(start % 60).padStart(2, '0')}`;
    target = { day, start };
  });
  const finish = (e) => {
    if (e.pointerId !== pointer) return;
    const drop = active && moved && target && (target.day !== b.day || target.start !== b.start) ? target : null;
    cancel();
    if (drop) {
      node.addEventListener('click', (c) => c.stopImmediatePropagation(), { capture: true, once: true });
      onMove(b, drop.day, drop.start);
    }
  };
  node.addEventListener('pointerup', finish);
  node.addEventListener('pointercancel', cancel);
  // Once a finger has picked the block up, the page must not scroll under it.
  node.addEventListener('touchmove', (e) => { if (active) e.preventDefault(); }, { passive: false });
  node.addEventListener('contextmenu', (e) => { if (pointer !== null) e.preventDefault(); });
}

/** Scrolls the window so `minute` of a grid sits under the sticky bars. */
export function scrollToMinute(grid, minute, below = 0) {
  const body = grid.querySelector('.grid__body');
  if (!body) return;
  const px = body.getBoundingClientRect().height / 24;
  const y = body.getBoundingClientRect().top + scrollY + minute / 60 * px - below;
  scrollTo(0, Math.max(0, y));
}
