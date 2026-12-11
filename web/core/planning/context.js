// The planning context of the iOS engine (PlanningContextBuilder.swift and what it calls): who wants time this week
// (commitments), the work that would give it to them, how long that work takes, and what time is free, all read
// from the stored model (core/model.js) on one minute axis. Pure: it reads `data` and writes nothing.
//
// Input  buildContext({ data, now: Date, horizon: { start, end } (axis minutes), values?, request? })
//   values   이번 주 values of the Plan list (P20, P21, P23), none stored by the engine:
//            { routines: { key: { level?, count?, minimum? } }, projects: { key: { level? } },
//              tasks: { id: { level?, remaining? (minutes), setAt? (ISO, when remaining was entered) } } }
//            level is 'required'|'focus'|'maintain'|'optional'|'rest' (반드시·집중·유지·여유·쉼).
//   request  시간 잡기 only, see core/planning/request.js.
// Output   { axis, now, horizon, week, commitments, items, estimates, resources, pressure, request, lifeArea, error }
//
// The axis counts minutes from the Monday 00:00 of the week holding `now` (core/time.js days, each 1440 minutes).
// Ids keep the Swift prefixes over web keys: 'routine:<key>', 'project:<key>', 'work-item:<task id>',
// 'project-step:<task id>', 'work-item-request:<task id>', 'routine-occurrence:<key>:<monday>:<n>'.
//
// Web differences: nothing is packed across midnight because a web plan lives inside one day (place.js); a plan the user
// placed (source 'user') or pinned is locked as an iOS direct add is; usual/deadline/balance plans are the engine's
// and may move. Categories carry no 목표 here, so a standalone task's own default level is 유지. The 꼭 쉬는 시간 at the
// end of a 자유 slot is protected time, which no plan is placed or moved into (buildResources); iOS u1 reads no 보통 주 slot.

import { DAY, dateKey, keyDate, addDays, daysBetween, mondayOf, parseStamp } from '../time.js';
import { recordedMinutes, stampWeek } from '../week.js';
import { iv, normalize, subtract, intersections, clip, overlaps, lengthOf, totalMinutes, eligibleFree, usableMinutes } from './geometry.js';

/** A PlanningLevel's (strength, role), or null for 쉼. */
export const PAIRS = { required: ['required', 'focus'], focus: ['intended', 'focus'], maintain: ['intended', 'maintain'],
  optional: ['optional', 'maintain'], rest: null };
const LEVELS = new Set(Object.keys(PAIRS));

// ---- the minute axis

export function axisOf(now) {
  const anchor = mondayOf(now);
  const ofKey = (key) => daysBetween(anchor, key) * DAY;
  const ofDate = (d) => ofKey(dateKey(d)) + d.getHours() * 60 + d.getMinutes() + d.getSeconds() / 60 + d.getMilliseconds() / 60000;
  const ofStamp = (value) => { const { date, minute } = parseStamp(value); return ofKey(date) + minute; };
  const dateAt = (m) => {
    const day = Math.floor(m / DAY);
    const d = keyDate(addDays(anchor, day));
    d.setHours(0, 0, 0, Math.round((m - day * DAY) * 60000));
    return d;
  };
  /** Where an interval sits in the stored model: { date, week, day (0 = Monday), start, end } of its day. */
  const placeOf = (i) => {
    const index = Math.floor(i.start / DAY);
    const date = addDays(anchor, index);
    return { date, week: mondayOf(date), day: ((index % 7) + 7) % 7, start: i.start - index * DAY, end: i.end - index * DAY };
  };
  const planInterval = (week, plan) => {
    const base = ofKey(week) + plan.day * DAY;
    return iv(base + plan.start, base + plan.end);
  };
  return { anchor, ofKey, ofDate, ofStamp, dateAt, placeOf, planInterval };
}

// ---- reading the stored model

const isRemaining = (t) => t.status === 'todo' || t.status === 'doing';
const inForce = (f, date) => (f.from == null || f.from <= date) && (f.to == null || date <= f.to);
const openProject = (p) => !!p && !p.archived && (p.status === 'focus' || p.status === 'maintain');

/**
 * Live plans of every week document, and of the weeks in the horizon that the 보통 주 has not stamped yet, read as
 * ensureWeek would stamp them, so a proposal never lands on them: [{ plan, week, interval }].
 */
function livePlans(data, axis, horizon) {
  const docs = [...(data.weeks ?? [])];
  for (let week = axis.anchor; data.slots?.length && axis.ofKey(week) < horizon.end; week = addDays(week, 7)) {
    if (!docs.some((d) => d.week === week)) docs.push(stampWeek(data, week));
  }
  const out = [];
  for (const doc of docs) {
    for (const plan of doc.plans ?? []) {
      if (plan.state === 'planned') out.push({ plan, week: doc.week, interval: axis.planInterval(doc.week, plan) });
    }
  }
  return out;
}

