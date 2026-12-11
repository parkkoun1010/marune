// What 일정 상세 and + 일정 decide, as iOS's ScheduleBlockDetailView and its time editor (CA-02, CA-03) and
// DirectAddFlowView (A29–A42), apart from the screens so it can be tested: the editor's draft, the words they show, and
// what saving does. Times are stamps.

import { itemOf, recordId, topCategory } from '../../../core/model.js';
import { planCanMove, preflight } from '../../../core/manual-plan.js';
import { DAY, DAY_NAMES, addDays, dayKey, daysBetween, mondayOf, monthDay, parseStamp, stamp } from '../../../core/time.js';
import { findPlan, lifeUnder, moveEvent, saveEvent } from '../../../core/week.js';

/** The time editor's draft of `event`: its day, and its start and end as minutes of the day (iOS ScheduleBlockTimeDraft). */
export function timeDraft(event) {
  const start = parseStamp(event.start);
  return { day: start.date, start: start.minute, end: parseStamp(event.end).minute };
}

/** The draft with its start at `minute` and its end moved by as much, so the length stays (iOS moveStart). */
export function moveStart(draft, minute) {
  return { ...draft, start: minute, end: (draft.end + minute - draft.start + DAY) % DAY };
}

/**
 * The new times: from the start on the draft's day to its end, on the next day when the end is not after the start;
 * null while the draft has no day.
 */
export function draftTimes(draft) {
  if (!draft.day) return null;
  return { start: stamp(draft.day, draft.start), end: stamp(draft.day, draft.end > draft.start ? draft.end : draft.end + DAY) };
}

/** A minute of the day on ko_KR's 12-hour clock, as Swift prints it: 0:05 is '오전 12:05', 12:00 is '오후 12:00'. */
function twelveHour(minute) {
  const hour = Math.trunc(minute / 60);
  return `${hour < 12 ? '오전' : '오후'} ${hour % 12 || 12}:${String(minute % 60).padStart(2, '0')}`;
}

/** iOS's 바뀔 시간: '12월 9일 (수) 오전 10:00–오후 2:24', with '다음 날 ' before an end on the next day. */
export function changeText(times) {
  const start = parseStamp(times.start), end = parseStamp(times.end);
  const weekday = DAY_NAMES[daysBetween(mondayOf(start.date), start.date)][0];
  return `${monthDay(start.date)} (${weekday}) ${twelveHour(start.minute)}–${end.date === start.date ? '' : '다음 날 '}${twelveHour(end.minute)}`;
}

const fullDate = (date) => `${date.slice(0, 4)}년 ${monthDay(date)}`;

/** iOS's 날짜 row: '2026년 12월 9일', or the first and the last day with ' – ' between them. */
export function dateText(event) {
  const first = fullDate(event.start.slice(0, 10)), last = fullDate(event.end.slice(0, 10));
  return first === last ? first : `${first} – ${last}`;
}

/** Whether 날짜 and 계획 시간 take a pencil: the 일정 has not started and has no record (iOS ScheduleBlockTimeChangePolicy). */
export function canChangeTime(event, record, now) {
  return !record && event.start > now;
}

/**
 * What saving `times` for `event` does at `now`, as iOS's ScheduleBlockTimeChange: { refusal } before now, for an 일정
 * that started or has a record, over a block that stands (another 일정, a plan the user moved or placed, one that
 * started), or when a 유동 보호 일정 would be left short; { review } over plans Marune made or fixed 보호 일정, which the
 * detail asks about first (overlapText); and with the review the user answered (`shown`), the save, refused when what
 * stands there changed since. The save is the 일정 alone: the plans under it stay where they are (D12).
 */
export function timeChange(data, event, times, now, shown = null) {
  const out = moveEvent(data, { ...event, ...times }, now);
  if (out.error) return { refusal: '지금보다 이른 시간으로는 옮길 수 없어요.' };
  const record = data.records.find((r) => r.id === recordId({ kind: 'event', id: event.id }));
  if (!canChangeTime(event, record, now)) return { refusal: '이 일정은 지금 시간을 바꿀 수 없어요.' };
  const check = preflight(data, times, now, { skip: event.id });
  if (check.refusal) {
    return { refusal: check.refusal === 'exact' ? '그 시간에는 이미 정해진 일정이 있어요. 다른 시간을 골라 주세요.' : '그 시간으로 옮기면 보호 일정을 지킬 시간이 모자라요.' };
  }
  const review = check.plans.length || check.life.length ? check : null;
  if (!shown) return review ? { review } : out;
  return JSON.stringify(review) === JSON.stringify(shown) ? out : { refusal: '그사이 일정이 바뀌었어요. 상세를 다시 열어 주세요.' };
}

