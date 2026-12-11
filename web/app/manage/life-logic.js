// 관리 › 보호 일정's editor and + › 보호 일정's form as iOS's LifeFrameEditDraft and LifeFrameNewItemDraft
// (LifeFrameEditing.swift), without DOM: what each shows, why 저장 or 추가 stays off, and what a save writes. Days are
// the web's, Monday first (0 월 … 6 일); a 수면's are the nights it starts, as the list shows them.

import { DAY, addDays } from '../../core/time.js';
import { isSleep, shownDays, sleepRefusal } from './logic.js';
import * as S from './start-logic.js';

const NOON = 12 * 60;

export const SLEEP_NIGHT_NOTE = '요일은 잠드는 날이에요. 자정 넘어 낮 12시 전에 잠들면 전날로 쳐요.';
/** What + › 보호 일정 says when the store refuses its items (iOS's userFacingError). */
export const ADD_FAILURE = '추가하지 못했어요. 필수 정보를 확인하고 다시 시도해 주세요.';

const named = (title) => title.trim() === '수면';
/** Minutes from `start` to `end` on the clock, through midnight; 0 when they meet. */
const span = (start, end) => (end - start + DAY) % DAY;
/** A 수면 is stored on the day it starts: one starting after midnight and before noon, a day after the night shown. */
const storedDays = (days, start, sleep) => (sleep && start < NOON ? days.map((d) => (d + 1) % 7) : [...days]).sort((a, b) => a - b);
const sameDays = (a, b) => [...a].sort().join() === [...b].sort().join();

function levelNote(flexible, band) {
  if (!flexible) return '이 시간을 모두 비워 둬요.';
  return band ? '시간대 안에서 정한 시간을 한 번에 이어서 비워 둬요.' : '하루 중 어딘가에 정한 시간을 한 번에 이어서 비워 둬요.';
}

/** 기간 as a form opens it (FirstRunActivePeriodEditorState): off, from today for 90 days; or on, with the stored dates. */
export function periodOf(from, to, today) {
  const later = addDays(today, 90);
  if (!from && !to) return { on: false, start: today, end: later };
  const start = from ?? today;
  const end = to ?? later;
  return { on: true, start, end: end < start ? start : end };
}

const samePeriod = (a, b) => a.on === b.on && a.start === b.start && a.end === b.end;

/** Picking a project takes its 카테고리, which the form then locks; 없음, or a project without one, keeps the one there is. */
export const withProject = (d, p) => ({ ...d, project: p?.key ?? null, category: p?.category ?? d.category });

// ---- the editor

/** A stored item opened in the editor. A 유동 one with no 시간대 opens at 09:00 for its length, so turning one on is valid. */
export function editDraft(f, today) {
  const whole = f.need != null && f.start === 0 && f.end === DAY;
  const start = whole ? 9 * 60 : f.start % DAY;
  const end = whole ? (9 * 60 + f.need) % DAY : f.end % DAY;
  const band = f.need != null && !whole;
  const period = periodOf(f.from, f.to, today);
  return {
    original: f, title: f.title, days: shownDays(f), start, end, need: f.need, band,
    travelBefore: f.travelBefore, travelAfter: f.travelAfter, category: f.category, project: f.project, period,
    stored: { start, end, need: f.need, band, period },
  };
}

/** What the editor shows for a draft: a 유동 수면 always keeps its time inside a 시간대. */
export function editView(d) {
  const sleep = named(d.title);
  const flexible = d.need != null;
  const band = flexible && (sleep || d.band);
  return {
    sleep, level: flexible ? 'flexible' : 'fixed', band, offersBand: flexible && !sleep, showsTimes: !flexible || band,
    // iOS gives 이동 시간 to a 고정 fixed commitment; the web keeps no kind, so it is every 고정 item that is not 수면.
    keepsTravel: !flexible && !sleep,
    note: levelNote(flexible, band),
    startTitle: band ? '시간대 시작' : sleep ? '자는 시간' : '시작',
    endTitle: band ? '시간대 끝' : sleep ? '일어나는 시간' : '종료',
    needTitle: band ? '그 안에서 필요한 시간' : '필요한 시간',
  };
}

