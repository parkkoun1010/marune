// The 보통 주 by date, as iOS's UsualWeekSlot.swift and ScheduleStoreActor+UsualWeek.swift: a slot is in force from
// `from` through `to` (date keys; absent or null is no bound). A change from 이번 주부터 (today) or 다음 주부터 (next
// Monday) ends the row in force before that day on the day before and starts a new row, so the days before keep
// what they had; a row that starts on that day or later changes in place. Pure.

import { itemOf } from './model.js';
import { DAY, addDays, dayKey, mondayOf } from './time.js';

const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

/** Whether `slot` is in force on some day from `first` through `last`, date keys. */
export function inForce(slot, first, last = first) {
  return (slot.from ?? first) <= last && first <= (slot.to ?? last);
}

/** The slots in force on `date`, by start time. */
export function slotsOn(slots, date) {
  return slots.filter((s) => inForce(s, date)).sort((a, b) => a.start - b.start || cmp(a.id, b.id));
}

/** `week`'s 보통 주: each slot on the days of that week it is in force, without its dates. One in force on none is left out. */
export function weekSlots(slots, week) {
  const out = [];
  for (const { from, to, ...slot } of slots) {
    const days = slot.days.filter((d) => inForce({ from, to }, dayKey(week, d)));
    if (days.length) out.push({ ...slot, days });
  }
  return out;
}

/** The first day a change from 'thisWeek' or 'nextWeek' takes, and the day before it. */
export function changeStart(when, today) {
  const from = when === 'nextWeek' ? addDays(mondayOf(today), 7) : today;
  return { from, dayBefore: addDays(from, -1) };
}

/** Whether a change from 다음 주부터 can reach `slot`: a new one (null), or one still in force next Monday. */
export function inForceNextWeek(slot, today) {
  return slot?.to == null || slot.to >= changeStart('nextWeek', today).from;
}

function shapeKey(s) {
  const kind = s.free ? ['free', s.rest ?? 0] : s.buffer ? ['buffer']
    : ['item', s.item, Boolean(s.shortenable), s.travelBefore ?? 0, s.travelAfter ?? 0];
  return JSON.stringify([...kind, [...new Set(s.days)].sort((a, b) => a - b), s.start, s.end]);
}

/** Whether two slots hold the same and take the same time, whatever their dates. */
export const sameShape = (a, b) => shapeKey(a) === shapeKey(b);

/** Whether two slots take the same minute of a weekday on a day both are in force. */
export function slotsOverlap(a, b) {
  return (a.from ?? '') <= (b.to ?? '~') && (b.from ?? '') <= (a.to ?? '~')
    && a.days.some((d) => b.days.includes(d)) && a.start < b.end && b.start < a.end;
}

const openProject = (p) => !p.archived && p.status !== 'done';

/** Whether a slot may newly point to `key`: a routine not archived, a project neither archived nor done, a 할 일 not done in an open project. */
function takesNewSlots(data, key) {
  const found = itemOf(data, key);
  if (!found) return false;
  const { kind, item } = found;
  if (kind === 'routine') return !item.archived;
  if (kind === 'project') return openProject(item);
  const project = item.project == null ? null : data.projects.find((p) => p.key === item.project);
  return item.status !== 'done' && (project == null || openProject(project));
}

/**
 * What 항목 lists (UsualWeekChoices and the slot sheet's menu): the routines, projects, and 할 일 a slot may newly
 * point to, in iOS's order, and `current`, what the slot points to now, even when it may not. A 할 일 names its project.
 */
export function slotChoices(data, current = null) {
  const shown = (key) => key === current || takesNewSlots(data, key);
  const byOrder = (a, b) => (a.order ?? 0) - (b.order ?? 0) || cmp(String(a.createdAt ?? ''), String(b.createdAt ?? ''));
  const rank = { focus: 0, maintain: 1, hold: 2, done: 3 };
  const projectTitle = (key) => (key == null ? null : data.projects.find((p) => p.key === key)?.title ?? null);
  return {
    routines: [...data.routines].sort((a, b) => byOrder(a, b) || cmp(a.key, b.key)).filter((r) => shown(r.key))
      .map((r) => ({ key: r.key, title: r.title, kind: 'routine' })),
    projects: [...data.projects].sort((a, b) => Number(a.archived) - Number(b.archived) || (rank[a.status] ?? 4) - (rank[b.status] ?? 4)
      || byOrder(a, b) || cmp(a.key, b.key)).filter((p) => shown(p.key))
      .map((p) => ({ key: p.key, title: p.title, kind: 'project' })),
    tasks: [...data.tasks].sort((a, b) => cmp(projectTitle(a.project) ?? '', projectTitle(b.project) ?? '') || byOrder(a, b))
      .filter((t) => shown(t.id)).map((t) => ({ key: t.id, title: t.title, kind: 'task', project: projectTitle(t.project) })),
  };
}

/**
 * Saves `shape` ({ item, shortenable, travelBefore, travelAfter, days, start, end }, { free: true, rest, … }, or
 * { buffer: true, … }) as a new slot `id` (`replacing` null) or over the slot `replacing`, from `when` on.
 * { put, thisWeek }: the rows to write and whether this week changes; null when nothing changed; or { error }, as
 * iOS's UsualWeekSlotError: slotNotFound, endsBeforeTheChange, targetUnavailable, endsAfterMidnight, overlapsAnotherSlot.
 */
export function saveSlot(data, shape, { replacing = null, when, today, id }) {
  const current = replacing == null ? null : data.slots.find((s) => s.id === replacing);
  if (replacing != null && !current) return { error: 'slotNotFound' };
  if (current && sameShape(current, shape)) return null;
  const { from, dayBefore } = changeStart(when, today);
  const to = current?.to ?? null;
  if (to != null && to < from) return { error: 'endsBeforeTheChange' };
  // What the slot points to now stays offered; a new item must take new slots.
  if (shape.item != null && !(itemOf(data, shape.item) && (shape.item === current?.item || takesNewSlots(data, shape.item)))) {
    return { error: 'targetUnavailable' };
  }
  if (shape.end > DAY) return { error: 'endsAfterMidnight' };
  const kept = current && (current.from ?? '') >= from ? current : null;
  const slot = { id: kept?.id ?? id, ...shape, from, to };
  if (data.slots.some((s) => s.id !== current?.id && slotsOverlap(s, slot))) return { error: 'overlapsAnotherSlot' };
  return { put: kept || !current ? [slot] : [{ ...current, to: dayBefore }, slot], thisWeek: when === 'thisWeek' };
}

/** Takes the slot `id` out from `when` on: one in force before that day ends the day before; a later one is deleted. */
export function deleteSlot(data, id, { when, today }) {
  const current = data.slots.find((s) => s.id === id);
  if (!current) return { error: 'slotNotFound' };
  const { from, dayBefore } = changeStart(when, today);
  if (current.to != null && current.to < from) return { error: 'endsBeforeTheChange' };
  const ends = (current.from ?? '') < from;
  return { put: ends ? [{ ...current, to: dayBefore }] : [], remove: ends ? [] : [id], thisWeek: when === 'thisWeek' };
}
