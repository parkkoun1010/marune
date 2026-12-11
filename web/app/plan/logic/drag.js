// Today's 일 and 주 edited in place, as iOS's CalendarGridDrag, CalendarGridEditor and ScheduleBlockTimeChange with
// overlapRule .allow (CA-11): where a long press, a drag, or a handle puts a block, what a drop writes, and the words
// the calendar says about it. Times are stamps; a point is { date, minute } under the finger.

import { newId, recordId } from '../../../core/model.js';
import { movePlan, preflight } from '../../../core/manual-plan.js';
import { DAY, DAY_NAMES, addDays, daysBetween, mondayOf, monthDay, parseStamp, stamp, weekMinute } from '../../../core/time.js';
import { deleteEvent, findPlan, moveEvent } from '../../../core/week.js';

/** iOS's PlacementGrid.unitMinutes: a drag moves in quarter hours, and a block keeps at least one. */
const STEP = 15;

const snapped = (minute) => Math.round(minute / STEP) * STEP;

/** The first quarter hour at or after `now`. */
function roundedUp(now) {
  const { date, minute } = parseStamp(now);
  return stamp(date, Math.ceil(minute / STEP) * STEP);
}

/** `interval`, or on today from the first quarter hour after now when it would start before that; null before today. */
function notBefore(now, interval, length) {
  const earliest = roundedUp(now);
  if (interval.start >= earliest) return interval;
  if (interval.start.slice(0, 10) !== earliest.slice(0, 10)) return null;
  const { date, minute } = parseStamp(earliest);
  return { start: earliest, end: stamp(date, minute + length) };
}

/**
 * The time of `original` ({ start, end }) with the finger moved from `grab` to `point`, as iOS's CalendarGridDrag:
 * 'whole' keeps its length and moves to the day under the finger, starting up to 23:45, never before the first quarter
 * hour after now, and nowhere (null) on a day before today; 'start' and 'end' move one end, leaving at least a quarter
 * hour, the start not before its day or now, the end up to midnight of the day it starts (or where it already ends).
 * `withinDay` keeps a whole move inside its day, as the web stores a plan.
 */
export function dragInterval(part, original, grab, point, now, { withinDay = false } = {}) {
  const base = original.start.slice(0, 10);
  const at = (value) => weekMinute(base, value);
  const moved = point.minute - grab.minute;
  if (part === 'whole') {
    const length = at(original.end) - at(original.start);
    const latest = withinDay ? Math.min(DAY - STEP, DAY - length) : DAY - STEP;
    const minute = Math.min(Math.max(snapped(at(original.start) + moved), 0), latest);
    const date = addDays(base, daysBetween(grab.date, point.date));
    const out = notBefore(now, { start: stamp(date, minute), end: stamp(date, minute + length) }, length);
    return out && withinDay && weekMinute(out.start.slice(0, 10), out.end) > DAY ? null : out;
  }
  if (part === 'start') {
    const earliest = Math.max(0, Math.min(at(roundedUp(now)), at(original.start)));
    const start = Math.min(Math.max(snapped(at(original.start) + moved), earliest), at(original.end) - STEP);
    return { start: stamp(base, start), end: original.end };
  }
  const end = Math.min(Math.max(snapped(at(original.end) + moved), at(original.start) + STEP), Math.max(DAY, at(original.end)));
  return { start: original.start, end: stamp(base, end) };
}

/** The hour a long press on empty time holds for a new 일정, from the quarter hour under the finger; null before today. */
export function newInterval(point, now) {
  const minute = Math.min(Math.max(Math.trunc(point.minute / STEP) * STEP, 0), DAY - STEP);
  return notBefore(now, { start: stamp(point.date, minute), end: stamp(point.date, minute + 60) }, 60);
}

/** The time the block `ref` is stored at, or null once it is gone or no longer planned: what a lifted block stands for. */
export function blockTimes(data, ref) {
  if (ref.kind === 'event') {
    const event = data.events.find((e) => e.id === ref.id);
    return event ? { start: event.start, end: event.end } : null;
  }
  const found = findPlan(data, ref.id);
  if (found?.plan.state !== 'planned') return null;
  const date = addDays(found.doc.week, found.plan.day);
  return { start: stamp(date, found.plan.start), end: stamp(date, found.plan.end) };
}

/** Why a long press does not lift `block` (a timeline block, plan/logic/timeline.js), or null when it does. */
export function liftRefusal(block, now) {
  if (stamp(block.date, block.start) <= now) return '이미 시작한 일정은 옮길 수 없어요.';
  return block.movable ? null : '이 일정은 옮길 수 없어요.';
}

