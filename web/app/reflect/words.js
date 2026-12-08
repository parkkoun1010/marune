// How Today, Reflect, and 검색 write dates, times, and states.

import { DAY_NAMES, monthDay } from '../../core/time.js';
import { now } from '../clock.js';

const pad = (n) => String(n).padStart(2, '0');

/** The app's now as a stamp 'YYYY-MM-DDTHH:MM'. */
export function nowStamp() {
  const d = now();
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

/** 0 for Monday, as DAY_NAMES counts. */
const weekday = (date) => (new Date(Number(date.slice(0, 4)), Number(date.slice(5, 7)) - 1, Number(date.slice(8, 10))).getDay() + 6) % 7;

/** '12월 9일 수요일'. */
export const dayTitle = (date) => `${monthDay(date)} ${DAY_NAMES[weekday(date)]}`;

/** '12월 9일 (수)', with the year when it is not this year's. */
export function dayShort(date, nowS = nowStamp()) {
  const year = date.slice(0, 4) === nowS.slice(0, 4) ? '' : `${Number(date.slice(0, 4))}년 `;
  return `${year}${monthDay(date)} (${DAY_NAMES[weekday(date)][0]})`;
}

/** '15:00–17:00'; an end at the next midnight is 24:00, and an end on a later day names that day. */
export function range(start, end) {
  const s = start.slice(11, 16);
  if (end.slice(0, 10) === start.slice(0, 10)) return `${s}–${end.slice(11, 16)}`;
  const next = new Date(Number(start.slice(0, 4)), Number(start.slice(5, 7)) - 1, Number(start.slice(8, 10)) + 1);
  const nextKey = `${next.getFullYear()}-${pad(next.getMonth() + 1)}-${pad(next.getDate())}`;
  if (end.slice(0, 10) === nextKey && end.slice(11) === '00:00') return `${s}–24:00`;
  return `${s}–${monthDay(end.slice(0, 10))} ${end.slice(11, 16)}`;
}

/** '12월 9일 (수) 15:00–17:00'. */
export const when = (start, end, nowS) => `${dayShort(start.slice(0, 10), nowS)} ${range(start, end)}`;

/** A record state's name: 완료, 일부, 못 함, 기록 없음, 진행 중, 예정. */
export const STATE_NAMES = { done: '완료', partial: '일부', missed: '못 함', unknown: '기록 없음', ongoing: '진행 중', scheduled: '예정' };

/** What a record says in a row: '완료', '완료 50분' when minutes were entered, '일부 45분', '못 함'. */
export function recordText(record) {
  if (!record) return STATE_NAMES.unknown;
  const name = STATE_NAMES[record.status];
  return record.status !== 'missed' && record.minutes ? `${name} ${duration(record.minutes)}` : name;
}

export function duration(minutes) {
  const h = Math.trunc(minutes / 60), m = minutes % 60;
  return h > 0 && m > 0 ? `${h}시간 ${m}분` : h > 0 ? `${h}시간` : `${m}분`;
}

/** The color a 카테고리 key draws in: its own, or its parent's for a 세부 카테고리, or null. */
export function categoryColor(data, key) {
  const c = data.categories.find((x) => x.key === key);
  if (!c) return null;
  const top = c.parent ? data.categories.find((x) => x.key === c.parent) : c;
  return top && !top.archived ? top.color : null;
}