/** 고정 drops the length; 유동 takes the one it had, the stored one, or the whole range, at least 15분. */
export function selectLevel(d, level) {
  return { ...d, need: level === 'fixed' ? null : d.need ?? d.stored.need ?? Math.max(15, span(d.start, d.end)) };
}

const SAME_TIMES = '시작과 끝을 다르게 정해 주세요.';
const KEPT = ['title', 'start', 'end', 'need', 'from', 'to', 'travelBefore', 'travelAfter', 'category', 'project'];

/**
 * What 저장 would write and whether it may: { doc, message, canSave, dropped }. `message` is the first problem in iOS's
 * order, or else the night the save would leave without 수면; `doc` is null while there is a problem. Untouched times
 * keep the stored ones, and the 기간 applies only once it was changed, so one with an open end stays as it is.
 */
export function editResult(data, d) {
  const f = d.original;
  const v = editView(d);
  const window = span(d.start, d.end);
  const touched = d.start !== d.stored.start || d.end !== d.stored.end || d.need !== d.stored.need || v.band !== d.stored.band;
  const shape = !touched ? { start: f.start, end: f.end, need: f.need }
    : d.need != null && !v.band ? { start: 0, end: DAY, need: d.need } : { start: d.start, end: d.start + window, need: d.need };
  // A 기간 goes when the item becomes 수면; a 수면 stored with one keeps it.
  const dropsPeriod = v.sleep && !isSleep(f);
  const dates = dropsPeriod ? { from: null, to: null }
    : !v.sleep && !samePeriod(d.period, d.stored.period) ? (d.period.on ? { from: d.period.start, to: d.period.end } : { from: null, to: null })
      : { from: f.from, to: f.to };
  const travel = !v.keepsTravel && f.travelBefore + f.travelAfter > 0;
  const period = dropsPeriod && Boolean(f.from || f.to);
  const dropped = travel && period ? '저장하면 이동 시간과 기간이 빠져요.' : travel ? '저장하면 이동 시간이 빠져요.' : period ? '저장하면 기간이 빠져요.' : null;
  const shapeProblem = !touched || (d.need != null && !v.band) ? null
    : !window ? SAME_TIMES : d.need != null && d.need > window ? '필요한 시간은 시간대보다 길 수 없어요.' : null;
  const message = !d.days.length ? '요일을 하나 이상 골라 주세요.' : !d.title.trim() ? '이름을 입력해 주세요.'
    : shapeProblem ?? (dates.from && dates.to && dates.from > dates.to ? '끝나는 날은 시작하는 날보다 앞설 수 없어요.' : null);
  if (message) return { doc: null, message, canSave: false, dropped };
  const doc = {
    ...f, title: d.title.trim(), days: storedDays(d.days, shape.start, v.sleep), ...shape, ...dates,
    travelBefore: v.keepsTravel ? d.travelBefore : 0, travelAfter: v.keepsTravel ? d.travelAfter : 0, category: d.category, project: d.project,
  };
  const refusal = sleepRefusal(data.life, data.life.map((x) => (x.id === f.id ? doc : x)));
  const changed = !sameDays(doc.days, f.days) || KEPT.some((k) => doc[k] !== f[k]);
  return { doc, message: refusal, canSave: !refusal && changed, dropped };
}

/** Why deleting item `id` is refused: a night that had 수면 would have none. Asked before 지울까요. */
export const deleteRefusal = (data, id) => sleepRefusal(data.life, data.life.filter((x) => x.id !== id));

// ---- + › 보호 일정

/** A new item: 고정, every day 09:00–10:00, no 카테고리 or project. */
export function addDraft() {
  return { title: '', level: 'fixed', band: false, pattern: S.dayPattern(9 * 60, 10 * 60), category: null, project: null };
}

/** A new name. One that becomes or stops being 수면 moves 평일/주말's two rows to that kind's days, keeping their times. */
export function withTitle(d, title) {
  const sleep = named(title);
  const p = d.pattern;
  if (p.sleep === sleep) return { ...d, title };
  const groups = S.groupDays(sleep);
  const rows = p.mode === 'weekdayWeekend' && p.rows.length === 2 ? p.rows.map((r, i) => ({ ...r, days: [...groups[i]] })) : p.rows;
  return { ...d, title, pattern: { ...p, sleep, rows } };
}