/** The question's text, as iOS's ScheduleBlockTimeChangeText.overlap: the 보호 일정 lines, then the plans'. */
export function overlapText({ plans, life }) {
  const lines = [];
  if (life.length) lines.push(`겹치는 보호 일정: ${life.join(', ')}`, '바꾸면 이 시간에는 이 일정이 먼저예요.');
  if (plans.length) lines.push(`겹치는 계획: ${plans.map((p) => p.title).join(', ')}`, '겹치는 계획은 계획 세우기에서 조정할 수 있어요.');
  return lines.join('\n');
}

/** An 일정's 카테고리 in its detail (D5): its project's, which it cannot change there, while the project exists. */
export function eventCategory(data, event) {
  const project = event.project ? data.projects.find((p) => p.key === event.project) : null;
  return project ? { category: topCategory(data, project.category), locked: true } : { category: event.category, locked: false };
}

/**
 * A plan's 일정 상세 as iOS's ScheduleBlockDetailView reads its block (D17–D22, D26): the kind word and icon; its top
 * 카테고리, `locked` when the 할 일 or 루틴 is in a project, or for a project's own block, which has no owner; the owner
 * a rename and a 카테고리 pick change; whether the pencil opens the time (canMove); whether 'Marune에게 다시 맡기기'
 * shows (pinnedAhead: a plan Marune made that the user moved, not started yet); and whether 계획 취소 shows (any planned
 * plan, since the web has no session in progress).
 */
export function planDetail(data, doc, plan, now) {
  const found = itemOf(data, plan.item);
  const start = stamp(dayKey(doc.week, plan.day), plan.start);
  const can = {
    canMove: planCanMove(data, doc, plan, now),
    pinnedAhead: Boolean(plan.pinned) && plan.source !== 'user' && plan.state === 'planned' && start > now,
    canCancel: plan.state === 'planned',
  };
  if (found?.kind === 'routine') {
    const { item } = found;
    return { kind: '루틴', icon: 'routine', category: topCategory(data, item.category), locked: item.project != null, owner: { kind: 'routine', key: item.key }, ...can };
  }
  if (found?.kind === 'task') {
    const { item } = found;
    const project = item.project ? data.projects.find((p) => p.key === item.project) : null;
    const [kind, icon] = plan.source === 'user' ? ['일정', 'pin'] : [project ? '프로젝트 할 일' : '할 일', 'checklist'];
    return { kind, icon, category: topCategory(data, project?.category ?? item.category), locked: Boolean(project), owner: { kind: 'task', key: item.id }, ...can };
  }
  return { kind: '프로젝트 할 일', icon: 'checklist', category: topCategory(data, found?.item.category ?? null), locked: true, owner: null, ...can };
}

/**
 * The record's rows under its state, as iOS writes the record: a tap 완료 is the plan's length and 100% of it (a
 * percentage record), 일부 and 완료 with minutes their minutes, and 못 함 none.
 */
export function recordRows(record, planMinutes) {
  if (record.status === 'missed') return [['실행 시간', runTime(0)]];
  if (record.status === 'done' && record.minutes == null) return [['실행 시간', runTime(planMinutes)], ['계획 대비', '100%']];
  return [['실행 시간', runTime(record.minutes)]];
}

/** iOS's 실행 시간: 'N분' under an hour, else 'H시간 M분'. */
export function runTime(minutes) {
  return minutes < 60 ? `${minutes}분` : `${Math.trunc(minutes / 60)}시간 ${minutes % 60}분`;
}

// ---- + 일정 (DirectAddFlowView, ScheduleStoreActor+UsualWeekPushOut.swift)

const planAt = ({ doc, plan }) => stamp(dayKey(doc.week, plan.day), plan.start);
const byTime = (a, b) => (planAt(a) < planAt(b) ? -1 : planAt(a) > planAt(b) ? 1 : a.plan.id < b.plan.id ? -1 : 1);

/** Whether a 할 일 put at a time with 기존 항목 stands under `event`: iOS reads one as an 일정 (isEvent). */
function placedTaskUnder(data, event) {
  return data.weeks.some((doc) => doc.plans.some((p) => {
    if (p.state !== 'planned' || p.source !== 'user' || p.task == null) return false;
    const date = dayKey(doc.week, p.day);
    return stamp(date, p.start) < event.end && event.start < stamp(date, p.end);
  }));
}

const OVERLAP = '이미 정해진 일정과 겹쳐요. 시간을 바꿔 주세요.';
const SHORT = '이 시간에는 생활에 필요한 여유가 부족해져요. 다른 시간을 골라 주세요.';

/**
 * What saving the new 일정 `event` at `now` meets. With a 보통 주 slot in any period (iOS's hasUsualWeek), as iOS's
 * submitDirectScheduleOverUsualWeek: { refusal } when it leaves a 유동 보호 일정 short (A42), or when another 일정 or
 * a 할 일 put there with 기존 항목 is under it (A29); else { life, pushOut, pinned }. life is lifeUnder's lines. The
 * plans under it that have not started and have no record split, by time: pushOut go in the same save without a
 * question, and pinned, the ones the user moved or placed by hand, are asked about first. A started or recorded plan
 * stays beside it. With none, as iOS's submitDirectScheduledWorkItem, the way 기존 항목 goes: preflight's refusal, or
 * { plans, life }, where the plans Marune may adjust under it are asked about and stay where they are.
 */
