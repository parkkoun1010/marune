// The example week (web/demo/preset.js) stamped for the week of Monday 2026-12-07, and small builders for records and
// 일정, shared by the reflect-*.test.mjs files.
import * as PRESET from '../demo/preset.js';
import { fromPreset, recordId } from '../core/model.js';
import { stamp } from '../core/time.js';
import { stampWeek } from '../core/week.js';

export const WEEK = '2026-12-07';
const AT = '2026-12-06T00:00:00.000Z';

/** A stamp in the example week: day 0 is Monday. */
export const at = (day, hhmm) => stamp(WEEK, day * 1440 + Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3)));

export function example() {
  const data = fromPreset(PRESET, WEEK, AT);
  data.weeks = [stampWeek(data, WEEK, AT)];
  return data;
}

/** The stamped plan of `item` on `day` at `hhmm`. */
export function plan(data, item, day, hhmm) {
  const start = Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3));
  const p = data.weeks[0].plans.find((x) => x.item === item && x.day === day && x.start === start);
  if (!p) throw new Error(`no plan ${item} ${day} ${hhmm}`);
  return p;
}

/** A record of a plan, as makeRecord writes one. */
export function recordOf(data, p, status, minutes = null) {
  const item = data.routines.find((r) => r.key === p.item) ?? data.projects.find((x) => x.key === p.item);
  const date = stamp(WEEK, p.day * 1440).slice(0, 10);
  return {
    id: recordId({ kind: 'block', id: p.id }), ref: { kind: 'block', id: p.id }, date, status, minutes, task: p.task,
    title: item.title, category: item.category, item: p.item, start: stamp(date, p.start), end: stamp(date, p.end), at: AT,
  };
}

export const event = (id, title, start, end, extra = {}) => ({ id, title, start, end, category: null, project: null, location: '', notes: '', ...extra });

/** `data` with a plan's state changed, as a write would leave it. */
export function withPlan(data, id, change) {
  return { ...data, weeks: data.weeks.map((w) => ({ ...w, plans: w.plans.map((p) => (p.id === id ? { ...p, ...change } : p)) })) };
}
