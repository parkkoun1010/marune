// Putting a 할 일 or 루틴 at a time by hand and moving a plan, as iOS: what + 일정 › 기존 항목 offers
// (DirectAddExistingItems), and what a time put in by hand meets (DirectScheduleConflictValidator.preflight) in 기존 항목
// (A43–A46) and in 일정 상세's new time for an 일정 or a plan (D12, D23–D25). A plan dragged on Today's calendar moves
// as 일정 상세 moves it, with iOS's .allow (app/plan/logic/drag.js).

import { itemOf, newId, recordId, topCategory } from './model.js';
import { DAY, addDays, dayKey, daysBetween, mondayOf, parseStamp, stamp, weekMinute } from './time.js';
import { findPlan, inForce, lifeUnder, stampWeek } from './week.js';

const topOf = (data, key) => data.categories.find((c) => c.key === topCategory(data, key)) ?? null;
const byOrder = (a, b) => (a.order ?? 0) - (b.order ?? 0);

/**
 * + 일정 › 기존 항목's list, as iOS's: 할 일 still to do (not done, not on hold) whose 카테고리 is active, alone or in a
 * project neither archived nor done; then every 루틴 not archived whose 카테고리 is active, resting ones too. Each list
 * in its order, with the line iOS writes under the name ('프로젝트 · 이름', '할 일', '루틴 · 카테고리') and the 카테고리's
 * name, which a 루틴 with none leaves empty after the dot, as iOS does.
 */
export function scheduleChoices(data) {
  const tasks = data.tasks.filter((t) => {
    const project = t.project ? data.projects.find((p) => p.key === t.project) : null;
    return (t.status === 'todo' || t.status === 'doing') && !topOf(data, project?.category ?? t.category)?.archived
      && (!project || (!project.archived && project.status !== 'done'));
  }).sort(byOrder).map((t) => {
    const project = t.project ? data.projects.find((p) => p.key === t.project) : null;
    return { key: t.id, title: t.title, kind: 'task', note: project ? `프로젝트 · ${project.title}` : '할 일',
      category: topOf(data, project?.category ?? t.category)?.name ?? null };
  });
  const routines = data.routines.filter((r) => !r.archived && !topOf(data, r.category)?.archived).sort(byOrder).map((r) => {
    const category = topOf(data, r.category)?.name ?? null;
    return { key: r.key, title: r.title, kind: 'routine', note: `루틴 · ${category ?? ''}`, category };
  });
  return [...tasks, ...routines];
}

export function planCanMove(data, doc, plan, now) {
  return plan.state === 'planned' && stamp(dayKey(doc.week, plan.day), plan.start) > now
    && !data.records.some((record) => record.id === recordId({ kind: 'block', id: plan.id }));
}

/**
 * The write of a plan put at `day`, `start`–`end` of `doc`: `found` ({ doc, plan }) moves there, pinned, as iOS pins a
 * plan the user moved; in another week it becomes the user's block there and is cancelled where it was. With no
 * `found`, a new block of the user's for `key`.
 */
function putPlan(found, doc, key, isTask, day, start, end) {
  const sameWeek = found?.doc.week === doc.week;
  const plan = sameWeek ? { ...found.plan, day, start, end, pinned: true } : {
    id: `${doc.week}:${newId('p')}`, item: key, day, start, end, source: 'user', slot: null,
    task: isTask ? key : null, state: 'planned', by: null, pinned: true,
  };
  const weeks = [{ ...doc, plans: sameWeek ? doc.plans.map((p) => (p.id === plan.id ? plan : p)) : [...doc.plans, plan] }];
  if (found && !sameWeek) weeks.push({ ...found.doc, plans: found.doc.plans.map((p) =>
    (p.id === found.plan.id ? { ...p, state: 'cancelled', pinned: true } : p)) });
  return { patch: { put: { weeks } }, plan };
}

// ---- what a time put in by hand meets (DirectScheduleConflictValidator.preflight)

/**
 * Every planned block as iOS's ResourceModelBuilder reads it: each 일정, and each planned plan of the stored weeks, with
 * `docs` read in place of the week each stands for. Only a plan Marune made that the user has not moved or placed and
 * that has not started may be adjusted (systemMovable); a record alone does not hold a plan, as iOS reads only a
 * session in progress, which the web has none of.
 */