/** What the form shows: 유동 rows keep a length, with times only inside a 시간대; 이동 시간 is a 고정 row's. */
export function addView(d) {
  const sleep = named(d.title);
  const flexible = d.level === 'flexible';
  const band = flexible && (sleep || d.band);
  return {
    sleep, band, offersBand: flexible && !sleep, ranges: flexible, showsTimes: !flexible || band, travelRows: !flexible && !sleep,
    note: levelNote(flexible, band), dayNote: sleep ? SLEEP_NIGHT_NOTE : null,
    startTitle: flexible ? '시간대 시작' : sleep ? '자는 시간' : '시작',
    endTitle: flexible ? '시간대 끝' : sleep ? '일어나는 시간' : '종료',
    needTitle: band ? '그 안에서 필요한 시간' : '필요한 시간',
  };
}

/** The length a 유동 row keeps free: the one picked, or its whole range. */
export const rowNeed = (r) => r.need ?? span(r.start, r.end);

/**
 * 시간 패턴 추가, with an id no other row has, so each row's 이동 시간 switch stays its own after a 삭제. The new row
 * takes the first day without a time as iOS counts its weekday numbers, from Sunday (일, then 월 to 토).
 */
export function addRow(p) {
  const next = S.addRow(p);
  const taken = new Set(p.rows.map((r) => r.id));
  let n = p.rows.length + 1;
  while (taken.has(`custom-${n}`)) n += 1;
  const free = S.unassigned(p);
  const first = [6, 0, 1, 2, 3, 4, 5].find((day) => free.includes(day));
  next.rows[next.rows.length - 1] = { ...next.rows.at(-1), id: `custom-${n}`, days: first == null ? [] : [first] };
  return next;
}

/**
 * The items 추가 writes, one per row, or null while 추가 stays off (iOS's canSubmitLifeFrame): a name, days in every row
 * and in one row only, a start apart from the end where times are kept, and a length that fits.
 */
export function addItems(d, period) {
  const title = d.title.trim();
  if (!title) return null;
  const v = addView(d);
  const seen = new Set();
  for (const r of d.pattern.rows) {
    if (!r.days.length || r.days.some((day) => seen.has(day))) return null;
    r.days.forEach((day) => seen.add(day));
    if (v.showsTimes && r.start === r.end) return null;
  }
  const dates = !v.sleep && period.on ? { from: period.start, to: period.end } : { from: null, to: null };
  const items = [];
  for (const r of d.pattern.rows) {
    const window = span(r.start, r.end);
    const need = v.ranges ? rowNeed(r) : null;
    if (need != null && (need < 1 || need > (v.band ? window : DAY))) return null;
    const [start, end] = v.ranges && !v.band ? [0, DAY] : [r.start, r.start + window];
    items.push({
      title, days: storedDays(r.days, start, v.sleep), start, end, need, ...dates,
      travelBefore: v.travelRows ? r.travelBefore : 0, travelAfter: v.travelRows ? r.travelAfter : 0, category: d.category, project: d.project,
    });
  }
  return items;
}

const sameItem = (a, b) => a.title.trim().toLowerCase() === b.title.trim().toLowerCase() && sameDays(a.days, b.days)
  && ['start', 'end', 'need', 'from', 'to', 'travelBefore', 'travelAfter'].every((k) => a[k] === b[k]);

/** The docs not stored already: iOS adds next to the stored items and skips one stored the same way, its 카테고리 aside. */
export function additions(life, docs) {
  const kept = [...life];
  return docs.filter((doc) => {
    if (kept.some((x) => sameItem(x, doc))) return false;
    kept.push(doc);
    return true;
  });
}

/** Whether a 기간 ends before it starts, which iOS's form lets through and its store refuses (ADD_FAILURE). */
export const periodInverted = (items) => items.some((x) => x.from && x.to && x.from > x.to);
