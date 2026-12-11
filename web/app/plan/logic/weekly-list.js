// The Plan tab's 이번 주 list (P18–P22): iOS u1's WeeklyPlanListBuilder and WeeklyPlanListDraft, the list setters of
// PlanningCommandCoordinator (setLevel, setCount, setMinimum, setRemaining, setPicked, resetToDefault, fillList), and
// the words of WeeklyPlanListView. Pure: it reads `data` and writes nothing. The caller keeps the draft and stores
// `changes.values` on this week's document at 계획 세우기.
//
// weeklyList(data, now: Date, draft = {}) → { week, readAt, routines, restingRoutines, projects: [{ project, tasks,
//     otherTasks }], tasks, otherTasks, rows, placedTasks, levelGroups: [{ level, entries, otherTasks, count }], changes }
//   draft    { '<row id>': value } of the changes made in the list; nothing is stored until 계획 세우기
//   row id   'routine:<key>', 'project:<key>', 'task:<id>'
//   value    routine { level, count, minimum }, project { level }, task { level, remaining } (WeeklyPlanListValue)
//   entry    { kind: 'routine'|'project'|'task', row, section (a project's) }
//   changes  null, or { values, count }: this week's values once the draft is stored, in the shape core/planning/
//            context.js reads (weeks[].values), and how many items that changes
// applyEdit(list, draft, edit) → draft, the same object when nothing changes
//   edit { kind: 'level', level } | { kind: 'count', count } | { kind: 'minimum', minimum } | { kind: 'remaining', minutes }
//        | { kind: 'picked', picked } | { kind: 'reset' }, each with the `row` it is made on
// fillFromIru(list, draft, items) → { draft, changed, first (the first row id the text changed) }
//
// Levels are read as context.js reads them (iOS WeeklyLevelResolver), so a row says what planning will do. Web
// differences: a 카테고리 has no goal, so a task of its own defaults to 유지; a task's pieces are planning's (context.js),
// every live plan not over yet, where iOS reads this week's; a 남은 시간 typed in the list counts down from when the
// list was read (`readAt`), since 계획 세우기 stores the list as read.

import { axisOf } from '../../../core/planning/context.js';
import { DAY, dateKey, duration, stamp } from '../../../core/time.js';
import { recordedMinutes, stampWeek } from '../../../core/week.js';
import { kept } from '../../manage/logic.js';

/** PlanningLevel.allCases: 반드시 first, 쉼 last. */
export const LEVELS = ['required', 'focus', 'maintain', 'optional', 'rest'];
export const LEVEL_WORDS = { required: '반드시', focus: '집중', maintain: '유지', optional: '여유', rest: '쉼' };

/** WeeklyPlanListView.word: a project says 보류 where a routine and a task say 쉼. */
export const levelWord = (level, kind) => (kind === 'project' && level === 'rest' ? '보류' : LEVEL_WORDS[level]);

const BUCKETS = { routine: 'routines', project: 'projects', task: 'tasks' };
const isLevel = (level) => LEVELS.includes(level);
const kindOf = (id) => id.slice(0, id.indexOf(':'));
const keyOf = (id) => id.slice(id.indexOf(':') + 1);
const isRemaining = (t) => t.status === 'todo' || t.status === 'doing';
const openProject = (p) => !!p && !p.archived && (p.status === 'focus' || p.status === 'maintain');

/** A 최소 above the amount is the amount, and none is left of a 0 (WeeklyLevelResolver.clamped). */
function clamped(minimum, amount) {
  return minimum == null || minimum <= 0 || !(amount > 0) ? null : Math.min(minimum, amount);
}

/** This week's values of the list as stored on `week`'s document; {} for none, as on a document stored before them. */
export function weekValues(data, week) {
  return data.weeks?.find((w) => w.week === week)?.values ?? {};
}

/** Every planned plan of every week document, and this week's as the 보통 주 would stamp it (context.js livePlans). */
function livePlans(data, axis, now) {
  const docs = [...(data.weeks ?? [])];
  if (data.slots?.length && !docs.some((d) => d.week === axis.anchor)) docs.push(stampWeek(data, axis.anchor, now.toISOString()));
  return docs.flatMap((doc) => (doc.plans ?? []).filter((plan) => plan.state === 'planned')
    .map((plan) => ({ plan, interval: axis.planInterval(doc.week, plan) })));
}

/**
 * A task's deadline, the earlier of its own and its project's (WorkGraphResolver.constraint): { kind, end (minutes
 * from this week's Monday 00:00), day (the date key it reads as) }, or null. A date-only one stays date-only.
 */
