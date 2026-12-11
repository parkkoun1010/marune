import { DAY_NAMES, addDays, daysBetween, keyDate, monthDay } from '../../core/time.js';
import { memoLayout, monthWeeks } from '../../core/calendar.js';
import { darkInk, fillOf } from '../../core/look.js';
import { categoryLook } from '../manage/logic.js';
import { h, over, svg } from '../ui.js';

const DAY_MEMO_LIMIT = 3;
const SLATE = '#7A8CC4';

export function dayMemoLane(memos, expanded, toggle, openMemo) {
  const visible = expanded ? memos : memos.slice(0, DAY_MEMO_LIMIT);
  const more = memos.length - DAY_MEMO_LIMIT;
  return h('section', { class: 'calendar-day-memos', 'aria-label': '메모' },
    h('span', { class: 'day-memo-rail', 'aria-hidden': 'true' }, '메모'),
    h('div', { class: 'day-memo-list' }, visible.map((memo) => h('button', {
      type: 'button', class: 'day-memo-card', onclick: () => openMemo(memo.id),
      style: { '--memo-fill': memo.color ? over(memo.color, 0.3) : null, '--memo-line': memo.color },
    }, svg('memo', 16), h('span', null, memo.title))),
    more > 0 ? h('div', { class: 'day-memo-toggle' }, h('button', {
      type: 'button', class: 'btn btn--plain btn--small', onclick: toggle, 'aria-expanded': String(expanded),
      'aria-label': expanded ? '메모 접기' : `메모 ${more}개 더 보기`,
    }, expanded ? '접기' : `+ ${more}개`)) : null));
}

/**
 * A 메모's colors on a bar or the lifted chip, as iOS's ScheduleBlockStyle for a 메모: its 카테고리's color at 0.30 with a
 * border in that color, or slate at 0.16 with a slate border, over the canvas; the text light unless the fill asks
 * for the dark ink.
 */
function memoLook(data, memo) {
  const color = categoryLook(data, memo.category).color;
  return {
    '--memo-fill': color ? fillOf(color, 0.3) : fillOf(SLATE, 0.16),
    '--memo-line': color ?? SLATE,
    '--memo-ink': color && darkInk(color, 0.3) ? 'var(--midnight)' : 'var(--text)',
  };
}

/**
 * The 메모 bars of one week, as iOS's ScheduleMemoBar: two rows, each bar rounded where its 메모 starts or ends and open
 * where it goes on into another week. 주 draws them 26 high with the 메모 icon and counts what does not fit as
 * "+ N개" under them, which no tap opens (M4); 월 draws them 14 high with the calendar icon and a 9px name, and its days
 * count the rest (monthGrid).
 */
export function memoBars(data, memos, week, openMemo, { month = false, days = 7 } = {}) {
  const { bars, hidden } = memoLayout(memos, week, days);
  if (!bars.length) return null;
  // Today's 주 lays them over all the days it scrolls through (`days` from `week`).
  return h('div', { class: `memo-bars${month ? ' memo-bars--month' : ''}`, style: days === 7 ? null : { gridTemplateColumns: `repeat(${days}, minmax(0, 1fr))` } },
    bars.map(({ memo, lane, start, end }) => h('button', {
      type: 'button', class: 'memo-bar', title: memo.title,
      // As iOS reads a bar: its name, 메모, and its own dates, whatever part of it the bar shows.
      'aria-label': [memo.title, '메모', memo.start === memo.end ? monthDay(memo.start) : `${monthDay(memo.start)}부터 ${monthDay(memo.end)}까지`].join(', '),
      'aria-description': '두 번 탭하면 일정 상세가 열려요',
      style: { gridColumn: `${start + 1} / ${end + 2}`, gridRow: lane + 1, zIndex: lane + 1, ...memoLook(data, memo) },
      data: { memo: memo.id, lane: String(lane), before: String(memo.start < week), after: String(memo.end > addDays(week, days - 1)) },
      onclick: () => openMemo(memo.id),
    }, svg(month ? 'today' : 'memo', month ? 7 : 11), h('span', null, memo.title))),
    month ? null : hidden.map((count, day) => (count ? h('span', {
      class: 'memo-more', role: 'img', 'aria-label': `메모 ${count}개 더 있음`, style: { gridColumn: day + 1, gridRow: 3 },
    }, `+ ${count}개`) : null)));
}

export const dayLabel = (key) => `${monthDay(key)} ${DAY_NAMES[(keyDate(key).getDay() + 6) % 7]}`;