const routineOfPlan = (plan, routines) => (plan.task == null && routines.has(plan.item) ? plan.item : null);
const taskOfPlan = (plan, tasks) => plan.task ?? (tasks.has(plan.item) ? plan.item : null);

/** A task's own deadline and its project's, as one constraint (WorkGraphResolver.constraint). */
function deadlineConstraint(task, project, axis) {
  let own = { kind: 'none' };
  if (task.due) {
    own = task.due.length === 10 ? { kind: 'localDate', end: axis.ofKey(task.due) + DAY } : { kind: 'deadline', end: axis.ofStamp(task.due) };
  }
  if (!project?.due) return own;
  const p = axis.ofKey(project.due) + DAY;
  if (own.kind === 'none') return { kind: 'deadline', end: p };
  if (own.kind === 'deadline') return { kind: 'deadline', end: Math.min(own.end, p) };
  return p < own.end ? { kind: 'deadline', end: p } : own;
}

export const closureOf = (constraint) => (constraint.kind === 'none' ? Infinity : constraint.end);
export const isWindowBound = (item) => item.constraint.kind === 'window';
/** PlanningWorkItem.planningOrder: deadline, list order, id. */
export const planningOrder = (a, b) => closureOf(a.constraint) - closureOf(b.constraint) || a.listOrder - b.listOrder
  || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
export const byId = (a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);

// ---- levels of the week (WeeklyLevelResolver)

function clampMinimum(minimum, amount) {
  if (minimum == null || minimum <= 0 || amount == null || amount <= 0) return null;
  return Math.min(minimum, amount);
}

function projectLevel(p, week) {
  const stored = p.level === 'required' || p.level === 'optional' ? p.level : null;
  const def = openProject(p) ? stored ?? (p.status === 'focus' ? 'focus' : 'maintain') : 'rest';
  if (!week) return { level: def, defaultLevel: def, origin: 'default', week: null };
  return { level: LEVELS.has(week.level) ? week.level : def, defaultLevel: def, origin: 'thisWeek', week };
}

function routineLevel(r, projects, week) {
  const rests = r.level === 'rest' || (r.project != null && !openProject(projects.get(r.project)));
  // 반드시 and 여유 are stored as 집중 and 유지 with their `strength` (core/model.js).
  const def = rests ? 'rest' : r.strength === 'required' || r.strength === 'optional' ? r.strength : r.level;
  if (!week) {
    return { level: def, amount: r.weeklyTarget, minimum: clampMinimum(r.minimumCount, r.weeklyTarget), origin: 'default',
      defaultLevel: def, week: null };
  }
  // 쉼 this week is no occurrence this week, as the Plan list stores it.
  const amount = week.level === 'rest' ? 0 : week.count ?? r.weeklyTarget;
  const minimum = week.minimum != null ? week.minimum : week.count == null || week.level == null ? r.minimumCount : null;
  return { level: amount === 0 ? 'rest' : LEVELS.has(week.level) ? week.level : def, amount, minimum: clampMinimum(minimum, amount),
    origin: 'thisWeek', defaultLevel: def, week };
}

// ---- the context

