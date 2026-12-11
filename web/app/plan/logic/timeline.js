// Today's 일 and 주 (CA-01, CA-11), as iOS's ScheduleCalendarViewModel and its presentation: where ‹ ›, 오늘, the date
// picker, and 일·주·월·년 take the calendar, its title, the hour a day first opens at, and what each day draws and how.
// Pure.

import { itemOf, recordId } from '../../../core/model.js';
import { darkInk, fillOf } from '../../../core/look.js';
import { DAY_NAMES, addDays, clock, daysBetween, keyDate, mondayOf, monthDay } from '../../../core/time.js';
import { eventPieces, lifePieces } from '../../../core/week.js';
import { categoryLook } from '../../manage/logic.js';

/**
 * Where the calendar is: `date`, the chosen day ('YYYY-MM-DD'), `month`, the month 월 and 년 show ('YYYY-MM', iOS's
 * monthAnchorDate), and `mode`: 'day', 'week', 'month', or 'year'.
 */

const addMonths = (month, n) => {
  const [y, m] = month.split('-').map(Number);
  const i = y * 12 + m - 1 + n;
  return `${Math.floor(i / 12)}-${String((i % 12) + 1).padStart(2, '0')}`;
};

/** The same day `n` years on, the end of February for a leap day. */
function addYears(date, n) {
  const [y, m, d] = date.split('-').map(Number);
  const last = new Date(y + n, m, 0).getDate();
  return `${y + n}-${String(m).padStart(2, '0')}-${String(Math.min(d, last)).padStart(2, '0')}`;
}

/** ‹ › (T6, T7): 일 a day, 주 seven days; 월 moves only the month in view; 년 moves the date and the month a year. */
export function step(pos, n) {
  if (pos.mode === 'day') return { ...pos, date: addDays(pos.date, n) };
  if (pos.mode === 'week') return { ...pos, date: addDays(pos.date, 7 * n) };
  if (pos.mode === 'month') return { ...pos, month: addMonths(pos.month, n) };
  return { ...pos, date: addYears(pos.date, n), month: addMonths(pos.month, 12 * n) };
}

/** 일·주·월·년 (T8): 월, and 년 from 일 or 주, show the chosen date's month; 년 from 월 keeps the month in view. */
export function setMode(pos, mode) {
  if (mode === pos.mode) return pos;
  const month = mode === 'month' || (mode === 'year' && pos.mode !== 'month') ? pos.date.slice(0, 7) : pos.month;
  return { date: pos.date, month, mode };
}

/** A date picked in the title's picker (T5); in 월 and 년 the month in view follows it. */
export function pickDate(pos, date) {
  return { ...pos, date, month: pos.mode === 'month' || pos.mode === 'year' ? date.slice(0, 7) : pos.month };
}

/** 오늘: the chosen date and the month in view go to `today`. */
export const goToday = (pos, today) => ({ ...pos, date: today, month: today.slice(0, 7) });

/**
 * The title (T3, T4), the unit ‹ › name (이전 날, 다음 주, …), and whether what is shown holds today, when 오늘 does not
 * show (T6): 일 and 주 follow the chosen date, 월 and 년 the month in view.
 */
export function heading(pos, today) {
  const week = mondayOf(pos.date);
  const [, m, d] = pos.date.split('-').map(Number);
  const [year, month] = pos.month.split('-').map(Number);
  if (pos.mode === 'day') return { title: `${m}월 ${d}일 ${DAY_NAMES[daysBetween(week, pos.date)]}`, unit: '날', holdsToday: pos.date === today };
  if (pos.mode === 'week') return { title: `${monthDay(week)} – ${monthDay(addDays(week, 6))}`, unit: '주', holdsToday: week === mondayOf(today) };
  if (pos.mode === 'month') return { title: `${year}년 ${month}월`, unit: '달', holdsToday: pos.month === today.slice(0, 7) };
  return { title: `${year}년`, unit: '해', holdsToday: year === Number(today.slice(0, 4)) };
}

/** 주's date header, "E d" (T59): '수 9'. */
export const weekdayLabel = (date) => `${DAY_NAMES[(keyDate(date).getDay() + 6) % 7][0]} ${Number(date.slice(8))}`;

/** A date as its header in 주 names it to a screen reader (dateTitle): '2026년 12월 9일'. */
export const dateTitle = (date) => `${Number(date.slice(0, 4))}년 ${Number(date.slice(5, 7))}월 ${Number(date.slice(8))}일`;

/**
 * The hour 일 and 주 first open at (T21), as iOS's DayCalendarInitialScrollPolicy: two hours before now on today, an
 * hour before the first of the day's blocks that starts that day (one carried over from the night before does not),
 * else 08:00.
 */
export function initialHour(date, nowStamp, blocks) {
  if (date === nowStamp.slice(0, 10)) return Math.max(Number(nowStamp.slice(11, 13)) - 2, 0);
  const first = blocks.filter((b) => b.starts).reduce((a, b) => (!a || b.start < a.start ? b : a), null);
  return first ? Math.max(Math.floor(first.start / 60) - 1, 0) : 8;
}

const INDIGO = '#4C42C2';
const SLATE = '#7A8CC4';