function standing(data, docs, now) {
  const weeks = [...data.weeks.filter((w) => !docs.some((d) => d.week === w.week)), ...docs];
  const out = data.events.map((e) => ({ id: e.id, item: null, from: e.start, to: e.end, movable: false }));
  for (const doc of weeks) {
    for (const p of doc.plans) {
      if (p.state !== 'planned') continue;
      const date = dayKey(doc.week, p.day);
      const from = stamp(date, p.start);
      out.push({ id: p.id, item: p.item, from, to: stamp(date, p.end), movable: p.source !== 'user' && !p.pinned && from >= now });
    }
  }
  return out;
}

/** The longest stretch of `window` ([from, to] minutes) that none of `taken` covers. */
function longestFree({ from, to }, taken) {
  let cursor = from, longest = 0;
  const parts = taken.map(([a, z]) => [Math.max(a, from), Math.min(z, to)]).filter(([a, z]) => a < z).sort((x, y) => x[0] - y[0]);
  for (const [a, z] of parts) {
    if (cursor < a) longest = Math.max(longest, a - cursor);
    cursor = Math.max(cursor, z);
  }
  return Math.max(longest, to - cursor);
}

/**
 * Whether `times` leaves a 유동 보호 일정 it overlaps without its need in one free stretch, as iOS's
 * FlexibleProtectedCapacityEvaluator: in each such window the fixed 보호 일정 with their travel, every planned block in
 * `blocks`, and the new time are taken, and the longest stretch left must hold the need (at most the window's length).
 */
function leavesShort(data, { start, end }, blocks) {
  const base = start.slice(0, 10), last = addDays(end.slice(0, 10), 1);
  const at = (value) => weekMinute(base, value);
  const a = at(start), z = at(end);
  const lo = `${addDays(base, -3)}T00:00`, hi = `${addDays(last, 2)}T00:00`;
  const taken = [[a, z], ...blocks.filter((b) => b.from < hi && lo < b.to).map((b) => [at(b.from), at(b.to)])];
  const windows = [];
  for (let date = addDays(base, -2); date <= last; date = addDays(date, 1)) {
    const weekday = daysBetween(mondayOf(date), date);
    const offset = daysBetween(base, date) * DAY;
    for (const f of data.life) {
      if (!f.days.includes(weekday) || !inForce(f, date)) continue;
      if (f.need != null) windows.push({ from: offset + f.start, to: offset + f.end, need: Math.min(f.need, f.end - f.start) });
      else taken.push([offset + f.start - (f.travelBefore ?? 0), offset + f.end + (f.travelAfter ?? 0)]);
    }
  }
  return windows.some((w) => w.from < z && a < w.to && longestFree(w, taken) < w.need);
}

/**
 * What a time put in by hand meets, as iOS's preflight with .ask: { refusal: 'exact' } over a block that stands (an
 * 일정, a plan the user moved or placed, one that started), { refusal: 'flexible' } when a 유동 보호 일정 is left
 * short; otherwise { plans, life }: the plans Marune may adjust under it, { id, title } by time, and the fixed 보호 일정
 * under it as lifeUnder lines, which the caller asks about. `skip` is the block being moved; `docs` read weeks not
 * stamped yet as they would be written; `allow` is iOS's .allow (+ 일정 over the usual week), which leaves the blocks
 * under it to the caller and checks only the 유동 보호 일정.
 */
export function preflight(data, times, now, { skip = null, docs = [], allow = false } = {}) {
  const blocks = standing(data, docs, now).filter((b) => b.id !== skip);
  const under = allow ? [] : blocks.filter((b) => b.from < times.end && times.start < b.to);
  if (under.some((b) => !b.movable)) return { refusal: 'exact' };
  if (leavesShort(data, times, blocks)) return { refusal: 'flexible' };
  const plans = under.sort((x, y) => (x.from < y.from ? -1 : x.from > y.from ? 1 : x.id < y.id ? -1 : 1))
    .map((b) => ({ id: b.id, title: itemOf(data, b.item)?.item.title ?? '조정 가능한 계획' }));
  return { plans, life: lifeUnder(data, times) };
}