function deadlineOf(task, project, axis) {
  let own = null;
  if (task.due) {
    own = task.due.length === 10 ? { kind: 'localDate', end: axis.ofKey(task.due) + DAY, day: task.due }
      : { kind: 'deadline', end: axis.ofStamp(task.due), day: task.due.slice(0, 10) };
  }
  if (!project?.due) return own;
  const p = { kind: 'deadline', end: axis.ofKey(project.due) + DAY, day: project.due };
  if (!own) return p;
  if (own.kind === 'deadline') return own.end < p.end ? own : p;
  return p.end < own.end ? p : own;
}

/**
 * This week's value of an item set to `value`, against its default `base`, in context.js's shape, or null when the
 * value is the default and no row is needed (WeeklyPlanListBuilder.weekRow).
 * - Routine: 쉼 or a count of 0 is { count: 0 }, or nothing for one at 쉼 by default; the default level with the
 *   default 최소 is the count alone; the default level with another 최소 is that band alone; else the level with the
 *   count or the band, which also takes a 최소 off for the week and wakes one at 쉼 by default.
 * - Project: its level, { level: 'rest' } for 쉼; nothing for a 보류 one at 쉼.
 * - Task: { level: 'rest' } when it would join by itself; at the level it would join at, its 남은 시간 alone; another
 *   level is picked, with its 남은 시간 if any.
 */
function weekRow(kind, value, base, setAt) {
  if (kind === 'routine') {
    const count = value.count ?? base.count ?? 0;
    const floor = value.level === 'focus' || value.level === 'maintain' ? value.minimum ?? null : null;
    const band = floor != null && count > 0 ? { minimum: Math.min(floor, count) } : {};
    if (value.level === 'rest' || count === 0) return base.level === 'rest' ? null : { count: 0 };
    if (value.level === base.level && floor === base.minimum) return count === base.count ? null : { count };
    if (value.level === base.level && floor != null) return { count, ...band };
    return isLevel(value.level) ? { level: value.level, count, ...band } : null;
  }
  if (kind === 'project') return value.level === base.level ? null : { level: value.level };
  const remaining = value.remaining > 0 ? { remaining: value.remaining, setAt } : null;
  if (value.level === 'rest') return base.level === 'rest' ? null : { level: 'rest' };
  if (value.level === base.level) return remaining;
  return isLevel(value.level) ? { level: value.level, ...remaining } : null;
}

const FIELDS = ['level', 'count', 'minimum', 'remaining'];
/** The same policy: `setAt` is when, not what. */
const samePolicy = (a, b) => FIELDS.every((k) => (a[k] ?? null) === (b[k] ?? null));

/**
 * Each changed item's row against the one stored this week (WeeklyPlanListBuilder.changes): a new or different
 * value is set, and none where one is stored clears it. A stored value with the same policy stays as it is, except a
 * 남은 시간 that counted down (`countedDown`): set again as stored, it is confirmed again and its count starts again.
 */
function changesOf(weekRows, stored, countedDown) {
  const values = {};
  for (const [bucket, entries] of Object.entries(stored)) {
    values[bucket] = Object.fromEntries(Object.entries(entries ?? {}).map(([k, v]) => [k, { ...v }]));
  }
  let count = 0;
  for (const [id, row] of weekRows) {
    const bucket = BUCKETS[kindOf(id)], key = keyOf(id);
    const current = stored[bucket]?.[key];
    if (!row && !current) continue;
    if (row && current && samePolicy(row, current) && !countedDown.has(id)) continue;
    values[bucket] ??= {};
    if (row) values[bucket][key] = row;
    else delete values[bucket][key];
    count += 1;
  }
  for (const bucket of Object.keys(values)) if (!Object.keys(values[bucket]).length) delete values[bucket];
  return count ? { values, count } : null;
}

/** "이번 주만": the week differs from the default in level, or, not at 쉼, a routine's count or 최소. */
function finish(row) {
  row.level = row.week.level;
  row.defaultLevel = row.defaultWeek.level;
  row.minimum = row.week.minimum ?? null;
  row.isThisWeekOnly = row.level !== row.defaultLevel || (row.kind === 'routine' && row.level !== 'rest'
    && (row.week.count !== row.defaultWeek.count || row.week.minimum !== row.defaultWeek.minimum));
  return row;
}

