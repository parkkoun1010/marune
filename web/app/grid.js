// A day-by-day time grid: one column per day shown, blocks placed by their minutes, hours down the side. The 보통 주
// editor draws with timeGrid; Today's 일 and 주 with dayTimeline and weekTimeline, as iOS's, edited in place.

import { INSET, MIN_HEIGHT, clampZoom, layoutColumns, minDisplayMinutes } from '../core/calendar-layout.js';
import { DAY, DAY_NAMES, addDays, clock, dateKey, parseStamp, weekMinute } from '../core/time.js';
import { now as clockNow } from './clock.js';
import { blockMenu, dragInterval, liftRefusal, newInterval } from './plan/logic/drag.js';
import { recordIcon } from './reflect/mark.js';
import { drawWaiting, holdDraws } from './shell.js';
import { endNotice, h, notice, svg } from './ui.js';

/**
 * opts:
 *   days     the days to show, 0..6 from Monday (one for a phone's day view, seven for a week)
 *   heads    per shown day, { text, onClick, selected } or null for no header row
 *   lane     optional memo lane below the weekday headings
 *   blocks   [{ day, start, end, kind, title, detail, color, fill, onClick }]; kind is a style: life, free, rest,
 *            buffer, routine, project
 *   onEmpty  (day, minute) for a tap on empty time, minute rounded down to the quarter hour
 *   hour     pixels per hour (default from the --hour CSS variable)
 */
export function timeGrid({ days, heads = null, lane = null, blocks, onEmpty = null, hour = null, label = '' }) {
  const px = hour ?? (parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--hour')) || 48);
  const root = h('div', { class: `grid${days.length > 1 ? ' grid--week' : ''}`, style: { '--cols': String(days.length) }, 'aria-label': label });
  if (heads) {
    const header = h('div', { class: 'grid__heads' }, h('span'), days.map((d, i) => {
      const head = heads[i];
      return h(head?.onClick ? 'button' : 'span', { class: 'grid__head', type: head?.onClick ? 'button' : null, onclick: head?.onClick,
        'aria-pressed': head?.selected == null ? null : String(head.selected) },
        h('span', { class: 'grid__head-day' }, head?.text ?? DAY_NAMES[d][0]));
    }), lane);
    root.append(header);
    if (blocks.some((block) => block.kind === 'life')) requestAnimationFrame(() => {
      if (root.isConnected) root.style.setProperty('--grid-header-height', `${header.offsetHeight}px`);
    });
  }
  const body = h('div', { class: 'grid__body', style: { height: `${24 * px}px` } });
  const rail = h('div', { class: 'grid__rail' });
  const step = days.length > 1 ? 2 : 1;
  for (let hr = step; hr < 24; hr += step) rail.append(h('span', { style: { top: `${hr * px}px` } }, clock(hr * 60)));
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
        'aria-label': b.label ?? (b.onClick && b.title ? [b.title, b.detail].filter(Boolean).join(', ') : null),
      });
      const title = b.title && (height >= 14 || b.onClick) ? h('span', { class: 'blk__t' }, b.title) : null;
      if (b.kind === 'life') node.append(h('span', { class: 'blk__life-label' }, svg('shield', 14), title));
      else {
        if (title) node.append(title);
        if (b.detail && height >= 38) node.append(h('span', { class: 'blk__d' }, b.detail));
      }
      col.append(node);
    }
    body.append(col);
  }
  root.append(body);
  return root;
}

/** Scrolls the window so `minute` of a grid sits under the sticky bars. */
export function scrollToMinute(grid, minute, below = 0) {
  const body = grid.querySelector('.grid__body');
  if (!body) return;
  const px = body.getBoundingClientRect().height / 24;
  const y = body.getBoundingClientRect().top + scrollY + minute / 60 * px - below;
  scrollTo(0, Math.max(0, y));
}

// ---- Today's 일 and 주 (CA-01), as iOS's DayTimelinePagerView and WeekCalendarView. Every height is a multiple of
// --hour, which follows --zoom, so two fingers stretch the hours without drawing them again.

/** An hour at zoom 1 in 일 and in 주, and a day's column in 주 (DayCalendarMetrics, WeekCalendarView). */
const DAY_HOUR = 64;
const WEEK_HOUR = 56;
const WEEK_DAY = 156;

/**
 * 일 in `parent`: the hours down a rail beside a page for each of `dates`, `date` the one shown; the rail and the pages
 * scroll up and down together, and the pages swipe sideways a day at a time.
 * opts: days (Map date → { blocks, bands }, plan/logic/timeline.js), dayOf(date) for a day past them, today, now (its
 *   minute), zoom, top (the minute at the top), height (px), mark(block, height) for a block's record mark or null, edit
 *   (what editing writes through, below), onBlock(block), onBand(band), onPeek(date) while a swipe shows another day,
 *   onTurn(date) when it rests there, onTop(minute) as the hours scroll, onZoom(zoom) when two fingers have let go.
 */
