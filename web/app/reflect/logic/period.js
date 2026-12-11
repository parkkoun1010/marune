// Reflect's periods (RF-01): 주 from Monday 00:00, and 월, 분기 (1–3, 4–6, 7–9, 10–12월), 반기, and 년 by the calendar.
// A period is { unit, start, end } as date keys, end exclusive. The period that holds now is read up to now.

import { addDays, monthDay } from '../../../core/time.js';

export const UNITS = [['week', '주'], ['month', '월'], ['quarter', '분기'], ['half', '반기'], ['year', '년']];
const MONTHS = { month: 1, quarter: 3, half: 6, year: 12 };

/** 'YYYY-MM-01' of the month `month0` months after January of `year` (month0 may leave the year). */
function firstOfMonth(year, month0) {
  const y = year + Math.floor(month0 / 12);
  const m = ((month0 % 12) + 12) % 12;
  return `${y}-${String(m + 1).padStart(2, '0')}-01`;
}

/** The period of `unit` that holds the date key `key`. */
export function periodOf(unit, key) {
  if (unit === 'week') {
    const d = new Date(Number(key.slice(0, 4)), Number(key.slice(5, 7)) - 1, Number(key.slice(8, 10)));
    const start = addDays(key, -((d.getDay() + 6) % 7));
    return { unit, start, end: addDays(start, 7) };
  }
  const y = Number(key.slice(0, 4)), m0 = Number(key.slice(5, 7)) - 1;
  const first = Math.floor(m0 / MONTHS[unit]) * MONTHS[unit];
  return { unit, start: firstOfMonth(y, first), end: firstOfMonth(y, first + MONTHS[unit]) };
}

/** The period `n` periods after `period`, or before it when n is negative. */
export function shift(period, n) {
  if (period.unit === 'week') return periodOf('week', addDays(period.start, 7 * n));
  return periodOf(period.unit, firstOfMonth(Number(period.start.slice(0, 4)), Number(period.start.slice(5, 7)) - 1 + MONTHS[period.unit] * n));
}

/** What a period is read over, as stamps [from, to): all of it, or up to `nowStamp` while it holds now. */
export function span(period, nowStamp) {
  const from = `${period.start}T00:00`, end = `${period.end}T00:00`;
  const current = from <= nowStamp && nowStamp < end;
  return { from, to: current ? nowStamp : end, current };
}

/** Whether `period` is after the one that holds now, where › stops. */
export const isFuture = (period, nowStamp) => `${period.start}T00:00` > nowStamp;

/**
 * The period's name (ReviewPeriodLabel): a week as its days, '11월 9일–15일', '10월 27일–11월 2일', or '12월 7일' for one
 * day, up to today while it runs; the others '2026년 12월', '2026년 4분기', '2026년 하반기', '2026년'.
 */
export function label(period, nowStamp) {
  const y = Number(period.start.slice(0, 4)), m = Number(period.start.slice(5, 7));
  if (period.unit === 'month') return `${y}년 ${m}월`;
  if (period.unit === 'quarter') return `${y}년 ${(m - 1) / 3 + 1}분기`;
  if (period.unit === 'half') return `${y}년 ${m <= 6 ? '상반기' : '하반기'}`;
  if (period.unit === 'year') return `${y}년`;
  const { to, current } = span(period, nowStamp);
  let last = current ? (to.endsWith('T00:00') ? addDays(to.slice(0, 10), -1) : to.slice(0, 10)) : addDays(period.end, -1);
  if (last < period.start) last = period.start;
  if (last === period.start) return monthDay(period.start);
  const sameMonth = last.slice(0, 7) === period.start.slice(0, 7);
  return `${monthDay(period.start)}–${sameMonth ? `${Number(last.slice(8, 10))}일` : monthDay(last)}`;
}

/** The period line under the stepper: its name, and ' · 진행 중' while it holds now (ReviewPeriodLabel). */
export function periodText(period, nowStamp) {
  return `${label(period, nowStamp)}${span(period, nowStamp).current ? ' · 진행 중' : ''}`;
}

const STEPS = { week: '주', month: '달', quarter: '분기', half: '반기', year: '해' };

/** What the ‹ and › buttons say to a screen reader. */
export const arrowNames = (unit) => [`이전 ${STEPS[unit]}`, `다음 ${STEPS[unit]}`];

/**
 * Where › goes from `period`: the nearest later period one of `spans` reaches, before the one that holds now; else
 * straight to the one that holds now.
 */
export function nextWith(period, spans, nowStamp) {
  const current = periodOf(period.unit, nowStamp.slice(0, 10));
  let best = null;
  for (const s of spans) {
    if (s.end <= `${period.end}T00:00`) continue;
    const first = s.start.slice(0, 10) > period.end ? s.start.slice(0, 10) : period.end;
    const p = periodOf(period.unit, first);
    if (p.start < current.start && (!best || p.start < best.start)) best = p;
  }
  return best ?? current;
}

/**
 * The nearest period before `period` that one of `spans` ([{ start, end }] stamps) reaches, or null: ‹ goes back only
 * to periods with something in them. A span belongs to every period it overlaps.
 */
export function previousWith(period, spans) {
  let best = null;
  for (const s of spans) {
    if (s.start >= `${period.start}T00:00`) continue;
    // The last instant of a span is just before its end, so one that ends at midnight stays in the day before.
    const lastDay = s.end.endsWith('T00:00') ? addDays(s.end.slice(0, 10), -1) : s.end.slice(0, 10);
    const reach = lastDay < period.start ? lastDay : addDays(period.start, -1);
    const p = periodOf(period.unit, reach < s.start.slice(0, 10) ? s.start.slice(0, 10) : reach);
    if (!best || p.start > best.start) best = p;
  }
  return best;
}