export function weeklyList(data, now, draft = {}) {
  const axis = axisOf(now);
  const t = axis.ofDate(now);
  const week = axis.anchor;
  const setAt = now.toISOString();
  const stored = weekValues(data, week);
  const allProjects = new Map(data.projects.map((p) => [p.key, p]));
  const taskById = new Map(data.tasks.map((x) => [x.id, x]));
  const routines = data.routines.filter((r) => !r.archived);
  // 집중, 유지, and 보류: a 완료 or archived project and its tasks are not in the list.
  const projects = data.projects.filter((p) => !p.archived && p.status !== 'done');
  const projectByKey = new Map(projects.map((p) => [p.key, p]));
  const tasks = data.tasks.filter((x) => isRemaining(x) && (!x.project || projectByKey.has(x.project)));
  const records = data.records ?? [];
  const plans = livePlans(data, axis, now);

  // ---- what the list reads of each item (WeeklyPlanListSource)

  const recordsOf = new Map();
  for (const r of records) if (r.task != null) recordsOf.set(r.task, [...(recordsOf.get(r.task) ?? []), r]);
  const taskRecords = (x) => recordsOf.get(x.id) ?? [];
  const begun = (x) => x.status === 'doing' || taskRecords(x).some((r) => r.status === 'partial' || r.status === 'done');
  const recorded = (x) => taskRecords(x).reduce((n, r) => n + recordedMinutes(r), 0);
  const recordedSince = (x, at) => taskRecords(x).filter((r) => !at || r.at > at).reduce((n, r) => n + recordedMinutes(r), 0);
  const pieces = new Map();
  for (const p of plans) {
    const id = p.plan.task ?? (taskById.has(p.plan.item) ? p.plan.item : null);
    if (id != null && p.interval.end > t) pieces.set(id, [...(pieces.get(id) ?? []), p.interval]);
  }
  const placedMinutes = (x) => (pieces.get(x.id) ?? []).reduce((n, i) => n + i.end - i.start, 0);
  const placedFrom = (x) => Math.min(...(pieces.get(x.id) ?? []).map((i) => i.start));
  const deadlines = new Map(tasks.map((x) => [x.id, deadlineOf(x, projectByKey.get(x.project), axis)]));
  const isPast = (x) => deadlines.get(x.id) != null && deadlines.get(x.id).end <= t;
  const restsWithProject = (r) => r.project != null && !openProject(allProjects.get(r.project));
  // 쉬는 중, or resting with its project: at 쉼 unless this week's value wakes it.
  const restsByDefault = (r) => r.level === 'rest' || restsWithProject(r);

  /** The routine's week so far, as planning counts its coverage: done (완료 records) and placed (plans not over). */
  function weekSoFarOf(r) {
    const done = new Set(records.filter((x) => x.item === r.key && x.task == null && x.status === 'done')
      .filter((x) => { const start = axis.ofStamp(x.start); return start >= 0 && start < 7 * DAY; }).map((x) => x.ref?.id));
    const placed = new Set(plans.filter((p) => p.plan.task == null && p.plan.item === r.key && !done.has(p.plan.id)
      && p.interval.end > t && p.interval.start < 7 * DAY && p.interval.end > 0).map((p) => p.plan.id));
    return { done: done.size, placed: placed.size };
  }

  // What a task asks of the week once the list is stored: its stored 남은 시간 counted down, else, begun, the one
  // the list fills in, else its 예상 시간.
  const storedRemaining = (x) => (stored.tasks?.[x.id]?.remaining > 0 ? stored.tasks[x.id].remaining : null);
  const countedDown = (x) => (storedRemaining(x) == null ? 0 : recordedSince(x, stored.tasks[x.id].setAt));
  // 예상 less 기록, when 기록 is above 0 and below 예상.
  const filledIn = (x) => (x.estimate != null && recorded(x) > 0 && x.estimate > recorded(x) ? x.estimate - recorded(x) : null);
  const demand = (x) => {
    if (storedRemaining(x) != null) return Math.max(0, storedRemaining(x) - countedDown(x));
    return begun(x) ? filledIn(x) : x.estimate > 0 ? x.estimate : null;
  };
  // Its pieces later this week hold its time: planning does not ask for it again. Held in part, it stays.
  const isPlaced = (x) => placedMinutes(x) > 0 && (demand(x) == null || placedMinutes(x) >= demand(x));
  const candidates = tasks.filter((x) => !isPlaced(x));
  const candidateIds = new Set(candidates.map((x) => x.id));

  // ---- levels (WeeklyLevelResolver over context.js's reading)

  function routineLevel(r, v) {
    const rests = restsByDefault(r);
    const def = rests ? 'rest' : r.strength === 'required' || r.strength === 'optional' ? r.strength : r.level;
    // A stored default of a routine at 쉼 by default does not apply, its 최소 included.
    const defMinimum = rests ? null : r.minimumCount ?? null;
    if (!v) return { level: def, amount: r.weeklyTarget, minimum: clamped(defMinimum, r.weeklyTarget) };
    const amount = v.level === 'rest' ? 0 : v.count ?? r.weeklyTarget;
    const minimum = v.minimum != null ? v.minimum : v.count == null || v.level == null ? defMinimum : null;
    return { level: amount === 0 ? 'rest' : isLevel(v.level) ? v.level : def, amount, minimum: clamped(minimum, amount) };
  }
  function projectLevel(p, v) {
    const own = p.level === 'required' || p.level === 'optional' ? p.level : null;
    const def = openProject(p) ? own ?? (p.status === 'focus' ? 'focus' : 'maintain') : 'rest';
    return { level: v && isLevel(v.level) ? v.level : def };
  }
  // A task joins when this week's value picks it, when it is begun, or when it is due before the end of the seventh
  // day after today; never past its deadline, at 쉼 this week, or in a project at 쉼. `drafted` tasks' values are
  // confirmed only at 계획 세우기, so no work recorded counts against their 남은 시간 yet.
  const dueBefore = axis.ofKey(dateKey(now)) + 8 * DAY;
  function levelsOf(values, drafted = new Set()) {
    const out = new Map();
    for (const r of routines) out.set(`routine:${r.key}`, routineLevel(r, values.routines?.[r.key]));
    for (const p of projects) out.set(`project:${p.key}`, projectLevel(p, values.projects?.[p.key]));
    for (const x of candidates) {
      const id = `task:${x.id}`;
      const v = values.tasks?.[x.id];
      const def = x.project ? out.get(`project:${x.project}`).level : 'maintain';
      const rests = !!v && (v.remaining === 0 || v.level === 'rest');
      const picked = v && isLevel(v.level) && v.level !== 'rest' ? v.level : null;
      const end = deadlines.get(x.id)?.end ?? null;
      const joins = !rests && !isPast(x) && !(x.project && def === 'rest')
        && (picked != null || begun(x) || (end != null && end <= dueBefore));
      const remaining = v?.remaining > 0 ? Math.max(0, v.remaining - (drafted.has(id) ? 0 : recordedSince(x, v.setAt))) : null;
      out.set(id, { level: joins ? picked ?? def : 'rest', amount: remaining ?? (begun(x) ? null : x.estimate > 0 ? x.estimate : null) });
    }
    return out;
  }

  const defaults = levelsOf({});
  const storedLevels = levelsOf(stored);
  /** The value with nothing set for this week, the one next week starts from. */
  function defaultValue(id) {
    const v = defaults.get(id);
    const kind = kindOf(id);
    if (kind === 'routine') return { level: v.level, count: v.amount, minimum: v.minimum };
    if (kind === 'project') return { level: v.level };
    return { level: v?.level ?? 'rest', remaining: null };
  }
  // A project takes the draft's level, a 보류 one woken for this week too.
  const projectLevelNow = (key) => draft[`project:${key}`]?.level ?? storedLevels.get(`project:${key}`).level;
  const canChange = (x) => candidateIds.has(x.id) && !isPast(x) && (!x.project || projectLevelNow(x.project) !== 'rest');

  // This week's value of each item the draft changed, or null for none.
  const changeable = new Set([...routines.map((r) => `routine:${r.key}`), ...projects.map((p) => `project:${p.key}`),
    ...tasks.filter(canChange).map((x) => `task:${x.id}`)]);
  const weekRows = new Map();
  for (const [id, value] of Object.entries(draft)) {
    if (changeable.has(id)) weekRows.set(id, weekRow(kindOf(id), value, defaultValue(id), setAt));
  }
  const drafted = () => {
    const values = Object.fromEntries(Object.entries(stored).map(([bucket, entries]) => [bucket, { ...entries }]));
    for (const [id, row] of weekRows) {
      const bucket = BUCKETS[kindOf(id)];
      values[bucket] = { ...values[bucket] };
      delete values[bucket][keyOf(id)];
      if (row) values[bucket][keyOf(id)] = row;
    }
    return levelsOf(values, new Set(weekRows.keys()));
  };
  // A begun task in the week with no 남은 시간 starts from 예상 less 기록, stored at 계획 세우기 as if typed.
  const unfilled = drafted();
  for (const x of candidates) {
    const id = `task:${x.id}`;
    if (!begun(x) || !canChange(x) || draft[id] != null || storedRemaining(x) != null) continue;
    const level = unfilled.get(id)?.level;
    const remaining = filledIn(x);
    if (level && level !== 'rest' && remaining != null) {
      weekRows.set(id, weekRow('task', { level, remaining }, defaultValue(id), setAt));
    }
  }
  const current = drafted();

  // ---- rows

  function taskRow(x) {
    const id = `task:${x.id}`;
    const deadline = deadlines.get(x.id);
    const placed = isPlaced(x);
    const isBegun = begun(x);
    const level = current.get(id);
    const projectRests = x.project != null && projectLevelNow(x.project) === 'rest';
    const caption = placed ? 'placed' : isPast(x) ? 'pastDeadline' : projectRests ? 'projectRests' : deadline ? 'due'
      : isBegun ? 'begun' : null;
    const amount = level ? level.amount : isBegun ? null : x.estimate ?? null;
    const minutes = placedMinutes(x);
    return finish({
      id, kind: 'task', ref: x.id, title: x.title,
      week: { level: level?.level ?? 'rest', remaining: isBegun ? level?.amount ?? null : null },
      defaultWeek: defaultValue(id),
      // What planning will place: the rest of a task its pieces hold in part.
      amount: placed || amount == null ? amount : Math.max(0, amount - minutes),
      canChange: canChange(x), caption, deadline, isBegun, estimate: x.estimate ?? null, recorded: recorded(x),
      placedStart: placed ? stamp(week, placedFrom(x)) : null, placedMinutes: minutes, doneThisWeek: 0, placedThisWeek: 0,
    });
  }
  function routineRow(r) {
    const id = `routine:${r.key}`;
    const level = current.get(id);
    const week = { level: level.level, count: level.amount, minimum: level.minimum };
    const so = weekSoFarOf(r);
    return finish({
      id, kind: 'routine', ref: r.key, title: r.title, week, defaultWeek: defaultValue(id),
      // At 쉼 nothing is planned, so a routine at 쉼 by default shows 0 while it keeps its weekly target to wake with.
      amount: week.level === 'rest' ? 0 : week.count, canChange: true,
      // While woken it still says why it rests by default.
      caption: restsWithProject(r) ? 'projectRests' : null, deadline: null, isBegun: false, estimate: null, recorded: 0,
      placedStart: null, placedMinutes: 0, doneThisWeek: so.done, placedThisWeek: so.placed,
    });
  }
  // Tasks keep the group they were read in: in the week (deadline, then list order), then the ones already placed
  // (their first piece), then the others with a deadline; the others with none are folded.
  function grouped(list) {
    const isIn = (x) => !isPlaced(x) && (storedLevels.get(`task:${x.id}`)?.level ?? 'rest') !== 'rest';
    const isWaiting = (x) => !isPlaced(x) && !isIn(x);
    const end = (x) => deadlines.get(x.id)?.end ?? Infinity;
    const byDeadline = [...list].sort((a, b) => (end(a) === end(b) ? 0 : end(a) < end(b) ? -1 : 1) || kept(a, b));
    const placed = list.filter(isPlaced).sort((a, b) => placedFrom(a) - placedFrom(b) || kept(a, b));
    const shown = [...byDeadline.filter(isIn), ...placed, ...byDeadline.filter((x) => isWaiting(x) && deadlines.get(x.id))];
    const folded = list.filter((x) => isWaiting(x) && !deadlines.get(x.id)).sort(kept);
    return { shown: shown.map(taskRow), folded: folded.map(taskRow) };
  }
  function projectSection(p) {
    const id = `project:${p.key}`;
    const { shown, folded } = grouped(tasks.filter((x) => x.project === p.key));
    const inWeek = [...shown, ...folded].filter((x) => x.level !== 'rest');
    return {
      project: finish({
        id, kind: 'project', ref: p.key, title: p.title, week: { level: current.get(id).level }, defaultWeek: defaultValue(id),
        // A project has no amount of its own: the minutes of its tasks in the week.
        amount: inWeek.length ? inWeek.reduce((n, x) => n + (x.amount ?? 0), 0) : null, canChange: true,
        caption: p.due ? 'due' : null, deadline: p.due ? { kind: 'deadline', end: axis.ofKey(p.due) + DAY, day: p.due } : null,
        isBegun: false, estimate: null, recorded: 0, placedStart: null, placedMinutes: 0, doneThisWeek: 0, placedThisWeek: 0,
      }),
      tasks: shown,
      otherTasks: folded,
    };
  }

  // ---- order

  // Routines by the level they were read at this week (반드시 first), then the user's order. One at 쉼 by default sits
  // under 쉼 until a value stored for this week wakes it.
  const levelIndex = (r) => LEVELS.indexOf(storedLevels.get(`routine:${r.key}`).level);
  const routineOrder = (a, b) => levelIndex(a) - levelIndex(b) || kept(a, b);
  const resting = (r) => restsByDefault(r) && storedLevels.get(`routine:${r.key}`).level === 'rest';
  // 집중 and 유지 projects as 관리 › 프로젝트 orders them (ProjectListLayout.weeklyPlanOrder), a 보류 one woken by a
  // value stored for this week among them as one of its level, then the other 보류 ones in the order the app keeps.
  const classOf = (p) => {
    const level = storedLevels.get(`project:${p.key}`).level;
    if (openProject(p) || level === 'rest') return p.status;
    return level === 'required' || level === 'focus' ? 'focus' : 'maintain';
  };
  const keptOrder = (a, b) => (classOf(a) === 'focus' ? 0 : 1) - (classOf(b) === 'focus' ? 0 : 1) || kept(a, b);
  const weeklyPlanOrder = (a, b) => {
    if (a.due && b.due && a.due !== b.due) return a.due < b.due ? -1 : 1;
    if (!a.due !== !b.due) return a.due ? -1 : 1;
    return keptOrder(a, b);
  };
  const standalone = grouped(tasks.filter((x) => !x.project));

  const list = {
    week,
    readAt: now,
    routines: routines.filter((r) => !resting(r)).sort(routineOrder).map(routineRow),
    restingRoutines: routines.filter(resting).sort(routineOrder).map(routineRow),
    projects: [...projects.filter((p) => classOf(p) !== 'hold').sort(weeklyPlanOrder),
      ...projects.filter((p) => classOf(p) === 'hold').sort(keptOrder)].map(projectSection),
    tasks: standalone.shown,
    otherTasks: standalone.folded,
    changes: changesOf(weekRows, stored,
      new Set(tasks.filter((x) => countedDown(x) > 0).map((x) => `task:${x.id}`))),
  };
  list.rows = [...list.routines, ...list.restingRoutines, ...list.projects.flatMap((s) => [s.project, ...s.tasks, ...s.otherTasks]),
    ...list.tasks, ...list.otherTasks];
  // 잡힌 할 일: the tasks of their own already placed, by their first piece. A project's stay under it.
  list.placedTasks = list.tasks.filter((x) => x.placedStart != null);
  list.levelGroups = levelGroupsOf(list);
  // A project's level reads its tasks again with the draft (followProjectLevel); not part of the list's value.
  Object.defineProperty(list, 'rebuild', { value: (next) => weeklyList(data, now, next) });
  return list;
}