export function dayTimeline(parent, { dates, date, days, dayOf, today, now, zoom, top, height, mark, edit, onBlock, onBand, onPeek, onTurn, onTop, onZoom }) {
  let scale = zoom;
  const hour = () => DAY_HOUR * scale;
  const seen = { nodes: new Map(), blocks: new Map() };
  const pages = h('div', { class: 'tl__pages', role: 'group', 'aria-label': '일간 날짜 페이지', 'aria-description': '좌우로 쓸어서 날을 넘겨요' });
  const pageOf = (key, { blocks, bands }) => {
    const page = h('div', { class: 'grid__col tl__page', data: { date: key } });
    for (const band of bands) page.append(bandNode(band, '0px', 'calc(100% - 8px)', onBand));
    placeBlocks(page, blocks, { hourPx: hour(), left: '0px', width: '100% - 8px', gap: 3, compact: 38, mark, onBlock, seen });
    if (key === today) page.append(nowLine(now));
    if (!blocks.length && !bands.length) page.append(h('p', { class: 'tl__empty' }, '이 날은 일정이 없어요.'));
    return page;
  };
  dates = [...dates]; // A drag that turns past the last page adds one (turn, below).
  for (const key of dates) pages.append(pageOf(key, days.get(key)));
  const layer = editLayer();
  const body = h('div', { class: 'tl__body' }, h('div', { class: 'tl__rail', role: 'group', 'aria-label': '24시간 시간축' },
    hourLabels(date === today ? now : null, 6), layer.mark), pages, layer.root);
  const root = h('div', { class: 'grid tl tl--day', tabindex: 0, 'aria-label': '일간 시간표', 'aria-description': '위아래로 쓸어서 시간대를 옮겨요',
    style: { '--zoom': String(scale), height: `${height}px` } }, body);
  parent.append(root);
  root.scrollTop = top / 60 * hour();
  pages.scrollLeft = dates.indexOf(date) * pages.clientWidth;
  root.addEventListener('scroll', () => onTop(root.scrollTop / hour() * 60), { passive: true });
  const shown = () => dates[Math.round(pages.scrollLeft / pages.clientWidth)] ?? date;
  let peeked = date;
  rests(pages, () => { if (shown() !== peeked) onPeek(peeked = shown()); }, () => { if (shown() !== date) onTurn(shown()); });
  pinches(root, DAY_HOUR, () => scale, (z) => { scale = z; root.style.setProperty('--zoom', String(z)); }, () => onZoom(scale));
  // iOS's 일 edits only the day it shows, beside the rail: a lifted block stays put on the screen as a page turns under it.
  attach({
    edit, root, area: body, layer, ...seen, under: [], scrollers: [root, pages], vertical: root, across: root,
    days: () => [shown()], left: () => '0px', width: 'calc(100% - 8px)',
    point: (x, y) => ({ date: shown(), minute: (y - body.getBoundingClientRect().top) / hour() * 60 }),
    // iOS's pager takes the days around the one a turn rests on (settleDayViewport), so a drag turns on past them;
    // Today does not draw while a finger is down, so the day past the last page is put beside it instead.
    turn: (side) => {
      const key = addDays(shown(), side);
      if (!dates.includes(key)) {
        const page = pageOf(key, dayOf(key));
        if (side > 0) {
          dates.push(key);
          pages.append(page);
        } else {
          const left = pages.scrollLeft;
          dates.unshift(key);
          pages.prepend(page);
          pages.scrollLeft = left + pages.clientWidth;
        }
      }
      pages.scrollTo({ left: dates.indexOf(key) * pages.clientWidth, behavior: 'smooth' });
    },
  });
  return root;
}

/**
 * 주 in `parent`: the hours down a fixed rail beside a sideways scroll of a 156px column for each of `dates`, `date`
 * first; each column has its date and its 메모 lane over its hours, and the scroll stops at a column's edge.
 * opts: as dayTimeline's, without mark and onBand, and heads ([{ text, label, lane }] by date: the date button, its
 *   spoken name, and the lane's, or null with no 메모), bars (the 메모 bars over the lanes, calendar.js memoBars),
 *   onDay(date) for a date button, onLead(date) when the scroll rests with another date first.
 */