/**
 * 월, as iOS's MonthCalendarView: the month's weeks with lines between the days, each day its number (today on an amber
 * circle, 토 blue and 일 red, the day shown tinted, another month's days faded) and "+N" under the bars for the 메모 that
 * do not fit. A tap opens the day or the 메모; a long press holds a day for a new 메모 or lifts a 메모 to other days, and a
 * sideways swipe turns the month as ‹ › do (pressMonth).
 */
export function monthGrid(data, month, today, selectDay, openMemo, addMemo, moveMemo, { selected = null, step = null } = {}) {
  const pages = h('div', { class: 'month__pages', role: 'group', 'aria-label': '월간 날짜 페이지', 'aria-description': '좌우로 쓸어서 달을 넘겨요' },
    monthWeeks(month).map((week) => {
      const { hidden } = memoLayout(data.memos, week);
      return h('div', { class: `month__week${hidden.some(Boolean) ? ' has-more' : ''}`, data: { week } },
        h('div', { class: 'month__grid' }, DAY_NAMES.map((_, index) => {
          const key = addDays(week, index);
          const out = key.slice(0, 7) !== month;
          const count = data.memos.filter((m) => m.start <= key && key <= m.end).length;
          return h('button', {
            type: 'button',
            class: ['mday', out && 'is-out', key === today && 'is-today', key === selected && 'is-selected', index === 5 && 'is-sat', index === 6 && 'is-sun'].filter(Boolean).join(' '),
            'aria-label': [`${key.slice(0, 4)}년 ${monthDay(key)}`, out && '다른 달', key === today && '오늘', key === selected && '선택됨', count && `메모 ${count}개`].filter(Boolean).join(', '),
            'aria-description': '두 번 탭하면 일간 보기가 열려요',
            onclick: () => selectDay(key),
          }, h('span', { class: 'mday__num' }, Number(key.slice(8))), hidden[index] ? h('span', { class: 'mday__more' }, `+${hidden[index]}`) : null);
        })),
        memoBars(data, data.memos, week, openMemo, { month: true }));
    }));
  const root = h('div', { class: 'month' }, h('div', { class: 'month__head' }, DAY_NAMES.map((name) => h('span', { role: 'img', 'aria-label': name }, name[0]))), pages);
  pressMonth(root, pages, data, addMemo, moveMemo, step);
  return root;
}

/**
 * A long press (0.35s, as iOS's) on 월, by 박건's choice of 2026-12-03: on a 메모 it lifts the 메모, which follows the finger
 * while the days it would take are tinted and its own bar fades to 0.35 (M14), and letting go moves it there by whole
 * days; anywhere else in a week it holds that day, tinted, and letting go opens a new 메모 on the day it was moved to.
 * Moving sideways before the 0.35s swipes the month, which follows the finger and turns as ‹ › do once let go past a
 * quarter of its width (iOS pages 월 so, T64); moving up or down leaves the page to scroll. The click that ends a long
 * press or a swipe opens nothing.
 */