/**
 * The list by level: a group for each level with something in it, 반드시 first and 쉼 last. A row's level is the
 * draft's, so a row is in its new group as soon as its level changes. A project brings its tasks along; 쉼 folds the
 * tasks of their own with no deadline under 다른 할 일; the placed tasks of their own are in none.
 */
function levelGroupsOf(list) {
  const entries = [
    ...[...list.routines, ...list.restingRoutines].map((row) => ({ kind: 'routine', row })),
    ...list.projects.map((section) => ({ kind: 'project', row: section.project, section })),
    ...[...list.tasks.filter((x) => x.placedStart == null), ...list.otherTasks.filter((x) => x.level !== 'rest')]
      .map((row) => ({ kind: 'task', row })),
  ];
  return LEVELS.map((level) => {
    const inLevel = entries.filter((e) => e.row.level === level);
    const otherTasks = level === 'rest' ? list.otherTasks.filter((x) => x.level === 'rest') : [];
    return { level, entries: inLevel, otherTasks, count: inLevel.length + otherTasks.length };
  }).filter((g) => g.count > 0);
}

// ---- the draft (WeeklyPlanListDraft): each change starts from the row's week as shown

const sameEntry = (a, b) => a !== undefined && JSON.stringify(a) === JSON.stringify(b);
const put = (draft, row, value) => (sameEntry(draft[row.id], value) ? draft : { ...draft, [row.id]: value });
const shownValue = (draft, row) => draft[row.id] ?? row.week;