export function weekTimeline(parent, { dates, date, days, today, now, zoom, top, height, heads, bars, edit, onDay, onBlock, onPeek, onLead, onTop, onZoom }) {
  let scale = zoom;
  const hour = () => WEEK_HOUR * scale;
  const seen = { nodes: new Map(), blocks: new Map() };
  const cols = h('div', { class: 'tl-week__cols' });
  const head = h('div', { class: 'tl-week__head' });
  dates.forEach((key, i) => {
    const { blocks, bands } = days.get(key);
    head.append(h('div', { class: 'tl-week__day' },
      h('button', { type: 'button', class: `tl-week__date${key === date ? ' is-selected' : ''}`, 'aria-label': heads[i].label, onclick: () => onDay(key) }, heads[i].text),
      h('span', { class: 'tl-week__lane', role: 'img', 'aria-label': heads[i].lane, 'aria-hidden': heads[i].lane ? null : 'true' })));
    const col = h('div', { class: 'grid__col tl-week__col', data: { date: key } });
    for (const band of bands) col.append(bandNode(band, '3px', '150px', null));
    placeBlocks(col, blocks, { hourPx: hour(), left: '3px', width: '150px', gap: 2, compact: 44, mark: null, onBlock, seen });
    if (key === today) col.append(nowLine(now));
    cols.append(col);
  });
  const layer = editLayer();
  cols.append(layer.root);
  head.append(h('div', { class: 'week-memos tl-week__memos' }, bars));
  const hours = h('div', { class: 'tl-week__hours', tabindex: 0, 'aria-label': '주간 시간 일정' }, cols);
  const strip = h('div', { class: 'tl-week__strip', role: 'group', 'aria-label': '주간 날짜와 일정' },
    h('div', { class: 'tl-week__track', style: { width: `${dates.length * WEEK_DAY}px` } }, head, h('div', { class: 'tl-week__line' }), hours));
  const rail = h('div', { class: 'tl__rail-in' }, hourLabels(dates.includes(today) ? now : null, 5), layer.mark);
  const root = h('div', { class: 'grid tl tl--week', style: { '--zoom': String(scale), height: `${height}px` } },
    h('div', { class: 'tl-week__side' }, h('span', { class: 'tl-week__memo-label' }, '메모'), h('div', { class: 'tl-week__line' }),
      h('div', { class: 'tl__rail tl-week__rail', role: 'group', 'aria-label': '24시간 시간축' }, rail)),
    strip);
  parent.append(root);
  const follow = () => { rail.style.transform = `translateY(${-hours.scrollTop}px)`; };
  hours.scrollTop = top / 60 * hour();
  follow();
  strip.scrollLeft = dates.indexOf(date) * WEEK_DAY;
  hours.addEventListener('scroll', () => { follow(); onTop(hours.scrollTop / hour() * 60); }, { passive: true });
  const first = () => dates[Math.round(strip.scrollLeft / WEEK_DAY)] ?? date;
  let peeked = date;
  rests(strip, () => { if (first() !== peeked) onPeek(peeked = first()); }, () => { if (first() !== date) onLead(first()); });
  pinches(hours, WEEK_HOUR, () => scale, (z) => { scale = z; root.style.setProperty('--zoom', String(z)); follow(); }, () => onZoom(scale));
  // iOS's 주 edits every column it has, and a lifted block moves with them; its edges are the hours under the dates.
  attach({
    edit, root, area: hours, layer, ...seen, under: [], scrollers: [hours, strip], vertical: hours, across: strip,
    days: () => dates, left: (i) => `${i * WEEK_DAY + 3}px`, width: '150px',
    point: (x, y) => {
      const r = cols.getBoundingClientRect();
      return { date: dates[Math.min(Math.max(Math.floor((x - r.left) / WEEK_DAY), 0), dates.length - 1)], minute: (y - r.top) / hour() * 60 };
    },
    turn: (side) => strip.scrollTo({ left: (Math.round(strip.scrollLeft / WEEK_DAY) + side) * WEEK_DAY, behavior: 'smooth' }),
  });
  return root;
}

/**
 * The hours 00:00–23:00 down a rail, each `lift` px above its line at the rail's right edge, and with `now` (a minute)
 * the time now in amber 4px in, for which the hour within 12 minutes of it makes room (DayHourRail).
 */
function hourLabels(now, lift) {
  const near = now == null ? null : Math.round(now / 60);
  const labels = [];
  for (let hr = 0; hr < 24; hr++) {
    labels.push(h('span', { class: 'tl__hour', style: { top: `calc(var(--hour) * ${hr} - ${lift}px)`,
      opacity: hr === near && Math.abs(now - hr * 60) <= 12 ? '0' : null } }, clock(hr * 60)));
  }
  if (now != null) {
    labels.push(h('span', { class: 'tl__hour tl__hour--now', role: 'img', 'aria-label': `현재 시간 ${clock(now)}`,
      style: { top: `calc(var(--hour) * ${now / 60} - ${lift}px)` } }, clock(now)));
  }
  return labels;
}

/** The frame of what lasts from minute `start` to `end`: at least 12px high, 1px in from its neighbors above and below. */
const frameOf = (start, end) => ({
  top: `calc(var(--hour) * ${start / 60} + ${INSET}px)`,
  height: `calc(max(var(--hour) * ${(end - start) / 60}, ${MIN_HEIGHT}px) - ${2 * INSET}px)`,
});

/**
 * A day's blocks in `col`, as iOS's CalendarLayoutEngine and ScheduleBlockCard: blocks that overlap on screen side by
 * side in equal columns `gap` px apart across `width` (CSS) from `left`. A block under `compact` px shows its name on
 * one line and no time; `mark(block, height)` puts a record mark at its top right in place of its record's icon.
 * `seen` keeps each block's nodes by id, and the block of the day it starts on, for the editor.
 */