/**
 * Each kind's look (ScheduleBlockStyle): its fill strength in its 카테고리's color, or without one indigo for Marune's
 * work and slate for an 일정; only an 일정 has a border. Its icon and its word in the spoken label.
 */
const KINDS = {
  projectTask: { alpha: 0.8, hue: INDIGO, border: false, icon: null, word: '프로젝트 할 일' },
  routine: { alpha: 0.52, hue: INDIGO, border: false, icon: 'routine', word: '루틴' },
  task: { alpha: 0.3, hue: INDIGO, border: false, icon: null, word: '할 일' },
  fixedEvent: { alpha: 0.3, hue: SLATE, border: true, icon: 'pin', word: '일정' },
};
const STATUS_WORDS = { done: '완료', partial: '일부', missed: '못 함' };
/** iOS dims a block of 못 함 to this over its opaque base. */
const NOT_DONE = 0.62;

const span = (a, z) => `${clock(a % 1440)}–${clock(z % 1440)}`;

function block(records, { ref, date, start, end, starts, title, kind, color, constraint, time, location = '', movable }) {
  const look = KINDS[kind];
  const status = records.get(recordId({ kind: ref.kind === 'plan' ? 'block' : 'event', id: ref.id }))?.status ?? null;
  const dim = status === 'missed';
  return {
    id: ref.id, ref, date, start, end, starts, title, kind, icon: look.icon, time,
    fill: fillOf(color ?? look.hue, dim ? look.alpha * NOT_DONE : look.alpha),
    line: look.border ? color ?? SLATE : null, dark: color ? darkInk(color, look.alpha) : false, status, dim,
    label: [title, time, look.word, constraint, status ? STATUS_WORDS[status] : '기록 없음', location].filter(Boolean).join(', '),
    movable: movable && !status,
  };
}

/** A plan's title, kind, and 카테고리 color: a 할 일 placed by hand is drawn as an 일정, as iOS's directUser work. */
function planLook(data, p) {
  const found = itemOf(data, p.item);
  if (!found) return null;
  const { kind, item } = found;
  const project = kind === 'task' && item.project ? data.projects.find((x) => x.key === item.project) ?? null : null;
  const category = kind === 'task' && item.project ? project?.category : item.category;
  const shape = kind === 'routine' ? 'routine' : p.source === 'user' ? 'fixedEvent' : kind === 'project' || project ? 'projectTask' : 'task';
  return { title: item.title, kind: shape, color: categoryLook(data, category).color };
}

const rgba = (hex, alpha) => `rgba(${[1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16)).join(', ')}, ${alpha})`;

/**
 * What 일 and 주 draw on each of `dates`: Map date → { blocks, bands }. Blocks are the planned plans and the 일정 (a
 * piece of each day an 일정 covers); bands are the 보호 일정 and their travel, under the blocks (T28, T29). A
 * flexible 보호 일정 keeps only part of its window, so only its travel is drawn (T30). Free time, plans an 일정 pushed
 * out, and where a plan came from are not drawn (T32–T34).
 */
export function timelineDays(data, dates, nowStamp) {
  const records = new Map(data.records.map((r) => [r.id, r]));
  const lives = new Map(data.life.map((f) => [f.id, f]));
  const out = new Map(dates.map((date) => [date, { blocks: [], bands: [] }]));
  for (const week of new Set(dates.map(mondayOf))) {
    const doc = data.weeks.find((w) => w.week === week);
    const dayOf = (d) => out.get(addDays(week, d));
    for (const p of doc?.plans ?? []) {
      const day = dayOf(p.day);
      const look = day && p.state === 'planned' ? planLook(data, p) : null;
      if (!look) continue;
      const date = addDays(week, p.day);
      day.blocks.push(block(records, {
        ref: { kind: 'plan', id: p.id }, date, start: p.start, end: p.end, starts: true, ...look,
        constraint: p.source === 'user' ? '고정' : '유동', time: span(p.start, p.end),
        movable: `${date}T${clock(p.start)}` > nowStamp,
      }));
    }
    for (const e of eventPieces(data, week)) {
      const day = dayOf(e.day);
      if (!day) continue;
      const whole = data.events.find((x) => x.id === e.id);
      const date = addDays(week, e.day);
      day.blocks.push(block(records, {
        ref: { kind: 'event', id: e.id }, date, start: e.start, end: e.end, starts: whole.start.slice(0, 10) === date,
        title: e.title, kind: 'fixedEvent', color: categoryLook(data, e.category).color, constraint: '고정',
        time: `${whole.start.slice(11, 16)}–${whole.end.slice(11, 16)}`, location: whole.location,
        // One past midnight moves too, as iOS's ScheduleBlockTimeChangePolicy lets it (T44).
        movable: whole.start > nowStamp,
      }));
    }
    for (const f of lifePieces(data, week)) {
      const day = dayOf(f.day);
      if (!day || (lives.get(f.id)?.need != null && !f.travel)) continue;
      day.bands.push({
        id: f.id, date: addDays(week, f.day), start: f.start, end: f.end, title: f.title,
        fill: rgba(categoryLook(data, f.category).color ?? SLATE, 0.18), label: `${f.title}, 보호 일정, 반복 일정`,
      });
    }
  }
  return out;
}