/** A level from the five words. A routine coming back from 쉼 takes its default count again. */
function setLevel(draft, row, level) {
  if (!row.canChange) return draft;
  const value = { ...shownValue(draft, row), level };
  if (row.kind === 'routine' && level !== 'rest' && (value.count ?? 0) === 0) value.count = row.defaultWeek.count;
  return put(draft, row, value);
}
/** A routine's count this week, 0 to 7; 0 is 쉼. */
function setCount(draft, row, count) {
  if (!row.canChange || row.kind !== 'routine' || !Number.isInteger(count) || count < 0 || count > 7) return draft;
  return put(draft, row, { ...shownValue(draft, row), count });
}
/** A routine's 최소 this week; null or 0 for none. */
function setMinimum(draft, row, minimum) {
  if (!row.canChange || row.kind !== 'routine') return draft;
  return put(draft, row, { ...shownValue(draft, row), minimum: minimum > 0 ? minimum : null });
}
/** A begun task's 남은 시간; null empties it, which leaves the task out and names it. */
function setRemaining(draft, row, minutes) {
  if (!row.canChange || row.kind !== 'task' || !row.isBegun) return draft;
  return put(draft, row, { ...shownValue(draft, row), remaining: minutes > 0 ? minutes : null });
}
/** 기본으로: the item's default for this week, which stores no value. A begun task keeps its 남은 시간. */
function resetToDefault(draft, row) {
  if (!row.canChange) return draft;
  const value = { ...row.defaultWeek };
  if (row.kind === 'task') value.remaining = shownValue(draft, row).remaining ?? null;
  return put(draft, row, value);
}