function placeBlocks(col, blocks, { hourPx, left, width, gap, compact, mark, onBlock, seen }) {
  const byId = new Map(blocks.map((b) => [b.id, b]));
  for (const slot of layoutColumns(blocks, minDisplayMinutes(hourPx))) {
    const b = byId.get(slot.id);
    const each = `((${width}) - ${gap * (slot.columns - 1)}px) / ${slot.columns}`;
    const frame = { left: `calc(${left} + ${each} * ${slot.column} + ${gap * slot.column}px)`, width: `calc(${each})`, ...frameOf(slot.start, slot.end) };
    const tall = Math.max((slot.end - slot.start) / 60 * hourPx, MIN_HEIGHT);
    const small = tall < compact;
    const record = mark?.(b, tall - 2 * INSET) ?? null;
    const node = h('button', {
      type: 'button', class: ['blk tl-blk', small && 'is-compact', b.line && 'has-line', b.dark && 'is-ink', b.dim && 'is-dim', record && 'has-mark'].filter(Boolean).join(' '),
      style: { ...frame, '--fill': b.fill, '--line': b.line }, 'aria-label': b.label, 'aria-description': '두 번 탭하면 일정 상세가 열려요',
      onclick: (e) => { e.stopPropagation(); onBlock(b); },
    }, h('span', { class: 'tl-blk__in' },
      h('span', { class: 'tl-blk__row' }, h('span', { class: 'tl-blk__t' }, b.icon ? svg(b.icon, small ? 11 : 12) : null, b.title),
        !record && b.status ? h('span', { class: 'tl-blk__status' }, recordIcon(b.status, 11)) : null),
      small ? null : h('span', { class: 'tl-blk__time' }, b.time)));
    blockOf.set(node, b);
    seen.nodes.set(b.id, [...seen.nodes.get(b.id) ?? [], node]);
    if (b.starts !== false) seen.blocks.set(b.id, b);
    col.append(node);
    // Beside the block, not in it: a block is a button, and a button holds no other.
    if (record) col.append(h('div', { class: 'blk-mark', style: { left: frame.left, width: frame.width, top: frame.top } }, record));
  }
}

/** A 보호 일정 band under the blocks (ScheduleCalendarRecurringBand); with `onBand`, as in 일, a tap opens its editor. */
function bandNode(band, left, width, onBand) {
  return h(onBand ? 'button' : 'div', {
    type: onBand ? 'button' : null, role: onBand ? null : 'img', class: 'tl-band', 'aria-label': band.label,
    style: { left, width, ...frameOf(band.start, band.end), '--fill': band.fill },
    onclick: onBand && ((e) => { e.stopPropagation(); onBand(band); }),
  }, h('span', { class: 'tl-band__t' }, svg('shield', 11), band.title));
}

/** The time now on today's page or column: an amber dot and a 1px line, which a tap goes through. */
const nowLine = (minute) => h('div', { class: 'tl__now', 'aria-hidden': 'true', style: { top: `calc(var(--hour) * ${minute / 60} - 3px)` } });

/**
 * Calls `onScroll` as `scroller` scrolls and `onRest` once it rests with no finger on it: at scrollend, or a moment
 * after its last scroll where the browser has no scrollend.
 */
function rests(scroller, onScroll, onRest) {
  let timer = null, touching = false;
  const rest = () => { clearTimeout(timer); if (!touching && scroller.isConnected) onRest(); };
  const later = () => { clearTimeout(timer); timer = setTimeout(rest, 150); };
  scroller.addEventListener('scroll', () => { onScroll(); later(); }, { passive: true });
  scroller.addEventListener('scrollend', rest);
  scroller.addEventListener('touchstart', () => { touching = true; clearTimeout(timer); }, { passive: true });
  const lift = (e) => { if (e.touches.length) return; touching = false; later(); };
  scroller.addEventListener('touchend', lift, { passive: true });
  scroller.addEventListener('touchcancel', lift, { passive: true });
}

/**
 * Two fingers on `scroller` stretch or squeeze its hours, as iOS's CalendarGridPinchGesture: `get()` is the zoom,
 * `set(z)` draws one, `done()` keeps it. The hour between the fingers stays between them. A trackpad's pinch comes as
 * a wheel with Ctrl held (Chrome, Edge, Firefox) or as Safari's gesture events.
 */