export function buildContext({ data, now, horizon, values = {}, request = null }) {
  const axis = axisOf(now);
  const t = axis.ofDate(now);
  const week = iv(0, 7 * DAY);
  const routines = new Map(data.routines.filter((r) => !r.archived)
    .sort((a, b) => a.order - b.order || (a.key < b.key ? -1 : 1)).map((r) => [r.key, r]));
  const routineOrder = new Map([...routines.keys()].map((k, i) => [k, i]));
  const projects = new Map(data.projects.map((p) => [p.key, p]));
  const tasks = new Map(data.tasks.map((x) => [x.id, x]));
  const plans = livePlans(data, axis, horizon);
  const records = data.records ?? [];
  const ctx = { data, axis, now: t, nowDate: now, horizon, week, values, routines, routineOrder, projects, tasks, plans, records,
    error: null };

  // Work state of tasks (TaskWorkState).
  const taskRecords = (id) => records.filter((r) => r.task === id);
  ctx.isBegun = (task) => task.status === 'doing' || taskRecords(task.id).some((r) => r.status === 'partial' || r.status === 'done');
  ctx.placedMinutes = (id) => plans.filter((p) => taskOfPlan(p.plan, tasks) === id && p.interval.end > t)
    .reduce((n, p) => n + lengthOf(p.interval), 0);
  const recordedSince = (id, setAt) => taskRecords(id).filter((r) => !setAt || r.at > setAt).reduce((n, r) => n + recordedMinutes(r), 0);

  // Levels.
  const projectLevels = new Map();
  for (const p of projects.values()) {
    if (p.archived || p.status === 'done') continue;
    const value = values.projects?.[p.key];
    const level = projectLevel(p, value);
    // A project at 쉼 joins only when this week's value wakes it.
    if (!openProject(p) && !(value && LEVELS.has(value.level) && value.level !== 'rest')) continue;
    projectLevels.set(p.key, level);
  }
  const routineLevels = new Map([...routines.values()].map((r) => [r.key, routineLevel(r, projects, values.routines?.[r.key])]));
  const dueBefore = axis.ofKey(dateKey(now)) + 8 * DAY;
  const taskLevels = new Map();
  for (const task of tasks.values()) {
    if (!isRemaining(task)) continue;
    const project = task.project ? projects.get(task.project) : null;
    if (task.project && !projectLevels.has(task.project)) continue;
    const value = values.tasks?.[task.id];
    const def = task.project ? projectLevels.get(task.project).level : 'maintain';
    const rests = !!value && (value.remaining === 0 || value.level === 'rest');
    const picked = value && LEVELS.has(value.level) && value.level !== 'rest' ? value.level : null;
    const constraint = deadlineConstraint(task, project, axis);
    const deadline = constraint.kind === 'none' ? null : constraint.end;
    const begun = ctx.isBegun(task);
    const joins = !rests && !(deadline != null && deadline <= t) && !(task.project && def === 'rest')
      && (picked != null || begun || (deadline != null && deadline <= dueBefore));
    const remaining = value?.remaining > 0 ? Math.max(0, value.remaining - recordedSince(task.id, value.setAt)) : null;
    taskLevels.set(task.id, { level: joins ? picked ?? def : 'rest', defaultLevel: def, picked, value, remaining, begun,
      estimate: task.estimate > 0 ? task.estimate : null, constraint, project });
  }
  ctx.levels = { routines: routineLevels, projects: projectLevels, tasks: taskLevels };

  // Commitments (CommitmentResolver).
  const commitments = new Map();
  const add = (c) => commitments.set(c.id, c);
  for (const r of routines.values()) {
    const level = routineLevels.get(r.key);
    if (level.level === 'rest' && level.origin !== 'thisWeek') continue;
    const pair = (level.week && PAIRS[level.week.level]) || PAIRS[level.level === 'rest' ? level.defaultLevel : level.level];
    if (!pair) continue;
    const target = level.amount > 0 && level.minimum ? { unit: 'occurrences', minimum: level.minimum, desired: level.amount }
      : level.amount > 0 ? { unit: 'occurrences', minimum: null, desired: level.amount }
        : level.origin === 'thisWeek' ? { unit: 'occurrences', minimum: null, desired: 0 } : null;
    add({ id: `routine:${r.key}`, kind: 'routine', ref: r.key, title: r.title, strength: pair[0], role: pair[1], target,
      intentSource: level.origin === 'thisWeek' ? 'thisWeek' : 'default' });
  }
  const carrying = new Set();
  for (const [id, level] of taskLevels) {
    if (level.level === 'rest') continue;
    const task = tasks.get(id);
    const own = !task.project || level.level !== projectLevels.get(task.project).level;
    if (!own) { carrying.add(task.project); continue; }
    const amount = level.picked && level.value?.remaining > 0;
    const pair = PAIRS[level.picked ?? level.level];
    add({ id: `work-item:${id}`, kind: 'workItem', ref: id, title: task.title, strength: pair[0], role: pair[1],
      target: amount ? { unit: 'duration', minimum: null, desired: level.value.remaining } : null,
      intentSource: level.value ? 'thisWeek' : 'default' });
  }
  for (const key of carrying) {
    const level = projectLevels.get(key);
    const pair = PAIRS[(level.week && LEVELS.has(level.week.level) && level.week.level) || level.level];
    if (!pair) continue;
    add({ id: `project:${key}`, kind: 'project', ref: key, title: projects.get(key).title, strength: pair[0], role: pair[1],
      target: null, intentSource: level.week ? 'thisWeek' : 'default' });
  }
  const coverageEnd = Math.min(week.end, horizon.end);
  for (const c of commitments.values()) c.coverage = coverageOf(ctx, c, iv(week.start, coverageEnd));

  // The work (WorkGraphResolver) and its demand (DemandEstimator).
  const items = [];
  const estimates = new Map();
  const taskItem = (task, commitment, id) => {
    const level = taskLevels.get(task.id);
    const demand = level.remaining ?? (level.begun ? null : level.estimate);
    const placed = ctx.placedMinutes(task.id);
    if (demand == null ? placed > 0 : placed >= demand) return;
    const rest = demand == null ? 0 : demand - placed;
    const item = { id, kind: 'task', task: task.id, project: task.project, title: task.title, commitment,
      divisibility: { kind: rest >= 60 ? 'pieces' : 'atomic' }, constraint: level.constraint, listOrder: task.order };
    items.push(item);
    estimates.set(id, taskEstimate(ctx, task, level, demand, placed));
  };
  const projectTasks = [...taskLevels.keys()].map((id) => tasks.get(id)).filter((x) => x.project)
    .sort((a, b) => (a.project < b.project ? -1 : a.project > b.project ? 1 : 0) || a.order - b.order || (a.id < b.id ? -1 : 1));
  for (const task of projectTasks) {
    const own = commitments.get(`work-item:${task.id}`);
    const parent = commitments.get(`project:${task.project}`);
    const commitment = own ?? (parent && (parent.target || taskLevels.get(task.id).level !== 'rest') ? parent : null);
    if (commitment) taskItem(task, commitment.id, `project-step:${task.id}`);
  }
  for (const id of taskLevels.keys()) {
    const task = tasks.get(id);
    if (task.project) continue;
    const own = commitments.get(`work-item:${id}`);
    if (own) taskItem(task, own.id, `work-item:${id}`);
  }
  for (const c of [...commitments.values()].sort(byId)) {
    if (c.kind !== 'routine' || !c.target) continue;
    const remaining = Math.min(7, deficitOf(c, 'desired'));
    const window = iv(Math.max(week.start, horizon.start), Math.min(week.end, horizon.end));
    if (remaining <= 0 || window.start >= window.end) continue;
    const r = routines.get(c.ref);
    const estimate = routineEstimate(ctx, r);
    for (let n = 1; n <= remaining; n++) {
      const id = `routine-occurrence:${r.key}:${axis.anchor}:${n}`;
      items.push({ id, kind: 'routine', routine: r.key, ordinal: n, title: r.title, commitment: c.id, divisibility: { kind: 'atomic' },
        constraint: { kind: 'window', start: window.start, end: window.end }, listOrder: 0 });
      if (estimate) estimates.set(id, estimate);
      else estimates.set(id, { minutes: null, missing: 'routineDuration' });
    }
  }
  ctx.commitments = commitments;
  ctx.items = items.sort(byId);
  ctx.estimates = estimates;

  // Time (ResourceModelBuilder, CandidateTimeCapacityDeriver, RecurringTimePatternProjector).
  ctx.resources = buildResources(ctx);
  ctx.lifeArea = lifeAreaGate(ctx);
  fitRoutineDays(ctx);
  if (request) applyRequest(ctx, request);
  if (ctx.error) return ctx;
  weeklyTargetOverlay(ctx);
  ctx.pressure = evaluatePressure(ctx);
  return ctx;
}