/** The level a task is picked at: its project's this week as the list shows it, or its own default; 쉼 reads 유지. */
function pickLevel(list, row) {
  const section = list.projects.find((s) => [...s.tasks, ...s.otherTasks].some((x) => x.id === row.id));
  const level = section ? section.project.level : row.defaultLevel;
  return level === 'rest' ? 'maintain' : level;
}

/** A project's tasks with a level of their own take its new level; the ones that joined by themselves follow it. */
function followProjectLevel(list, draft, project, level) {
  const section = list.rebuild(draft).projects.find((s) => s.project.id === project.id);
  let next = draft;
  for (const task of section ? [...section.tasks, ...section.otherTasks] : []) {
    if (task.canChange && task.level !== 'rest' && task.level !== level) next = setLevel(next, task, level);
  }
  return next;
}

/** A change made in the list, as PlanningCommandCoordinator makes it. */
export function applyEdit(list, draft, edit) {
  const { row } = edit;
  switch (edit.kind) {
    case 'level': {
      const next = setLevel(draft, row, edit.level);
      return row.kind === 'project' && edit.level !== 'rest' ? followProjectLevel(list, next, row, edit.level) : next;
    }
    case 'count': {
      // A count above 0 brings a routine at 쉼 back at its default level, or 유지.
      const next = setCount(draft, row, edit.count);
      if (!(edit.count > 0) || shownValue(next, row).level !== 'rest') return next;
      return setLevel(next, row, row.defaultLevel === 'rest' ? 'maintain' : row.defaultLevel);
    }
    case 'minimum': return setMinimum(draft, row, edit.minimum);
    case 'remaining': return setRemaining(draft, row, edit.minutes);
    case 'picked': return row.kind === 'task' ? setLevel(draft, row, edit.picked ? pickLevel(list, row) : 'rest') : draft;
    case 'reset': return resetToDefault(draft, row);
    default: return draft;
  }
}