function pinches(scroller, base, get, set, done) {
  const apply = (zoom, clientY) => {
    const fingers = clientY - scroller.getBoundingClientRect().top;
    const hours = (scroller.scrollTop + fingers) / (base * get());
    set(zoom);
    scroller.scrollTop = Math.max(hours * base * zoom - fingers, 0);
  };
  const spread = (t) => Math.hypot(t[0].clientX - t[1].clientX, t[0].clientY - t[1].clientY);
  let touch = null;
  scroller.addEventListener('touchstart', (e) => {
    if (e.touches.length === 2) touch = { zoom: get(), spread: spread(e.touches) };
  }, { passive: true });
  scroller.addEventListener('touchmove', (e) => {
    if (!touch || e.touches.length !== 2) return;
    e.preventDefault();
    apply(clampZoom(touch.zoom * spread(e.touches) / touch.spread), (e.touches[0].clientY + e.touches[1].clientY) / 2);
  }, { passive: false });
  const lift = (e) => {
    if (!touch || e.touches.length >= 2) return;
    touch = null;
    done();
  };
  scroller.addEventListener('touchend', lift);
  scroller.addEventListener('touchcancel', lift);
  let wheel = null;
  scroller.addEventListener('wheel', (e) => {
    if (!e.ctrlKey) return;
    e.preventDefault();
    apply(clampZoom(get() * Math.exp(-e.deltaY / 100)), e.clientY);
    clearTimeout(wheel);
    wheel = setTimeout(done, 300);
  }, { passive: false });
  let gesture = null;
  scroller.addEventListener('gesturestart', (e) => { e.preventDefault(); if (!touch) gesture = get(); });
  scroller.addEventListener('gesturechange', (e) => { e.preventDefault(); if (gesture != null) apply(clampZoom(gesture * e.scale), e.clientY); });
  scroller.addEventListener('gestureend', (e) => { e.preventDefault(); if (gesture == null) return; gesture = null; done(); });
}

// ---- Editing 일 and 주 in place (CA-11), as iOS's CalendarGridEditor: a long press lifts a block, or holds an hour
// of empty time for a new 일정; a lifted block is dragged, or its handles make it longer or shorter, and let go where it
// was it offers its menu. What the editor holds lives here, not in a draw, so a draw of Today keeps it; and Today does
// not draw while a finger is on its hours or they still move (shell.js holdDraws), since a draw takes them away.

/** iOS's long press on the hours (0.35s) and how far a finger may wander in it (UIKit's allowableMovement). */
const PRESS = 350;
const SLOP = 10;
/** CalendarGridAutoScroll: the edges that scroll the hours, up to 9pt a frame, and the sides that turn a day. */
const EDGE = 56;
const SIDE_EDGE = 30;
const FASTEST = 9;
const SIDE_DELAY = 550;

const editor = {
  lifted: null, // { ref, block, stored, interval, menu }: as stored, and as drawn
  drag: null, // { part 'whole'|'start'|'end', original, grab }
  moved: false, // a finger moved the lifted block from where it was
  byPress: false, // lifted by the press that goes on now, which offers the menu when it lets go
  fresh: null, // the hour a long press on empty time holds for a new 일정
  finger: null, // { x, y } on the screen
  owns: false, // the touch that ends now was the editor's, so what is under it does not open
  saving: false,
};
let grid = null; // the 일 or 주 drawn last
let press = null; // the pointer the editor watches: { id, x0, y0, x, y, timer, held }
const blockOf = new WeakMap(); // a block's node → its block
const fingers = new Set(); // pointers down on the hours
const touching = new Set(); // touches that began on the hours, which outlive a pointer the browser took for a scroll
const scrolling = new Set(); // scrollers still moving
let following = null;
let sideSince = null;
let carry = 0;
let ownsTimer = null;

const active = () => Boolean(editor.drag || editor.fresh);
const minuteOf = (value) => parseStamp(value).minute;
const span = ({ start, end }) => `${start.slice(11)}–${end.slice(11)}`;
const stampOf = (d) => `${dateKey(d)}T${clock(d.getHours() * 60 + d.getMinutes())}`;
/** Now to the minute below, for what has started; and to the minute above, for the first quarter hour a block may take. */
const startedBy = () => stampOf(clockNow());
const placeableFrom = () => stampOf(new Date(Math.ceil(clockNow().getTime() / 60000) * 60000));
const buzz = (ms) => navigator.vibrate?.(ms);

addEventListener('pointermove', (e) => {
  if (press?.id !== e.pointerId) return;
  Object.assign(press, { x: e.clientX, y: e.clientY });
  if (press.timer && Math.hypot(e.clientX - press.x0, e.clientY - press.y0) > SLOP) {
    clearTimeout(press.timer);
    press.timer = null;
    // Moved before it was held: a swipe or a scroll, unless it already drags the lifted block (T41).
    if (!active()) { press = null; return; }
  }
  if (!active()) return;
  editor.finger = { x: e.clientX, y: e.clientY };
  const point = grid.point(e.clientX, e.clientY);
  if (point) move(point);
});
addEventListener('pointerup', (e) => ended(e.pointerId, false));
addEventListener('pointercancel', (e) => ended(e.pointerId, true));
for (const type of ['touchstart', 'touchend', 'touchcancel']) {
  addEventListener(type, (e) => {
    const live = new Set([...e.touches].map((t) => t.identifier));
    for (const id of touching) if (!live.has(id)) touching.delete(id);
    // No finger left on the screen: a pointer whose end never came (its node was drawn away) holds nothing.
    if (!e.touches.length) fingers.clear();
    if (type !== 'touchstart' && !touching.size) {
      if (editor.owns && !press) endTouch();
      drawWaiting();
    }
  }, { passive: true, capture: true });
}
addEventListener('blur', () => {
  fingers.clear();
  touching.clear();
  if (press) ended(press.id, true);
  drawWaiting();
});