// ---- coverage (CommitmentResolver.coverage)

function coverageOf(ctx, c, interval) {
  const { plans, records, routines, tasks, now } = ctx;
  if (!c.target) return { realized: 0, scheduled: 0 };
  const matchesPlan = (plan) => {
    if (c.kind === 'routine') return routineOfPlan(plan, routines) === c.ref;
    const task = taskOfPlan(plan, tasks);
    if (c.kind === 'project') return plan.item === c.ref || (task && tasks.get(task)?.project === c.ref);
    return task === c.ref;
  };
  const matchesRecord = (r) => {
    if (c.kind === 'routine') return r.item === c.ref && r.task == null;
    if (c.kind === 'project') return r.item === c.ref || (r.task && tasks.get(r.task)?.project === c.ref);
    return r.task === c.ref;
  };
  const inside = records.filter((r) => matchesRecord(r) && r.status !== 'missed').filter((r) => {
    const start = ctx.axis.ofStamp(r.start);
    return start >= interval.start && start < interval.end;
  });
  const done = new Set(inside.filter((r) => r.status === 'done').map((r) => r.ref.id));
  const blocks = plans.filter((p) => matchesPlan(p.plan) && !done.has(p.plan.id) && p.interval.end > now && overlaps(p.interval, interval));
  if (c.target.unit === 'occurrences') return { realized: done.size, scheduled: new Set(blocks.map((p) => p.plan.id)).size };
  return { realized: inside.reduce((n, r) => n + recordedMinutes(r), 0),
    scheduled: blocks.reduce((n, p) => n + lengthOf(clip(p.interval, interval)), 0) };
}

/** ResolvedCommitmentCoverage: how much of a target is still missing, or null without one. */
export function deficitOf(c, which) {
  const amount = which === 'minimum' ? c.target?.minimum : c.target?.desired;
  if (amount == null) return null;
  return Math.max(0, amount - (c.coverage.realized + c.coverage.scheduled));
}

// ---- demand (DemandEstimator, DurationCalibrationPolicy)

function calibrate(nominal, samples) {
  if (samples.length < 3) return { minutes: nominal, confidence: samples.length ? 'medium' : 'low' };
  const values = [...samples].sort((a, b) => a - b);
  const middle = values.length >> 1;
  const median = values.length % 2 ? values[middle] : values[middle - 1] + Math.trunc((values[middle] - values[middle - 1]) / 2);
  const tolerance = Math.max(15, Math.trunc(median / 4));
  return { minutes: median, confidence: values.every((v) => Math.abs(v - median) <= tolerance) ? 'high' : 'medium' };
}

const doneSamples = (records, match) => records.filter((r) => r.status === 'done' && match(r)).map(recordedMinutes).filter((m) => m > 0);

