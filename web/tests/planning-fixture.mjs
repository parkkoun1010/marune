// Stored-model documents for the planning engine tests (core/model.js shapes), on a fixed clock:
// Wednesday 2026-12-09 10:00, in the week of Monday 2026-12-07.

export const NOW = new Date(2026, 11, 9, 10, 0, 0);
export const MONDAY = '2026-12-07';
const AT = '2026-12-01T00:00:00.000Z';

export function emptyData() {
  return {
    categories: [{ key: 'c1', name: '일', color: null, parent: null, archived: false, order: 0, createdAt: AT }],
    routines: [], projects: [], tasks: [], life: [], slots: [], events: [], memos: [], records: [], weeks: [], changelog: [],
  };
}

/** `now` moved by minutes. */
export const later = (minutes, from = NOW) => new Date(from.getTime() + minutes * 60000);

export function task(id, over = {}) {
  return { id, title: id, notes: '', project: null, category: 'c1', status: 'todo', critical: false, estimate: null, due: null,
    doneAt: null, order: 0, ...over };
}

export function routine(key, over = {}) {
  return { key, title: key, notes: '', category: 'c1', project: null, level: 'maintain', minutes: 60, weeklyTarget: 3,
    minimumCount: null, availability: { kind: 'anytime', byDay: {} }, archived: false, order: 0, createdAt: AT, ...over };
}

export function project(key, over = {}) {
  return { key, title: key, notes: '', category: 'c1', status: 'focus', due: null,
    availability: { kind: 'anytime', byDay: {} }, archived: false, order: 0, createdAt: AT, ...over };
}

/** A 보호 일정 on weekdays `days` (0 = Monday), minutes of the day. */
export function life(id, days, start, end, over = {}) {
  return { id, title: id, days, start, end, need: null, from: null, to: null, travelBefore: 0, travelAfter: 0, category: null,
    project: null, ...over };
}

const pad = (n) => String(n).padStart(2, '0');
export const stampOf = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;

export function event(id, start, end, over = {}) {
  return { id, title: id, start: stampOf(start), end: stampOf(end), category: null, project: null, location: '', notes: '', ...over };
}

/** A plan of this week from Dates (same day). */
export function planOf(id, item, start, end, over = {}) {
  const day = (start.getDay() + 6) % 7;
  return { id: `${MONDAY}:${id}`, item, day, start: start.getHours() * 60 + start.getMinutes(),
    end: end.getHours() * 60 + end.getMinutes() || 1440, source: 'balance', slot: null, task: null, state: 'planned', by: null,
    pinned: false, ...over };
}

export function weekDoc(plans, week = MONDAY) {
  return { week, usual: { slots: [] }, plans, stampedAt: AT };
}

export function record(plan, status, minutes, over = {}) {
  const date = `2026-12-${pad(7 + plan.day)}`;
  return { id: `rec:block:${plan.id}`, ref: { kind: 'block', id: plan.id }, date, status, minutes, task: plan.task ?? null,
    title: plan.item, category: 'c1', item: plan.item, start: `${date}T${pad(plan.start / 60 | 0)}:${pad(plan.start % 60)}`,
    end: `${date}T${pad(plan.end / 60 | 0)}:${pad(plan.end % 60)}`, at: AT, ...over };
}

/** Minutes since local midnight of a Date. */
export const clockOf = (d) => d.getHours() * 60 + d.getMinutes();