/** Lets the 일 or 주 just drawn edit in place, with what was lifted before it drew. */
function attach(g) {
  holdDraws(() => active() || fingers.size > 0 || touching.size > 0 || scrolling.size > 0);
  grid = g;
  g.root.addEventListener('pointerdown', (e) => fingers.add(e.pointerId), { capture: true });
  g.root.addEventListener('touchstart', (e) => {
    for (const t of e.changedTouches) touching.add(t.identifier);
    if (e.touches.length > 1) pinch();
  }, { passive: true, capture: true });
  // Once held, the finger is the editor's: the hours and the days do not scroll under it.
  g.root.addEventListener('touchmove', (e) => { if (press?.held || active()) e.preventDefault(); }, { passive: false });
  g.root.addEventListener('contextmenu', (e) => { if (press) e.preventDefault(); });
  g.area.addEventListener('pointerdown', (e) => down(e));
  g.area.addEventListener('click', swallow, { capture: true });
  for (const scroller of g.scrollers) settles(scroller);
  const lifted = editor.lifted;
  if (lifted && !active() && !editor.saving) {
    // What is stored now: a block gone, or no longer planned, is put down.
    const stored = g.edit.times(lifted.ref);
    if (stored) Object.assign(lifted, { stored, interval: stored, block: g.blocks.get(lifted.ref.id) ?? lifted.block });
    else editor.lifted = null;
  }
  draw();
}

/** A scroller that moves holds Today's draws until it rests, so a draw does not stop a swipe or a fling. */
function settles(scroller) {
  let timer = null;
  const rest = () => {
    clearTimeout(timer);
    if (scrolling.delete(scroller)) drawWaiting();
  };
  scroller.addEventListener('scroll', () => {
    scrolling.add(scroller);
    clearTimeout(timer);
    timer = setTimeout(rest, 150);
  }, { passive: true });
  scroller.addEventListener('scrollend', rest);
}

/** A press on the hours: on the lifted block or a handle it drags at once; anywhere else it waits to be held. */
function down(e) {
  if (e.button !== 0 || press || editor.saving || e.target.closest('.tl__rail, .blk-mark, .tl-edit__menu')) return;
  press = { id: e.pointerId, x0: e.clientX, y0: e.clientY, x: e.clientX, y: e.clientY, timer: null, held: false };
  const handle = e.target.closest('.tl-edit__handle');
  if (editor.lifted && e.target.closest('.tl-edit__lift')) grab(handle?.dataset.part ?? 'whole');
  // Held still on the lifted block, it is lifted again, and then offers its menu; a handle only drags.
  if (!handle) press.timer = setTimeout(hold, PRESS);
}

/** A touch on the lifted block or one of its handles (CalendarGridEditor.grab). */
function grab(part) {
  const point = grid.point(press.x, press.y);
  if (!point) return;
  endNotice();
  editor.lifted.menu = false;
  editor.finger = { x: press.x, y: press.y };
  editor.drag = { part, original: editor.lifted.interval, grab: point };
  editor.moved = false;
  editor.byPress = false;
  follow();
  draw();
}

/**
 * Held still for 0.35s (CalendarGridEditor.press): the block under the finger is lifted unless it started or cannot
 * move, which the notice says (T44); on empty time, or on the part of an 일정 after midnight, an hour is held for a
 * new 일정 from the quarter hour there, not before now (T39).
 */
function hold() {
  press.timer = null;
  press.held = true;
  const node = document.elementsFromPoint(press.x, press.y).find((el) => el.classList.contains('tl-blk'));
  const block = node ? blockOf.get(node) : null;
  const point = grid.point(press.x, press.y);
  editor.owns = true;
  endNotice();
  Object.assign(editor, { lifted: null, drag: null, moved: false, fresh: null, finger: { x: press.x, y: press.y } });
  if (block && block.starts !== false) {
    const refusal = liftRefusal(block, startedBy());
    const stored = refusal ? null : grid.edit.times(block.ref);
    if (!stored) {
      editor.finger = null;
      if (refusal) notice(refusal);
      draw();
      return;
    }
    editor.lifted = { ref: block.ref, block, stored, interval: stored, menu: false };
    editor.drag = { part: 'whole', original: stored, grab: point };
    editor.byPress = true;
    buzz(10);
  } else {
    editor.fresh = newInterval(point, placeableFrom());
    if (editor.fresh) buzz(10);
  }
  if (active()) follow();
  draw();
}