function taskEstimate(ctx, task, level, demand, placed) {
  if (placed > 0 && demand != null && demand > placed) {
    return { minutes: demand - placed, confidence: level.remaining == null ? 'low' : 'high' };
  }
  if (level.remaining != null) return { minutes: level.remaining, confidence: 'high' };
  if (task.status === 'doing') return { minutes: null, missing: 'inProgress' };
  if (level.begun) return { minutes: null, missing: 'partlyDone' };
  if (!level.estimate) return { minutes: null, missing: 'noEstimate' };
  return calibrate(level.estimate, doneSamples(ctx.records, (r) => r.task === task.id));
}

function routineEstimate(ctx, r) {
  if (!r.minutes) return null;
  return calibrate(r.minutes, doneSamples(ctx.records, (rec) => rec.item === r.key && rec.task == null));
}

// ---- time

function buildResources(ctx) {
  const { data, axis, horizon, now, plans, routines, tasks } = ctx;
  const protectedSpans = [], unavailable = [], blocking = [], flexible = [];
  const first = Math.floor(horizon.start / DAY) - 1, last = Math.ceil(horizon.end / DAY) + 1;
  for (const f of data.life ?? []) {
    for (let index = first; index <= last; index++) {
      const weekday = ((index % 7) + 7) % 7;
      if (!f.days.includes(weekday) || !inForce(f, addDays(axis.anchor, index))) continue;
      const base = index * DAY;
      if (f.need != null) {
        flexible.push({ start: base + f.start, end: base + f.end, required: Math.min(f.need, f.end - f.start), id: f.id });
        continue;
      }
      protectedSpans.push(iv(base + f.start, base + f.end));
      blocking.push(iv(base + f.start, base + f.end));
      if (f.travelBefore) { unavailable.push(iv(base + f.start - f.travelBefore, base + f.start)); blocking.push(unavailable.at(-1)); }
      if (f.travelAfter) { unavailable.push(iv(base + f.end, base + f.end + f.travelAfter)); blocking.push(unavailable.at(-1)); }
    }
  }
  // 꼭 쉬는 시간 is protected time (AGENTS.md), though iOS u1's engine reads no 보통 주 slot. It is the end of its 자유
  // slot, as the 보통 주 shows it (core/week.js) and a plan put in by hand may not go (core/manual-plan.js). Unlike a
  // fixed 보호 일정 it is not blocking: no plan goes in, but one already there is not forced out.
  for (const s of data.slots ?? []) {
    if (!s.free || !(s.rest > 0)) continue;
    for (let index = first; index <= last; index++) {
      if (!s.days.includes(((index % 7) + 7) % 7) || !inForce(s, addDays(axis.anchor, index))) continue;
      protectedSpans.push(iv(index * DAY + s.end - s.rest, index * DAY + s.end));
    }
  }
  const events = (data.events ?? []).map((e) => ({ id: e.id, interval: iv(axis.ofStamp(e.start), axis.ofStamp(e.end)) }))
    .filter((e) => clip(e.interval, horizon));
  const recorded = new Set((ctx.records ?? []).map((r) => r.ref.id));
  const blocks = [];
  for (const { plan, week, interval } of plans) {
    const clipped = clip(interval, horizon);
    if (!clipped) continue;
    const routine = routineOfPlan(plan, routines);
    const task = taskOfPlan(plan, tasks);
    const level = task ? ctx.levels.tasks.get(task) : null;
    const monday = axis.ofKey(week);
    const constraint = routine ? { kind: 'window', start: monday, end: monday + 7 * DAY }
      : level && level.constraint.kind !== 'none' ? level.constraint : { kind: 'none' };
    const movable = interval.start >= now && interval.end > now && !recorded.has(plan.id) && plan.source !== 'user' && !plan.pinned;
    blocks.push({ id: plan.id, plan, week, interval: clipped, whole: interval, policy: movable ? 'movable' : 'immutable', cost: 'low',
      constraint, routine, task, item: plan.item });
  }
  // An 일정 is one of iOS's existing blocks and never moves, so a plan it overlaps has to.
  for (const e of events) {
    blocks.push({ id: e.id, plan: null, week: null, interval: clip(e.interval, horizon), whole: e.interval, policy: 'immutable',
      cost: 'low', constraint: { kind: 'none' }, routine: null, task: null, item: null });
  }
  const explicit = (withBlocks) => {
    const off = normalize([...unavailable, ...events.map((e) => e.interval), ...(withBlocks ? blocks.map((b) => b.interval) : [])], horizon);
    const kept = subtract(off, protectedSpans, horizon);
    const allocatable = subtract([...off, ...kept], [horizon], horizon);
    return { unavailable: off, protected: kept, allocatable };
  };
  const real = explicit(true);
  const base = explicit(false);
  return {
    allocatable: real.allocatable, protected: real.protected, unavailable: real.unavailable,
    nonAllocatable: normalize([...real.protected, ...real.unavailable], horizon),
    protectedMinutes: totalMinutes(real.protected),
    baseAllocatable: base.allocatable,
    blocks: blocks.sort((a, b) => a.interval.start - b.interval.start || a.interval.end - b.interval.end || (a.id < b.id ? -1 : 1)),
    events, flexible, blocking: normalize(blocking, horizon),
  };
}