/** The level Iru's text names: 반드시, 여유, or 집중; the interpreter has no word for 유지. */
function namedLevel(policy) {
  if (policy.strength === 'required') return 'required';
  if (policy.strength === 'optional') return 'optional';
  return policy.strength === 'intended' && policy.role === 'focus' ? 'focus' : null;
}

/**
 * Fills the draft from Iru's text (PlanningCommandCoordinator.fillList). A level word sets the level; with none an
 * item keeps its level, and one at 쉼 comes back at its pick level. A routine takes the count, and its 최소. Hours
 * are dropped: a project has no amount in the list, and a task's 예상 시간 is a fact of the task. Each value is set
 * only where it differs, so a text that changes nothing adds nothing.
 */
export function fillFromIru(list, draft, items) {
  let values = draft;
  let first = null;
  for (const item of items) {
    const id = `${item.source.kind}:${item.source.key}`;
    const row = list.rows.find((x) => x.id === id);
    if (!row?.canChange) continue;
    const before = values;
    const shown = shownValue(values, row);
    const level = namedLevel(item.policy) ?? (shown.level === 'rest' ? pickLevel(list, row) : shown.level);
    if (level !== shown.level) values = setLevel(values, row, level);
    const target = item.policy.target;
    if (row.kind === 'routine' && target?.unit === 'occurrences') {
      if (target.desired <= 7 && target.desired !== shownValue(values, row).count) values = setCount(values, row, target.desired);
      if (target.minimum != null && target.minimum !== shownValue(values, row).minimum) values = setMinimum(values, row, target.minimum);
    }
    if (values !== before && first == null) first = id;
  }
  return { draft: values, changed: values !== draft, first };
}

