// Today's overlap regions (T12), as iOS's MaruneTodayFlowEntry: the runs of rows whose times overlap, the time two or
// more of a run share ("겹친 시간 N"), and whether a run holds a plan Plan can move off what it overlaps ("옮길 계획
// 보기"). Rows are Today's (app/reflect/logic/today.js dayModel), in start order. Pure.
//
// Web difference: a plan is user-locked when the user put it (source 'user') or pinned it, as the engine reads it.

import { findPlan } from '../../../core/week.js';

const minutesBetween = (a, b) => Math.round((Date.parse(b) - Date.parse(a)) / 60000);

/** The runs of two or more rows whose times overlap, as { start, end } index ranges; one that starts once all before it have ended begins a new run. */
export function overlapRuns(rows) {
  const runs = [];
  let runStart = 0;
  let latestEnd = null;
  rows.forEach((row, index) => {
    if (latestEnd != null && row.start < latestEnd) {
      if (row.end > latestEnd) latestEnd = row.end;
      return;
    }
    if (index - runStart > 1) runs.push({ start: runStart, end: index });
    runStart = index;
    latestEnd = row.end;
  });
  if (rows.length - runStart > 1) runs.push({ start: runStart, end: rows.length });
  return runs;
}

/** The minutes of a run when two or more of its rows happen at once; two that only meet share nothing. */
export function sharedMinutes(rows, run) {
  const edges = [];
  for (let i = run.start; i < run.end; i++) edges.push([rows[i].start, 1], [rows[i].end, -1]);
  // An end before a start at the same time.
  edges.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1] - b[1]));
  let open = 0;
  let shared = 0;
  let last = null;
  for (const [time, step] of edges) {
    if (open >= 2 && last) shared += minutesBetween(last, time);
    open += step;
    last = time;
  }
  return shared;
}

/** A plan of Marune's that Plan may move: one that has not begun and that the user did not put or pin. */
function movable(data, row, nowStamp) {
  if (row.type !== 'plan' || row.start < nowStamp) return false;
  const plan = findPlan(data, row.id)?.plan;
  return Boolean(plan) && plan.source !== 'user' && !plan.pinned;
}

/** Whether a run holds a plan Plan can move off another row it overlaps; every row Today lists blocks planning. */
export function offersMove(data, rows, run, nowStamp) {
  const inRun = rows.slice(run.start, run.end);
  return inRun.some((plan) => movable(data, plan, nowStamp)
    && inRun.some((other) => other !== plan && plan.start < other.end && other.start < plan.end));
}