/**
 * What dropping the block `ref` ({ kind 'event'|'plan', id }) at `times` writes, as iOS's time change with .allow:
 * other 일정 and plans under it neither refuse nor ask, and none is pushed out or given back (T48–T50); a fixed 보호
 * 일정 under it asks once ({ review }, answered as `shown`); a 유동 보호 일정 left short, a time before now, a block
 * that started or has a record, and a 할 일's deadline refuse ({ refusal }). Saved: { patch, id }, a plan pinned where
 * it is put, with a new id in another week.
 */
export function dropBlock(data, ref, times, now, shown = null) {
  if (ref.kind === 'plan') {
    const out = movePlan(data, ref.id, times, now, shown, { allow: true });
    return out.patch ? { patch: out.patch, id: out.plan.id } : out;
  }
  const event = data.events.find((e) => e.id === ref.id);
  if (!event) return { refusal: '시간을 바꾸지 못했어요. 다시 시도해 주세요.' };
  if (times.start < now) return { refusal: '지금보다 이른 시간으로는 옮길 수 없어요.' };
  if (event.start <= now || data.records.some((r) => r.id === recordId({ kind: 'event', id: event.id }))) {
    return { refusal: '이 일정은 지금 시간을 바꿀 수 없어요.' };
  }
  const check = preflight(data, times, now, { skip: event.id, allow: true });
  if (check.refusal) return { refusal: '그 시간으로 옮기면 보호 일정을 지킬 시간이 모자라요.' };
  const review = check.life.length ? check : null;
  if (!shown && review) return { review };
  if (shown && JSON.stringify(review) !== JSON.stringify(shown)) return { refusal: '그사이 일정이 바뀌었어요. 상세를 다시 열어 주세요.' };
  return { patch: moveEvent(data, { ...event, ...times }, now).patch, id: event.id };
}

const dateTitle = (date) => `${monthDay(date)} ${DAY_NAMES[daysBetween(mondayOf(date), date)]}`;

/** iOS's notice after a drop: '{name}, HH:mm–HH:mm', with the date before the times when it moved to another day. */
export function noticeText(title, times, before) {
  const date = times.start.slice(0, 10);
  return `${title}, ${date === before.start.slice(0, 10) ? '' : `${dateTitle(date)} `}${times.start.slice(11)}–${times.end.slice(11)}`;
}

/**
 * The menu of a block let go where it was lifted: 복제 for what is drawn as an 일정 (iOS's own 일정 and 할 일 placed
 * by hand), and 삭제 for it or 계획 취소 for a plan, with the question that comes first.
 */
export function blockMenu(block) {
  const own = block.kind === 'fixedEvent';
  return { duplicate: own, cancel: own ? '삭제' : '계획 취소', question: own ? `${block.title} 일정을 지울까요?` : `${block.title} 계획을 취소할까요?` };
}

/** 복제: the same 일정, or a second block of the user's for the same 할 일, at the same time. { patch, ref } or null. */
export function duplicateBlock(data, ref) {
  if (ref.kind === 'event') {
    const event = data.events.find((e) => e.id === ref.id);
    if (!event) return null;
    const copy = { ...event, id: newId('e') };
    return { patch: { put: { events: [copy] } }, ref: { kind: 'event', id: copy.id } };
  }
  const found = findPlan(data, ref.id);
  if (!found || found.plan.state !== 'planned') return null;
  const copy = { ...found.plan, id: `${found.doc.week}:${newId('p')}`, source: 'user', slot: null, by: null, pinned: true };
  return { patch: { put: { weeks: [{ ...found.doc, plans: [...found.doc.plans, copy] }] } }, ref: { kind: 'plan', id: copy.id } };
}

/** 삭제 or 계획 취소 from the menu, as 일정 상세 writes them: { patch, undo, summary }, or null when it is gone. */
export function cancelBlock(data, ref, now) {
  if (ref.kind === 'event') {
    if (!data.events.some((e) => e.id === ref.id)) return null;
    const out = deleteEvent(data, ref.id, now);
    return { patch: out.patch, undo: '일정 삭제', summary: `일정 삭제 완료${out.restored.length ? `, 계획 ${out.restored.length}개 복원` : ''}` };
  }
  const found = findPlan(data, ref.id);
  if (!found || found.plan.state !== 'planned') return null;
  const plans = found.doc.plans.map((p) => (p.id === ref.id ? { ...p, state: 'cancelled' } : p));
  return { patch: { put: { weeks: [{ ...found.doc, plans }] } }, undo: '계획 취소', summary: '계획 1개 취소' };
}
