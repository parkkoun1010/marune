import { DAY_NAMES, addDays, keyDate, monthDay } from '../../core/time.js';
import { memoLayout, monthWeeks } from '../../core/calendar.js';
import { dayItems } from '../../core/week.js';
import { h, over, svg } from '../ui.js';

const DAY_MEMO_LIMIT = 3;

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

export function memoBars(memos, week, selectDay, openMemo) {
  const { bars, hidden } = memoLayout(memos, week);
  if (!bars.length) return null;
  const lanes = Math.max(...bars.map((bar) => bar.lane)) + 1;
  return h('div', { class: 'memo-bars' },
    bars.map(({ memo, lane, start, end }) => h('button', {
      type: 'button', class: 'memo-bar', title: memo.title,
      style: { gridColumn: `${start + 1} / ${end + 2}`, gridRow: lane + 1 },
      data: { before: String(memo.start < week), after: String(memo.end > addDays(week, 6)) },
      onclick: () => openMemo(memo.id),
    }, memo.title)),
    hidden.map((count, day) => count ? h('button', {
      type: 'button', class: 'memo-bar__more', style: { gridColumn: day + 1, gridRow: lanes + 1 },
      'aria-label': `${monthDay(addDays(week, day))} 메모 ${count}개 더 보기`, onclick: () => selectDay(addDays(week, day)),
    }, `+${count}`) : null));
}

const dayLabel = (key) => `${monthDay(key)} ${DAY_NAMES[(keyDate(key).getDay() + 6) % 7]}`;

export function monthGrid(data, month, today, selectDay, openMemo) {
  return h('div', { class: 'month' },
    h('div', { class: 'month__head' }, DAY_NAMES.map((name) => h('span', null, name[0]))),
    monthWeeks(month).map((week) => {
      const days = DAY_NAMES.map((_, index) => addDays(week, index));
      return h('div', { class: 'month__week' },
        h('div', { class: 'month__grid' }, days.map((key) => h('button', {
          type: 'button', class: `mday${key.slice(0, 7) !== month ? ' is-out' : ''}${key === today ? ' is-today' : ''}`,
          'aria-label': dayLabel(key), onclick: () => selectDay(key),
        }, Number(key.slice(8))))),
        memoBars(data.memos, week, selectDay, openMemo),
        h('div', { class: 'month__grid' }, days.map((key) => {
          const items = dayItems(data, key);
          return h('button', { type: 'button', class: 'mday mday--items', tabindex: -1,
            'aria-label': dayLabel(key), onclick: () => selectDay(key),
          }, items.slice(0, 2).map((item) => h('span', { class: 'mday__event' }, item.title)),
          items.length > 2 ? h('span', { class: 'mday__more' }, `+${items.length - 2}`) : null);
        })));
    }));
}

export function yearGrid(year, today, selectMonth) {
  return h('div', { class: 'year' }, Array.from({ length: 12 }, (_, i) => {
    const month = `${year}-${String(i + 1).padStart(2, '0')}`;
    return h('button', { type: 'button', class: 'year__month', onclick: () => selectMonth(`${month}-01`) },
      h('strong', null, `${i + 1}월`),
      h('span', { class: 'year__days', 'aria-hidden': 'true' }, monthWeeks(month).flatMap((week) =>
        DAY_NAMES.map((_, day) => {
          const date = addDays(week, day);
          return h('span', { class: date === today ? 'is-today' : null }, date.startsWith(month) ? Number(date.slice(8)) : '');
        }))));
  }));
}