/** The finger at `point`: the lifted block in quarter hours (T42, T43, T45), or the new 일정's hour. */
function move(point) {
  const { drag, lifted } = editor;
  if (drag && lifted) {
    const next = dragInterval(drag.part, drag.original, drag.grab, point, placeableFrom(), { withinDay: lifted.ref.kind === 'plan' });
    if (!next || (next.start === lifted.interval.start && next.end === lifted.interval.end)) return;
    editor.moved = true;
    lifted.interval = next;
    buzz(5);
    draw();
  } else if (editor.fresh) {
    const next = newInterval(point, placeableFrom());
    if (!next || next.start === editor.fresh.start) return;
    editor.fresh = next;
    draw();
  }
}

/** The pointer `id` let go, or was taken away (`cancelled`). */
function ended(id, cancelled) {
  fingers.delete(id);
  if (press?.id === id) {
    const { held } = press;
    clearTimeout(press.timer);
    press = null;
    if (held || active()) {
      if (cancelled) cancelTouch();
      else release();
    }
  }
  drawWaiting();
}

/**
 * Let go (CalendarGridEditor.release): the new 일정's form opens on its hour with its name to type (A6); a block
 * moved is saved where it is; one held still where it was lifted offers its menu (T46).
 */
function release() {
  stopFollowing();
  editor.finger = null;
  endTouch();
  const { fresh, lifted } = editor;
  if (fresh) {
    editor.fresh = null;
    draw();
    grid.edit.create(fresh);
    return;
  }
  if (editor.drag && lifted) {
    editor.drag = null;
    editor.moved = false;
    if (lifted.interval.start !== lifted.stored.start || lifted.interval.end !== lifted.stored.end) void save(lifted);
    else if (editor.byPress) lifted.menu = true;
  }
  draw();
}

/** The touch was taken away, or a second finger came (CalendarGridEditor.cancelTouch): the lifted block goes back. */
function cancelTouch(keepTouch = false) {
  stopFollowing();
  editor.finger = null;
  if (!keepTouch) endTouch();
  editor.fresh = null;
  if (editor.drag && editor.lifted) editor.lifted.interval = editor.lifted.stored;
  editor.drag = null;
  editor.moved = false;
  draw();
}

/** Two fingers stretch the hours; letting go of one does not open what is under it (CalendarGridEditor.beginPinch). */
function pinch() {
  if (press) {
    clearTimeout(press.timer);
    press = null;
  }
  editor.owns = true;
  cancelTouch(true);
}

/** After the tap of the same touch would have been answered. */
function endTouch() {
  clearTimeout(ownsTimer);
  ownsTimer = setTimeout(() => { editor.owns = false; }, 120);
}

/** A click: after the editor's press it opens nothing; beside a lifted block it only puts the block down (drop). */
function swallow(e) {
  if (!editor.owns && (!editor.lifted || active() || e.target.closest('.tl-edit__lift, .tl-edit__menu'))) return;
  e.stopPropagation();
  e.preventDefault();
  if (editor.owns) return;
  editor.lifted = null;
  draw();
}

/** Saves the block let go elsewhere (T48–T52, T56); saved, it stays lifted where it now stands, else it goes back. */
async function save(lifted) {
  editor.saving = true;
  const out = await grid.edit.save(lifted, lifted.interval);
  editor.saving = false;
  if (editor.lifted === lifted) {
    if (out) Object.assign(lifted, { ref: out.ref, stored: out.interval, interval: out.interval });
    else lifted.interval = lifted.stored;
  }
  draw();
}

/** 복제 (T46): the copy is lifted in the block's place, to be dragged where it goes. */
async function duplicate(lifted) {
  if (editor.saving || editor.lifted !== lifted) return;
  editor.saving = true;
  const ref = await grid.edit.duplicate(lifted);
  editor.saving = false;
  if (ref && editor.lifted === lifted) editor.lifted = { ...lifted, ref, menu: false };
  draw();
}

/** 삭제 or 계획 취소 (T46): done, the block is put down. */
async function cancel(lifted) {
  if (editor.saving || editor.lifted !== lifted) return;
  editor.saving = true;
  const done = await grid.edit.cancel(lifted);
  editor.saving = false;
  if (done && editor.lifted === lifted) editor.lifted = null;
  draw();
}

/** Puts a lifted block down: 되돌리기 does (CalendarGridEditor.undoLast), and so does another view (drop). */
export function putDown() {
  if (active() || !editor.lifted) return;
  editor.lifted = null;
  draw();
}

/** A finger held near an edge scrolls the hours, faster nearer it, and at a side for 0.55s turns the day or column. */
function follow() {
  if (following) return;
  sideSince = null;
  carry = 0;
  following = setInterval(() => {
    const g = grid, finger = editor.finger;
    if (!active() || !g.root.isConnected) { stopFollowing(); return; }
    if (!finger) return;
    const v = g.vertical.getBoundingClientRect();
    const above = v.top + EDGE - finger.y, below = finger.y - (v.bottom - EDGE);
    carry += above > 0 ? -Math.min(above / EDGE, 1) * FASTEST : below > 0 ? Math.min(below / EDGE, 1) * FASTEST : 0;
    const step = Math.trunc(carry);
    if (step) {
      g.vertical.scrollTop += step;
      carry -= step;
    }
    const a = g.across.getBoundingClientRect();
    const side = finger.x < a.left + SIDE_EDGE ? -1 : finger.x > a.right - SIDE_EDGE ? 1 : 0;
    if (!side) sideSince = null;
    else if (sideSince === null) sideSince = performance.now();
    else if (performance.now() - sideSince >= SIDE_DELAY) {
      sideSince = performance.now();
      g.turn(side);
    }
    // The grid moved under a finger that did not: what it holds follows.
    const point = g.point(finger.x, finger.y);
    if (point) move(point);
  }, 16);
}