/** PlanningLifeAreaRequirementEvaluator: routines and projects without a 카테고리 cannot be planned. */
function lifeAreaGate(ctx) {
  const routineKeys = new Set(), projectKeys = new Set(), itemIds = new Set();
  for (const item of ctx.items) {
    if (item.kind === 'routine' && ctx.routines.get(item.routine)?.category == null) { routineKeys.add(item.routine); itemIds.add(item.id); }
    if (item.kind === 'task' && item.project && ctx.projects.get(item.project)?.category == null) {
      projectKeys.add(item.project); itemIds.add(item.id);
    }
  }
  return { routines: [...routineKeys].sort(), projects: [...projectKeys].sort(), items: [...itemIds].sort(),
    empty: !routineKeys.size && !projectKeys.size };
}

/**
 * RoutineLocalDays and RoutineOccurrenceDayFit: a routine is placed at most once a day, so occurrences beyond the
 * days that still have room for one whole occurrence are left out before planning.
 */
function fitRoutineDays(ctx) {
  const { horizon, now, plans, records, routines, axis, resources } = ctx;
  const days = [];
  for (let index = Math.floor(horizon.start / DAY); index * DAY < horizon.end; index++) {
    const day = iv(Math.max(index * DAY, horizon.start), Math.min((index + 1) * DAY, horizon.end));
    if (day.start < day.end) days.push({ index, interval: day });
  }
  const reserved = new Map();
  const reserve = (key, minute) => {
    if (!reserved.has(key)) reserved.set(key, new Set());
    reserved.get(key).add(Math.floor(minute / DAY));
  };
  for (const p of plans) {
    const key = routineOfPlan(p.plan, routines);
    if (key && p.interval.end > now) reserve(key, p.interval.start);
  }
  for (const r of records) if (r.status === 'done' && r.task == null && routines.has(r.item)) reserve(r.item, axis.ofStamp(r.start));
  ctx.routineDays = { days, reserved };
  const byRoutine = new Map();
  for (const item of ctx.items) {
    if (item.kind !== 'routine') continue;
    if (!byRoutine.has(item.routine)) byRoutine.set(item.routine, []);
    byRoutine.get(item.routine).push(item);
  }
  const drop = new Set();
  for (const [key, list] of byRoutine) {
    const minutes = ctx.estimates.get(list[0].id)?.minutes;
    if (!minutes) continue;
    const taken = reserved.get(key) ?? new Set();
    const window = iv(list[0].constraint.start, list[0].constraint.end);
    const usable = days.filter((d) => !taken.has(d.index)).filter((d) => {
      const valid = clip(window, d.interval);
      return valid && eligibleFree(resources.allocatable, [valid], horizon, now).some((w) => usableMinutes(w) >= minutes);
    }).length;
    for (const item of list) if (item.ordinal > usable) drop.add(item.id);
  }
  ctx.items = ctx.items.filter((i) => !drop.has(i.id));
  for (const id of drop) ctx.estimates.delete(id);
}

/** WeeklyTargetOverlay: a project or task without an amount wants exactly the demand of its work. */
function weeklyTargetOverlay(ctx) {
  for (const c of ctx.commitments.values()) {
    if (c.target || (c.kind !== 'project' && c.kind !== 'workItem')) continue;
    const demand = ctx.items.filter((i) => i.commitment === c.id).reduce((n, i) => n + (ctx.estimates.get(i.id)?.minutes ?? 0), 0);
    if (demand <= 0) continue;
    c.target = { unit: 'duration', minimum: null, desired: demand };
    c.coverage = { realized: 0, scheduled: 0 };
  }
}

// ---- 시간 잡기 (WorkItemPlanningRequestContextOverlay)

/** The target's normal work item id. */
export const requestItemId = (task) => (task.project ? `project-step:${task.id}` : `work-item:${task.id}`);

/**
 * Planned plans of the task inside the period that have not ended: 할당형 counts them (resolvingExistingCoverage).
 * { minutes, additional }.
 */
export function coverageInPeriod(ctx, taskId, period, requested) {
  const spans = ctx.plans.filter((p) => taskOfPlan(p.plan, ctx.tasks) === taskId && p.interval.end > ctx.now && overlaps(p.interval, period))
    .map((p) => iv(Math.max(ctx.now, period.start, p.interval.start), Math.min(period.end, p.interval.end)))
    .filter((i) => i.start < i.end);
  const minutes = totalMinutes(normalize(spans, iv(-Infinity, Infinity)));
  return { minutes, additional: Math.max(0, requested - minutes) };
}

