// The day groups of a 보호 일정's times, as iOS's FirstRunEditingDomain, without DOM: 매일, 평일/주말 or 요일별 지정, and
// what each group is called. The 보호 일정 editor (life.js, life-logic.js) uses them. Days are the web's, Monday first
// (0 월 … 6 일); a sleep's days are the nights it starts, as iOS shows.

import { DAY_NAMES } from '../../core/time.js';

const ALL = [0, 1, 2, 3, 4, 5, 6];
const SHORT = DAY_NAMES.map((name) => name[0]);
const SUNDAY_FIRST = [6, 0, 1, 2, 3, 4, 5];
const sundayFirst = (days) => SUNDAY_FIRST.filter((d) => days.includes(d));
const mondayFirst = (days) => ALL.filter((d) => days.includes(d));

const row = (id, days, start, end) => ({ id, days: [...days], start, end, need: null, travelBefore: 0, travelAfter: 0 });

/** Every day at one time. `complete` asks every day to have a time (sleep); `sleep` makes 평일/주말 nights. */
export const dayPattern = (start, end, { complete = false, sleep = false } = {}) =>
  ({ mode: 'everyDay', rows: [row('every-day', ALL, start, end)], complete, sleep, canonical: [start, end] });

/** 평일/주말's two groups: 월–금 and 토·일, or for sleep the nights 일–목 and 금·토. */
export const groupDays = (sleep) => (sleep ? [[6, 0, 1, 2, 3], [4, 5]] : [[0, 1, 2, 3, 4], [5, 6]]);

/** 매일, 평일/주말 or 요일별 지정, each starting again from the group's first times. */
export function selectMode(p, mode) {
  if (p.mode === mode) return p;
  const [start, end] = p.canonical;
  const rows = mode === 'everyDay' ? [row('every-day', ALL, start, end)]
    : mode === 'weekdayWeekend' ? groupDays(p.sleep).map((days, i) => row(i ? 'weekend' : 'weekday', days, start, end))
      : [row('custom-1', [], start, end)];
  return { ...p, mode, rows };
}

export const unassigned = (p) => ALL.filter((d) => !p.rows.some((r) => r.days.includes(d)));

/** 시간 패턴 추가: the first day still without a time, at the last row's times. */
export function addRow(p) {
  const last = p.rows.at(-1);
  const next = unassigned(p)[0];
  return { ...p, rows: [...p.rows, row(`custom-${p.rows.length + 1}`, next == null ? [] : [next], last?.start ?? 9 * 60, last?.end ?? 10 * 60)] };
}

/** A row's name: 매일, 평일 or 주말, a sleep's nights, or the days picked. */
export function rowTitle(p, r) {
  if (p.mode === 'everyDay') return '매일';
  if (p.mode === 'weekdayWeekend') return p.sleep ? sleepDayLabel(r.days) : r.id === 'weekday' ? '평일' : '주말';
  return r.days.length ? mondayFirst(r.days).map((d) => SHORT[d]).join('·') : '요일을 선택해 주세요';
}

/** A sleep's nights, Sunday first; all seven read 매일. */
const sleepDayLabel = (days) => (days.length === 7 ? '매일' : sundayFirst(days).map((d) => SHORT[d]).join('·'));