export function addReview(data, event, now) {
  if (!data.slots.length) {
    const check = preflight(data, event, now);
    return check.refusal ? { refusal: check.refusal === 'exact' ? OVERLAP : SHORT } : check;
  }
  if (preflight(data, event, now, { allow: true }).refusal) return { refusal: SHORT };
  const out = saveEvent(data, event, now);
  if (out.error || placedTaskUnder(data, event)) return { refusal: OVERLAP };
  const under = out.pushed.map((id) => findPlan(data, id)).sort(byTime);
  const ids = (pinned) => under.filter(({ plan }) => Boolean(plan.pinned) === pinned).map(({ plan }) => plan.id);
  return { life: lifeUnder(data, event), pushOut: ids(false), pinned: ids(true) };
}

/** Whether saving asks first: over a 보호 일정, or a plan the user moved or placed (any plan without a 보통 주). */
export const asks = (review) => review.life.length > 0 || (review.pinned ?? review.plans).length > 0;

/**
 * The save, as iOS's confirmDirectScheduleOverUsualWeek: { refusal } when it is refused now or what `shown` held has
 * changed since; else saveEvent's { patch, pushed, restored }, with the asked-about plans pushed out too when
 * `removesPinned` (빼기) and left beside it otherwise (그대로 두기). Without a 보통 주 the 일정 is saved alone, as
 * confirmDirectScheduledWorkItem, and needsAdjustment says it stands over plans to move (겹치는 계획이 있어요). A save
 * with no question comes here too, with the review it found.
 */
export function confirmAdd(data, event, shown, removesPinned, now) {
  const review = addReview(data, event, now);
  if (review.refusal) return review;
  if (JSON.stringify(review) !== JSON.stringify(shown)) return { refusal: '일정이 바뀌었어요. 겹침을 다시 확인해 주세요.' };
  if (review.plans) return { patch: { put: { events: [event] } }, pushed: [], restored: [], needsAdjustment: review.plans.length > 0 };
  return saveEvent(data, event, now, { keep: removesPinned ? [] : review.pinned });
}

/** The question's words, as iOS's scheduleConflictReview: its title, the asked-about plans by name, and the lines. */
export function reviewText(data, review) {
  if (review.plans) return itemReviewText(review);
  const { life, pushOut, pinned } = review;
  const notes = [];
  if (life.length) notes.push('확정하면 이 시간에는 새 일정이 먼저예요. 보호 일정은 그대로 두고, 계획도 이 시간을 비워 둬요.');
  if (pinned.length) notes.push('직접 옮긴 계획이에요. 빼면 이번 주 맞추기에서 다시 맞출 수 있어요.');
  if (pushOut.length) notes.push(`겹치는 ${pinned.length ? '다른 ' : ''}계획 ${pushOut.length}개는 이 일정으로 빠져요.`);
  return {
    title: pinned.length ? '겹치는 계획' : '보호 일정과 겹쳐요',
    plans: pinned.map((id) => itemOf(data, findPlan(data, id)?.plan.item)?.item.title ?? '계획'),
    notes,
  };
}

/**
 * + 일정 › 기존 항목's question (A45), as iOS's scheduleConflictReview without a usual week: the plans Marune may adjust
 * under it, listed and left where they are, and the fixed 보호 일정.
 */
export function itemReviewText({ plans, life }) {
  const notes = [];
  if (life.length) notes.push('확정하면 이 시간에는 새 일정이 먼저예요. 보호 일정은 그대로 두고, 계획도 이 시간을 비워 둬요.');
  if (plans.length) notes.push('지금은 새 일정만 확정해요. 겹치는 계획은 따로 옮길 수 있어요.');
  return { title: plans.length ? '겹치는 계획' : '보호 일정과 겹쳐요', plans: plans.map((p) => p.title), notes };
}

/**
 * + 일정's first time (A24), as iOS's DirectAddScheduleDraft: the time a calendar opened it on, for an hour; otherwise
 * today from the next whole hour (now itself on the hour), for an hour. `minute` is now's minute of the day with its
 * seconds as a fraction. An hour that ends at midnight ends at 00:00, which the form reads as the next day.
 */
export function firstTimes(today, minute, { date = null, start = null } = {}) {
  if (start != null) return { day: date ?? today, start, end: (start + 60) % DAY };
  const from = minute % 60 === 0 ? minute : (Math.trunc(minute / 60) + 1) * 60;
  return from >= DAY ? { day: addDays(today, 1), start: 0, end: 60 } : { day: today, start: from, end: (from + 60) % DAY };
}

/** iOS's line under 새 일정: '12월 9일 19:00–22:00', the start's date and the 24-hour times. */
export function scheduleLabel(event) {
  return `${monthDay(event.start.slice(0, 10))} ${event.start.slice(11)}–${event.end.slice(11)}`;
}