function stopFollowing() {
  clearInterval(following);
  following = null;
}

/** What the editor draws over the hours, and the minute a drag is at on the rail. */
function editLayer() {
  const freshTime = h('span', { class: 'tl-edit__time' });
  const fresh = h('div', { class: 'tl-edit__new', hidden: true }, h('span', { class: 'tl-edit__t' }, '새 일정'), freshTime);
  const title = h('span', { class: 'tl-edit__t' });
  const time = h('span', { class: 'tl-edit__time' });
  const card = h('div', { class: 'tl-edit__card' }, title, time);
  const lift = h('div', { class: 'tl-edit__lift', hidden: true }, card,
    h('div', { class: 'tl-edit__handle tl-edit__handle--start', role: 'img', 'aria-label': '시작 시각', data: { part: 'start' } }),
    h('div', { class: 'tl-edit__handle tl-edit__handle--end', role: 'img', 'aria-label': '종료 시각', data: { part: 'end' } }));
  const menu = h('div', { class: 'tl-edit__menu', hidden: true });
  return {
    root: h('div', { class: 'tl-edit' }, fresh, lift, menu), fresh, freshTime, lift, card, title, time, menu,
    mark: h('span', { class: 'tl__mark', 'aria-hidden': 'true', hidden: true }),
  };
}

/** Where `interval` is drawn: as wide as its day, ending with that day's midnight; null when that day is not shown. */
function frameIn(g, { start, end }) {
  const date = start.slice(0, 10);
  const index = g.days().indexOf(date);
  if (index < 0) return null;
  const from = minuteOf(start);
  return { left: g.left(index), width: g.width, ...frameOf(from, Math.max(Math.min(weekMinute(date, end), DAY), from + 1)) };
}

const place = (node, frame) => Object.assign(node.style, { left: frame.left, width: frame.width, top: frame.top, height: frame.height });

/**
 * Draws what the editor holds (CalendarGridEditingLayer): the amber 새 일정; the lifted block over all else with an
 * amber border, its time, and its two handles (T45, T47); its menu above it; the block under it hidden where it was,
 * faint while dragged away; and on the rail the minute a drag is at, but on the hour (":45").
 */
function draw() {
  const g = grid;
  if (!g?.root.isConnected) return;
  const { lifted, fresh, drag } = editor;
  const L = g.layer;
  const freshFrame = fresh && frameIn(g, fresh);
  L.fresh.hidden = !freshFrame;
  if (freshFrame) {
    place(L.fresh, freshFrame);
    L.freshTime.textContent = span(fresh);
  }
  const frame = lifted && frameIn(g, lifted.interval);
  L.lift.hidden = !frame;
  L.menu.hidden = !(frame && lifted.menu);
  if (frame) {
    const b = lifted.block;
    place(L.lift, frame);
    L.card.classList.toggle('is-ink', Boolean(b.dark));
    L.card.style.setProperty('--fill', b.fill);
    L.title.replaceChildren(b.icon ? svg(b.icon, 12) : '', b.title);
    L.time.textContent = span(lifted.interval);
  }
  if (frame && lifted.menu) {
    const choices = blockMenu(lifted.block);
    Object.assign(L.menu.style, { left: frame.left, top: `max(${frame.top} - 50px, 4px)` });
    L.menu.replaceChildren(
      choices.duplicate ? h('button', { type: 'button', onclick: () => duplicate(lifted) }, '복제') : '',
      choices.duplicate ? h('span', { class: 'tl-edit__line', 'aria-hidden': 'true' }) : '',
      h('button', { type: 'button', class: 'is-danger', onclick: () => cancel(lifted) }, choices.cancel));
  }
  const away = Boolean(drag && editor.moved);
  for (const node of g.under) node.classList.remove('is-under', 'is-away');
  g.under = lifted ? g.nodes.get(lifted.ref.id) ?? [] : [];
  for (const node of g.under) node.classList.add(away ? 'is-away' : 'is-under');
  const at = fresh ? fresh.start : lifted && away ? lifted.interval[drag.part === 'end' ? 'end' : 'start'] : null;
  const minute = at ? minuteOf(at) % 60 : 0;
  L.mark.hidden = !minute;
  if (minute) {
    L.mark.textContent = `:${String(minute).padStart(2, '0')}`;
    L.mark.style.top = `calc(var(--hour) * ${minuteOf(at) / 60} - 6px)`;
  }
}