function pressMonth(root, pages, data, addMemo, moveMemo, step) {
  let press = null;
  let swallow = false;
  const show = () => {
    const { memo, grab, day, chip, x, y } = press;
    const shift = daysBetween(grab, day);
    if (chip) Object.assign(chip.style, { left: `${x - 40}px`, top: `${y - 56}px` });
    tint(root, memo ? addDays(memo.start, shift) : day, memo ? addDays(memo.end, shift) : day);
  };
  const move = (e) => {
    if (e.pointerId !== press.pointer) return;
    const dx = e.clientX - press.x0;
    if (press.swipe) { pages.style.transform = `translateX(${dx}px)`; return; }
    if (!press.active) {
      if (Math.hypot(dx, e.clientY - press.y0) <= 8) return;
      if (step && Math.abs(dx) > Math.abs(e.clientY - press.y0)) {
        clearTimeout(press.timer);
        press.swipe = true;
        pages.style.transform = `translateX(${dx}px)`;
      } else end(false);
      return;
    }
    Object.assign(press, { x: e.clientX, y: e.clientY, day: dayAt(root, e.clientX, e.clientY) ?? press.day });
    show();
  };
  const up = (e) => { if (e.pointerId === press.pointer) end(e.type === 'pointerup', e.clientX); };
  function end(done, x = null) {
    const { memo, grab, day, active, timer, chip, swipe, x0 } = press;
    clearTimeout(timer);
    removeEventListener('pointermove', move);
    removeEventListener('pointerup', up);
    removeEventListener('pointercancel', up);
    press = null;
    if (swipe) {
      pages.style.transform = '';
      swallow = true;
      const dx = (x ?? x0) - x0;
      if (done && Math.abs(dx) >= pages.clientWidth / 4) step(dx < 0 ? 1 : -1);
      return;
    }
    if (!active) return;
    chip?.remove();
    for (const bar of root.querySelectorAll('.memo-bar.is-lifted')) bar.classList.remove('is-lifted');
    tint(root, null);
    swallow = true;
    if (!done) return;
    if (!memo) addMemo(day);
    else if (day !== grab) moveMemo(memo, daysBetween(grab, day));
  }
  root.addEventListener('pointerdown', (e) => {
    swallow = false;
    if (e.button !== 0 || press) return;
    const bar = e.target.closest('.memo-bar');
    const memo = bar ? data.memos.find((m) => m.id === bar.dataset.memo) : null;
    const day = (bar ? memo : e.target.closest('.month__week')) ? dayAt(root, e.clientX, e.clientY) : null;
    if (!day) return;
    press = { memo, grab: day, day, x: e.clientX, y: e.clientY, x0: e.clientX, y0: e.clientY, pointer: e.pointerId, active: false, swipe: false, chip: null };
    press.timer = setTimeout(() => {
      press.active = true;
      navigator.vibrate?.(10);
      if (memo) {
        press.chip = document.body.appendChild(h('div', { class: 'memo-lift', 'aria-hidden': 'true', style: memoLook(data, memo) }, svg('memo', 12), memo.title));
        for (const b of root.querySelectorAll('.memo-bar')) if (b.dataset.memo === memo.id) b.classList.add('is-lifted');
      }
      show();
    }, 350);
    addEventListener('pointermove', move);
    addEventListener('pointerup', up);
    addEventListener('pointercancel', up);
  });
  // Once a day or a 메모 is held, the page must not scroll under the finger, nor show its own long-press menu.
  root.addEventListener('touchmove', (e) => { if (press?.active) e.preventDefault(); }, { passive: false });
  root.addEventListener('contextmenu', (e) => { if (press) e.preventDefault(); });
  root.addEventListener('click', (e) => {
    if (!swallow) return;
    swallow = false;
    e.preventDefault();
    e.stopPropagation();
  }, true);
}

/** The day of 월 under a point, as iOS finds it: the week row at its height, then the seventh of the row at its left. */
function dayAt(root, x, y) {
  for (const row of root.querySelectorAll('.month__week')) {
    const r = row.getBoundingClientRect();
    if (y < r.top || y >= r.bottom) continue;
    const column = Math.floor((x - r.left) / (r.width / 7));
    return column >= 0 && column < 7 ? addDays(row.dataset.week, column) : null;
  }
  return null;
}

/** Tints the days from `first` to `last` under what each week row draws, one piece a row; null takes the tint away. */
function tint(root, first, last = first) {
  for (const old of root.querySelectorAll('.month__tint')) old.remove();
  if (!first) return;
  for (const row of root.querySelectorAll('.month__week')) {
    const from = Math.max(0, daysBetween(row.dataset.week, first));
    const to = Math.min(6, daysBetween(row.dataset.week, last));
    if (from <= to) row.prepend(h('div', { class: 'month__tint', 'aria-hidden': 'true',
      style: { left: `${from / 7 * 100}%`, width: `${(to - from + 1) / 7 * 100}%` } }));
  }
}

/**
 * 년, as iOS's YearCalendarView: twelve months three across, each its name (amber for today's month) over the dates of
 * its own weeks, today on an amber circle and 토 and 일 quiet. A tap opens the month in 월.
 */
export function yearGrid(year, today, selectMonth) {
  return h('div', { class: 'year' }, Array.from({ length: 12 }, (_, i) => {
    const month = `${year}-${String(i + 1).padStart(2, '0')}`;
    return h('button', { type: 'button', class: `year__month${today.startsWith(month) ? ' is-now' : ''}`, 'aria-label': `${i + 1}월`, onclick: () => selectMonth(`${month}-01`) },
      h('strong', null, `${i + 1}월`),
      h('span', { class: 'year__days', 'aria-hidden': 'true' }, monthWeeks(month).flatMap((week) =>
        DAY_NAMES.map((_, day) => {
          const date = addDays(week, day);
          const mine = date.startsWith(month);
          return h('span', { class: [day >= 5 && 'is-weekend', mine && date === today && 'is-today'].filter(Boolean).join(' ') || null },
            mine ? Number(date.slice(8)) : '');
        }))));
  }));
}