// ---- words (WeeklyPlanListView)

/** "45분", "2시간", or "1시간 30분". */
export const durationText = duration;

/** "1회 했어요", "2회 잡혀 있어요", "1회 했고 1회 잡혀 있어요", or null for none. */
export function weekSoFar(done, placed) {
  if (!done && !placed) return null;
  if (!placed) return `${done}회 했어요`;
  if (!done) return `${placed}회 잡혀 있어요`;
  return `${done}회 했고 ${placed}회 잡혀 있어요`;
}

/** "1시간 30분 잡혀 있어요": a task's pieces later this week that do not yet hold its time. */
export const partlyPlacedText = (minutes) => `${durationText(minutes)} 잡혀 있어요`;

/** "1시간 했어요" for a begun task with 기록, its 남은 시간 standing at the row's end, and "진행 중" with none. */
export const begunText = (row) => (row.recorded > 0 ? `${durationText(row.recorded)} 했어요` : '진행 중');

/** ReflectDateText.monthDay: "11월 18일", with its year when it is not the week's. */
function monthDayText(list, key) {
  const [y, m, d] = key.split('-').map(Number);
  return `${y === Number(list.week.slice(0, 4)) ? '' : `${y}년 `}${m}월 ${d}일`;
}

/** "12월 1일까지", or "오늘까지" on the day the list was read. A deadline reads as its day. */
export const deadlineText = (list, day) => (day === dateKey(list.readAt) ? '오늘까지' : `${monthDayText(list, day)}까지`);

/** ReflectDateText.dateTime of a stamp: "11월 16일 14:30". */
export const dateTimeText = (list, value) => `${monthDayText(list, value.slice(0, 10))} ${value.slice(11, 16)}`;

/**
 * One short fact per line: when a task is placed, its deadline, how much of it is placed, or a routine's week so far.
 * A task of a project (`project`, its row) does not repeat the deadline it takes from its project, nor its 보류.
 */
export function captionLines(list, row, project = null) {
  if (row.kind === 'routine') {
    const week = weekSoFar(row.doneThisWeek, row.placedThisWeek);
    return [...(row.caption === 'projectRests' ? ['프로젝트 보류'] : []), ...(week ? [week] : [])];
  }
  if (row.kind === 'project') return row.deadline ? [deadlineText(list, row.deadline.day)] : [];
  if (row.placedStart) return [dateTimeText(list, row.placedStart)];
  const lines = [];
  if (row.caption === 'pastDeadline') lines.push('마감 지남');
  else if (row.caption === 'projectRests' && !project) lines.push('프로젝트 보류');
  else if (row.deadline && row.deadline.end !== project?.deadline?.end) lines.push(deadlineText(list, row.deadline.day));
  if (row.placedMinutes > 0) lines.push(partlyPlacedText(row.placedMinutes));
  if (row.isBegun) lines.push(begunText(row));
  return lines;
}

/**
 * The amount at a row's end: a routine's "주 3회", a project's "고른 할 일 2시간" (its word alone when it cannot change,
 * nothing with no minutes), a task's 남은 시간 when begun and 예상 otherwise, with `minutes` for its menu. The word
 * takes 없음 when there is no value.
 */
export function trailingAmount(row) {
  if (row.kind === 'routine') return { label: '주', value: `${row.amount ?? 0}회` };
  if (row.kind === 'project') {
    if (!row.canChange) return { label: levelWord(row.level, row.kind), value: null };
    return row.amount > 0 ? { label: '고른 할 일', value: durationText(row.amount) } : null;
  }
  const [prefix, minutes] = row.isBegun ? ['남은 시간', row.week.remaining] : ['예상', row.estimate];
  return { label: minutes == null ? `${prefix} 없음` : prefix, value: minutes == null ? null : durationText(minutes), minutes };
}