/** When a 할 일's block must end by: its deadline or its project's, the earlier; a date is the end of its day. */
function deadlineOf(data, key) {
  const task = data.tasks.find((t) => t.id === key);
  if (!task) return null;
  const project = task.project ? data.projects.find((p) => p.key === task.project) : null;
  return [task.due, project?.due].filter(Boolean).map((d) => (d.length === 10 ? stamp(d, DAY) : d)).sort()[0] ?? null;
}

const MOVE = {
  exact: '그 시간에는 이미 정해진 일정이 있어요. 다른 시간을 골라 주세요.', flexible: '그 시간으로 옮기면 보호 일정을 지킬 시간이 모자라요.',
  stale: '그사이 일정이 바뀌었어요. 상세를 다시 열어 주세요.', deadline: '마감 뒤로는 옮길 수 없어요.',
};
const ADD = {
  exact: '이미 정해진 일정과 겹쳐요. 시간을 바꿔 주세요.', flexible: '이 시간에는 생활에 필요한 여유가 부족해져요. 다른 시간을 골라 주세요.',
  stale: '일정이 바뀌었어요. 겹침을 다시 확인해 주세요.', deadline: '마감 뒤로는 넣을 수 없어요.',
};

/**
 * A block of `key` put at `times` ({ start, end } stamps), moved (`found`) or new, as iOS's time change and 기존 항목
 * submit and confirm it: a refusal in `words`; { review } first over plans Marune made or fixed 보호 일정; and with the
 * review the user answered (`shown`) the write, unless what stands there changed since. The deadline is checked at the
 * write, as iOS checks it. A plan ends by its day's end, so an end past midnight is refused. `allow` is preflight's.
 */
function putAt(data, found, key, times, now, shown, words, allow = false) {
  const date = times.start.slice(0, 10), start = parseStamp(times.start).minute, end = weekMinute(date, times.end);
  if (end > DAY) return { refusal: '같은 날 종료 시간을 시작보다 늦게 정해 주세요.' };
  const week = mondayOf(date);
  const doc = data.weeks.find((w) => w.week === week) ?? stampWeek(data, week);
  const check = preflight(data, times, now, { skip: found?.plan.id ?? null, docs: [doc], allow });
  if (check.refusal) return { refusal: words[check.refusal] };
  const review = check.plans.length || check.life.length ? check : null;
  if (!shown && review) return { review };
  if (shown && JSON.stringify(review) !== JSON.stringify(shown)) return { refusal: words.stale };
  const deadline = deadlineOf(data, key);
  if (deadline && times.end > deadline) return { refusal: words.deadline };
  const isTask = data.tasks.some((t) => t.id === key);
  return { ...putPlan(found, doc, key, isTask, daysBetween(week, date), start, end), needsAdjustment: Boolean(review?.plans.length) };
}

/**
 * A plan's new time from its 일정 상세 (D23–D25, T52), as iOS's ScheduleBlockTimeChange: refused before now and for a
 * plan that started, has a record, or is not planned; then as putAt. Saved, it is pinned where it is put, any length,
 * and the plans under it stay. `allow`, as a drag on the calendar moves it (T50), leaves the blocks under it alone.
 */
export function movePlan(data, id, times, now, shown = null, { allow = false } = {}) {
  if (times.start < now) return { refusal: '지금보다 이른 시간으로는 옮길 수 없어요.' };
  const found = findPlan(data, id);
  if (!found || !planCanMove(data, found.doc, found.plan, now)) return { refusal: '이 일정은 지금 시간을 바꿀 수 없어요.' };
  return putAt(data, found, found.plan.item, times, now, shown, MOVE, allow);
}

/**
 * + 일정 › 기존 항목 (A44–A46): the 할 일 or 루틴 `item` put at `start`–`end` as the user's own block, any length and past
 * times too, as iOS's submitDirectWorkItemSchedule and submitDirectRoutineSchedule; then as putAt. Saved,
 * needsAdjustment says it stands over plans to move (iOS's 겹치는 계획이 있어요).
 */
export function addPlan(data, { item, start, end }, now, shown = null) {
  if (!scheduleChoices(data).some((c) => c.key === item)) return { refusal: '추가하지 못했어요. 필수 정보를 확인하고 다시 시도해 주세요.' };
  return putAt(data, null, item, { start, end }, now, shown, ADD);
}