function applyRequest(ctx, request) {
  const task = ctx.tasks.get(request.task);
  if (!task || task.status === 'done') { ctx.error = 'invalid'; return; }
  if (!isRemaining(task)) { ctx.error = 'onHold'; return; }
  const period = request.period;
  const general = request.purpose !== 'repair';
  const counting = request.mode === 'allocation' && general;
  const live = ctx.plans.some((p) => taskOfPlan(p.plan, ctx.tasks) === task.id && p.interval.end > ctx.now && overlaps(p.interval, period));
  if (live && general && !counting) { ctx.error = 'needsAllocation'; return; }
  const existing = counting ? coverageInPeriod(ctx, task.id, period, request.minutes) : null;
  const planning = existing ? existing.additional : request.minutes;
  const itemId = requestItemId(task);
  // The request keeps the strength and role of the goal the task serves this week (effectiveCommitment), and is
  // neutral without one. A web task's own goal has no 최소 and a project's goal no amount before weeklyTargetOverlay,
  // so iOS's band target and parent residual (residualizedParentCommitment) never apply here.
  const held = ctx.items.find((i) => i.id === itemId);
  const effective = (held && ctx.commitments.get(held.commitment)) ?? ctx.commitments.get(`work-item:${task.id}`)
    ?? (task.project ? ctx.commitments.get(`project:${task.project}`) : null);
  const target = { unit: 'duration', minimum: null, desired: request.minutes };
  const id = `work-item-request:${task.id}`;
  ctx.commitments.delete(`work-item:${task.id}`);
  ctx.commitments.set(id, { id, kind: 'request', ref: task.id, title: task.title, strength: effective?.strength ?? 'intended',
    role: effective?.role ?? 'unspecified', target, intentSource: 'request',
    coverage: { realized: 0, scheduled: existing ? existing.minutes : 0 } });
  ctx.items = ctx.items.filter((i) => i.id !== itemId && !(i.commitment === `work-item:${task.id}`));
  ctx.estimates.delete(itemId);
  const deadline = ctx.levels.tasks.get(task.id)?.constraint ?? deadlineConstraint(task, task.project ? ctx.projects.get(task.project) : null, ctx.axis);
  const start = Math.max(period.start, Math.floor(ctx.now) + 1);
  const end = Math.min(period.end, closureOf(deadline));
  if (start >= end) { ctx.error = 'invalid'; return; }
  const divisibility = request.placement === 'split' ? { kind: 'divisible', chunk: request.chunk ?? 30 }
    : request.mode === 'buffer' ? { kind: 'divisible', chunk: 1 } : { kind: 'atomic' };
  ctx.items.push({ id: itemId, kind: 'task', task: task.id, project: task.project, title: task.title, commitment: id, divisibility,
    constraint: { kind: 'window', start, end }, listOrder: task.order });
  ctx.items.sort(byId);
  ctx.estimates.set(itemId, { minutes: planning, confidence: 'high' });
  ctx.request = { ...request, taskDoc: task, commitment: id, item: itemId, planning, existing, target };
}

// ---- temporal pressure (TemporalPressureEvaluator)

export const BOUNDARY_RANK = { deadline: 0, window: 1, latestStart: 2, horizonEnd: 4 };
export const SCOPES = ['requiredOnly', 'committedMinimums', 'desiredPlan'];

/** The pressure of `items` on the free time; a proposal passes what it leaves (ProposalSimulator). */
export function evaluatePressure(ctx, { commitments = ctx.commitments, items = ctx.items, estimates = ctx.estimates,
  allocatable = ctx.resources.allocatable } = {}) {
  const profiles = {}, bottlenecks = [];
  for (const scope of SCOPES) {
    const selection = selectWork(scope, commitments, items, estimates);
    const result = evaluateProfile(ctx.horizon, allocatable, scope, selection);
    profiles[scope] = result.profile;
    bottlenecks.push(...result.bottlenecks);
  }
  return { profiles, bottlenecks };
}

