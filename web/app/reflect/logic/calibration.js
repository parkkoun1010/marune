// 예상 시간 고치기 (RF-03), on the iOS app's rules (DurationCalibrationPolicy, ReviewSnapshotBuilder.calibrationFacts,
// ScheduleStoreActor+Phase7FCalibration): every routine with a 한 회 시간 and every 할 일 with an 예상 시간, its 완료 of
// any time with minutes entered as samples, and the median suggested when three or more sit within max(15분, a quarter of the median) of
// it and the current value does not. A 할 일 done in pieces is one sample, their minutes summed (박건, 2026-11-26).

import { itemOf, topCategory } from '../../../core/model.js';

const compare = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const isOpen = (project) => !project.archived && (project.status === 'focus' || project.status === 'maintain');

/** Median of whole minutes; for an even count the lower middle plus half the gap, rounded down. */
export function median(values) {
  const v = [...values].sort((a, b) => a - b);
  const mid = Math.floor(v.length / 2);
  return v.length % 2 ? v[mid] : v[mid - 1] + Math.floor((v[mid] - v[mid - 1]) / 2);
}

/**
 * What the samples say about `current` minutes: { status, median, suggested }. status is 'suggest', 'more' (fewer
 * than three), 'uneven' (one is outside the band), 'same' (the median is the current value), or 'locked': the item
 * cannot change now, or, as iOS, the current value sits inside the band without being the median.
 */
export function evaluate(current, samples, eligible = true) {
  if (samples.length < 3) return { status: 'more', median: null, suggested: null };
  const mid = median(samples);
  const band = Math.max(15, Math.floor(mid / 4));
  const even = samples.every((s) => Math.abs(s - mid) <= band);
  if (eligible && even && mid !== current && Math.abs(current - mid) > band) return { status: 'suggest', median: mid, suggested: mid };
  return { status: !even ? 'uneven' : mid === current ? 'same' : 'locked', median: mid, suggested: null };
}

/**
 * Whether an item may change now: a routine that is not archived or resting, in an open project if any; a 할 일 that
 * is 시작 전 or 진행 중, in an open project, or outside projects under a 카테고리 that is not archived.
 */
function eligible(data, kind, item) {
  const project = item.project ? data.projects.find((p) => p.key === item.project) ?? null : null;
  if (kind === 'routine') return !item.archived && item.level !== 'rest' && (!project || isOpen(project));
  if (item.status !== 'todo' && item.status !== 'doing') return false;
  if (item.project) return !!project && isOpen(project);
  const top = data.categories.find((c) => c.key === topCategory(data, item.category));
  return !!top && !top.archived;
}

/**
 * The samples of each routine and 할 일, by record: a 완료 with minutes entered, of a plan that is still stored. Today's
 * 완료 holds no minutes, as iOS's holds the plan's length by estimate, and is no sample.
 */
function samplesBySource(data) {
  const plans = new Map();
  for (const doc of data.weeks) for (const p of doc.plans) plans.set(p.id, p);
  const out = new Map();
  for (const r of [...data.records].sort((a, b) => compare(a.id, b.id))) {
    const p = r.status === 'done' && r.ref.kind === 'block' ? plans.get(r.ref.id) : null;
    if (!p) continue;
    const minutes = r.minutes;
    const found = itemOf(data, p.item);
    const key = found?.kind === 'routine' ? `routine|${p.item}` : p.task ? `task|${p.task}` : found?.kind === 'task' ? `task|${p.item}` : null;
    if (!key || !(minutes > 0)) continue;
    if (!out.has(key)) out.set(key, []);
    out.get(key).push({ id: r.id, minutes });
  }
  for (const [key, pieces] of out) {
    if (key.startsWith('task|') && pieces.length > 1) out.set(key, [{ id: pieces[0].id, minutes: pieces.reduce((a, s) => a + s.minutes, 0) }]);
  }
  return out;
}

/** The rows of 예상 시간 고치기: routines by key, then 할 일 by id. */
export function calibrations(data) {
  const samples = samplesBySource(data);
  const row = (key, kind, item, title, current) => {
    const values = (samples.get(key) ?? []).map((s) => s.minutes);
    return { key, kind, id: kind === 'routine' ? item.key : item.id, title, current, samples: values, ...evaluate(current, values, eligible(data, kind, item)) };
  };
  const rows = [...data.routines].filter((r) => r.minutes > 0).sort((a, b) => compare(a.key, b.key))
    .map((r) => row(`routine|${r.key}`, 'routine', r, r.title, r.minutes));
  const tasks = data.tasks.filter((t) => t.estimate > 0
    && (t.project ? data.projects.some((p) => p.key === t.project) : data.categories.some((c) => c.key === topCategory(data, t.category))));
  for (const t of tasks.sort((a, b) => compare(a.id, b.id))) rows.push(row(`task|${t.id}`, 'task', t, t.title, t.estimate));
  return rows;
}

/**
 * The patch that applies a suggestion to `source` ({ kind: 'routine'|'task', id }): only the routine's 한 회 시간 or the
 * 할 일's 예상 시간, as iOS (평소 시간표 stays). Null when the item is gone, cannot change now, or no longer has `current`.
 */
export function applyPatch(data, source, current, suggested) {
  const routine = source.kind === 'routine';
  const item = routine ? data.routines.find((r) => r.key === source.id) : data.tasks.find((t) => t.id === source.id);
  if (!item || !eligible(data, source.kind, item) || (routine ? item.minutes : item.estimate) !== current) return null;
  return {
    patch: { put: routine ? { routines: [{ ...item, minutes: suggested }] } : { tasks: [{ ...item, estimate: suggested }] } },
    summary: `${current}분 → ${suggested}분`,
  };
}
