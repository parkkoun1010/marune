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

/** A block's time in Reflect's 일정별 기록: '11월 13일 목 09:00–10:00', naming the end's day when it is another, never a year. */
export function interval(start, end) {
  const day = (s) => `${monthDay(s.slice(0, 10))} ${DAY_NAMES[weekday(s.slice(0, 10))][0]}`;
  const head = `${day(start)} ${start.slice(11, 16)}`;
  return end.slice(0, 10) === start.slice(0, 10) ? `${head}–${end.slice(11, 16)}` : `${head}–${day(end)} ${end.slice(11, 16)}`;
}

/** Reflect's date: '11월 17일', '2027년 1월 5일' in a year other than now's, and ' 15:00' after it for a stamp. */
export function dateText(value, nowS = nowStamp()) {
  const year = value.slice(0, 4) === nowS.slice(0, 4) ? '' : `${Number(value.slice(0, 4))}년 `;
  return `${year}${monthDay(value.slice(0, 10))}${value.length > 10 ? ` ${value.slice(11, 16)}` : ''}`;
}

/** A record state's name: 완료, 일부, 못 함, 기록 없음, 진행 중, 예정. */
export const STATE_NAMES = { done: '완료', partial: '일부', missed: '못 함', unknown: '기록 없음', ongoing: '진행 중', scheduled: '예정' };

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