function selectWork(scope, commitments, items, estimates) {
  const minutes = new Map(), missing = new Set(), unknown = new Set(), shortfalls = [];
  const full = (list) => {
    for (const item of list) {
      const e = estimates.get(item.id);
      if (e?.minutes == null) { missing.add(item.id); continue; }
      minutes.set(item.id, Math.max(minutes.get(item.id) ?? 0, e.minutes));
    }
  };
  for (const c of [...commitments.values()].sort(byId)) {
    const list = items.filter((i) => i.commitment === c.id).sort(planningOrder);
    if (c.strength === 'required') {
      const deficit = deficitOf(c, 'desired');
      if (c.kind === 'routine' && c.target?.unit === 'occurrences' && deficit != null && list.length < deficit) {
        shortfalls.push({ commitment: c.id, occurrences: deficit - list.length });
      }
      full(list);
      continue;
    }
    let target = null;
    if (scope === 'committedMinimums' && c.strength === 'intended') target = deficitOf(c, 'minimum');
    else if (scope === 'desiredPlan' && (c.strength === 'intended' || c.strength === 'optional')) target = deficitOf(c, 'desired');
    if (target == null || target <= 0) continue;
    if (c.target.unit === 'occurrences') {
      const chosen = list.slice(0, target);
      if (chosen.length < target) {
        if (c.kind === 'routine') shortfalls.push({ commitment: c.id, occurrences: target - chosen.length });
        else unknown.add(c.id);
      }
      full(chosen);
    } else {
      let remaining = target, missed = false;
      for (const item of list) {
        if (remaining <= 0) break;
        const e = estimates.get(item.id);
        if (e?.minutes == null) { missing.add(item.id); missed = true; continue; }
        const chosen = item.divisibility.kind === 'divisible' ? Math.min(e.minutes, remaining) : e.minutes;
        minutes.set(item.id, Math.max(minutes.get(item.id) ?? 0, chosen));
        remaining = Math.max(0, remaining - chosen);
      }
      if (remaining > 0 && !missed) unknown.add(c.id);
    }
  }
  const work = [...new Set([...minutes.keys(), ...missing])].sort().map((id) => ({ item: items.find((i) => i.id === id), minutes: minutes.get(id) ?? 0 }));
  return { work, missing: [...missing].sort(), unknown: [...unknown].sort(), shortfalls };
}

function geometryOf(item, horizon) {
  const clamp = (m) => Math.min(Math.max(m, horizon.start), horizon.end);
  const c = item.constraint;
  if (c.kind === 'none') return { closure: horizon.end, kind: 'horizonEnd', eligible: [horizon] };
  if (c.kind === 'window') {
    const clipped = clip(iv(c.start, c.end), horizon);
    return { closure: clamp(c.end), kind: 'window', eligible: clipped ? [clipped] : [] };
  }
  const closure = clamp(c.end);
  return { closure, kind: 'deadline', eligible: closure > horizon.start ? [iv(horizon.start, closure)] : [] };
}

const reserveOf = (demand) => Math.floor(demand / 4) + (demand % 4 ? 1 : 0);

function evaluateProfile(horizon, free, scope, selection) {
  const geometries = new Map(selection.work.map((w) => [w.item.id, geometryOf(w.item, horizon)]));
  const points = [];
  const point = (boundary, kind, work, range) => {
    const demand = work.reduce((n, w) => n + w.minutes, 0);
    let capacity = 0;
    if (range[0] < range[1] && work.length) {
      const allocatable = free.map((w) => clip(w, iv(range[0], range[1]))).filter(Boolean);
      const eligible = work.flatMap((w) => geometries.get(w.item.id).eligible);
      if (allocatable.length && eligible.length) capacity = totalMinutes(intersections(allocatable, eligible, horizon));
    }
    return { boundary, kind, demand, capacity, slack: capacity - demand, items: work.map((w) => w.item.id) };
  };
  const keys = new Map();
  for (const geometry of geometries.values()) keys.set(`${geometry.closure}:${geometry.kind}`, geometry);
  for (const key of [...keys.values()].sort((a, b) => a.closure - b.closure || BOUNDARY_RANK[a.kind] - BOUNDARY_RANK[b.kind])) {
    points.push(point(key.closure, key.kind, selection.work.filter((w) => geometries.get(w.item.id).closure <= key.closure),
      [horizon.start, key.closure]));
  }
  points.push(point(horizon.end, 'horizonEnd', selection.work, [horizon.start, horizon.end]));
  for (const w of selection.work) {
    const geometry = geometries.get(w.item.id);
    if (isWindowBound(w.item)) points.push(point(geometry.closure, 'window', [w], [horizon.start, geometry.closure]));
    if (w.minutes > 0) {
      const latest = Math.max(horizon.start, geometry.closure - w.minutes);
      points.push(point(latest, 'latestStart', [w], [latest, geometry.closure]));
    }
  }
  const seen = new Set();
  const ordered = points.filter((p) => { const k = JSON.stringify(p); return !seen.has(k) && seen.add(k); })
    .sort((a, b) => a.boundary - b.boundary || BOUNDARY_RANK[a.kind] - BOUNDARY_RANK[b.kind]);
  const classified = ordered.filter((p) => p.kind !== 'latestStart' && p.demand > 0);
  const incomplete = selection.missing.length > 0 || selection.unknown.length > 0;
  const fragile = classified.some((p) => p.slack >= 0 && p.slack < reserveOf(p.demand));
  const level = classified.some((p) => p.slack < 0) ? 'infeasible'
    : incomplete || selection.shortfalls.length || fragile ? 'atRisk' : 'normal';
  return {
    profile: { scope, level, checkpoints: ordered, incomplete, missing: selection.missing, unknown: selection.unknown,
      shortfalls: selection.shortfalls },
    bottlenecks: classified.filter((p) => p.slack < reserveOf(p.demand)).map((p) => ({ scope, ...p })),
  };
}

