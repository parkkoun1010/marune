// The rules of 관리 that need no screen: what each list shows, in which order and words, what a change writes (one
// patch for store.write, core/patch.js), and the sentence that says why a change is refused. Pure: no DOM, no store.

import { PALETTE, newId, topCategory } from '../../core/model.js';
import { DAY, DAY_NAMES, clock, dateKey, daysBetween, duration } from '../../core/time.js';

const idOf = (doc) => doc.key ?? doc.id;

/** The order the app keeps: `order`, then when it was made, then its id (as the store sorts). */
export function kept(a, b) {
  return (a.order ?? 0) - (b.order ?? 0) || String(a.createdAt ?? '').localeCompare(String(b.createdAt ?? ''))
    || String(idOf(a)).localeCompare(String(idOf(b)));
}

/** One past the largest `order` in `list`: a new doc goes last. */
export const nextOrder = (list) => list.reduce((m, d) => Math.max(m, d.order ?? -1), -1) + 1;

/** The patch that moves `id` one place up (-1) or down (1) in `list`, given in its shown order; null at either end. */
export function reorder(collection, list, id, offset) {
  const i = list.findIndex((d) => idOf(d) === id);
  const j = i + offset;
  if (i < 0 || j < 0 || j >= list.length) return null;
  const next = [...list];
  [next[i], next[j]] = [next[j], next[i]];
  return { put: { [collection]: next.map((d, order) => (d.order === order ? null : { ...d, order })).filter(Boolean) } };
}

// ---- words

const LETTERS = ['월', '화', '수', '목', '금', '토', '일'];

/** 매일, 평일, 주말, or the days Monday first ("월수금"). */
export function daysText(days) {
  const set = new Set(days);
  if (set.size === 7) return '매일';
  if (set.size === 5 && [0, 1, 2, 3, 4].every((d) => set.has(d))) return '평일';
  if (set.size === 2 && set.has(5) && set.has(6)) return '주말';
  return [...set].sort((a, b) => a - b).map((d) => LETTERS[d]).join('');
}

/** A sleep's days, the nights it starts, Sunday first ("일월화수목"), and never 평일 or 주말. */
export function sleepDaysText(days) {
  const set = new Set(days);
  return set.size === 7 ? '매일' : [6, 0, 1, 2, 3, 4, 5].filter((d) => set.has(d)).map((d) => LETTERS[d]).join('');
}

/** '12월 15일', or '2027년 2월 26일' when the year is not `today`'s. */
export function dateText(key, today) {
  const [y, m, d] = key.slice(0, 10).split('-').map(Number);
  return y === Number(today.slice(0, 4)) ? `${m}월 ${d}일` : `${y}년 ${m}월 ${d}일`;
}

/**
 * A project's deadline as the list reads it: { date: '12월 15일까지', left: '24일 남음' | '3일 지남' | null }, and
 * '오늘까지' on the day. A project on hold or done is not counted down (`counts` false).
 */
export function deadlineText(due, today, counts = true) {
  if (!counts) return { date: `${dateText(due, today)}까지`, left: null };
  const days = daysBetween(today, due);
  if (days === 0) return { date: '오늘까지', left: null };
  return { date: `${dateText(due, today)}까지`, left: days > 0 ? `${days}일 남음` : `${-days}일 지남` };
}

/** A task's 마감: '12월 15일', or '12월 15일 14:00' for one with a time. */
export function dueText(due, today) {
  return due.length > 10 ? `${dateText(due, today)} ${due.slice(11, 16)}` : dateText(due, today);
}

/** '12월 6일 01:20' of an ISO time, in local time. */
export function momentText(iso, today) {
  const d = new Date(iso);
  return `${dateText(dateKey(d), today)} ${clock(d.getHours() * 60 + d.getMinutes())}`;
}

/** '12월 6일 완료': the local day an ISO time falls on (an ISO time is UTC, so its own date part can be a day off). */
export const doneText = (iso, today) => `${dateText(dateKey(new Date(iso)), today)} 완료`;

function counted(parts) {
  return parts.filter(([, n]) => n > 0).map(([word, n]) => `${word} ${n}개`).join(', ');
}

// ---- categories

export const topCategories = (data, archived = false) =>
  data.categories.filter((c) => c.parent == null && c.archived === archived).sort(kept);

export const subCategories = (data, parent, archived = false) =>
  data.categories.filter((c) => c.parent === parent && c.archived === archived).sort(kept);

const categoryOf = (data, key) => data.categories.find((c) => c.key === key) ?? null;

/** The top category an item belongs to. Archived categories draw no color. */
export function categoryLook(data, key) {
  const top = categoryOf(data, topCategory(data, key));
  return top ? { key: top.key, name: top.name, color: top.archived ? null : top.color, icon: top.icon ?? null }
    : { key: null, name: null, color: null, icon: null };
}

/** Whether `key` names a category an item may newly take: it exists, and neither it nor its parent is archived. */
export function isOpenCategory(data, key) {
  const c = categoryOf(data, key);
  return !!c && !c.archived && (c.parent == null || categoryOf(data, c.parent)?.archived === false);
}

/** The first preset no active top category uses, or null when all eight are taken. */
export function nextColor(data) {
  const used = new Set(topCategories(data).map((c) => c.color?.toUpperCase()));
  return PALETTE.find((p) => !used.has(p)) ?? null;
}

/** The presets another active top category uses (a dot under the color in the editor). */
export function colorsInUse(data, exceptKey = null) {
  return new Set(topCategories(data).filter((c) => c.key !== exceptKey).map((c) => c.color?.toUpperCase()).filter(Boolean));
}

export function categoryProblem(name, isSub) {
  return name.trim() ? null : isSub ? '세부 카테고리 이름을 입력해 주세요.' : '카테고리 이름을 입력해 주세요.';
}

/** A new category (`parent` null) or 세부 카테고리, last in its list. */
export function newCategory(data, { name, color = null, icon = null, parent = null }, at) {
  const siblings = data.categories.filter((c) => (c.parent ?? null) === parent);
  return { key: newId('c'), name: name.trim(), color: parent == null ? color : null, ...(parent == null && icon ? { icon } : {}),
    parent, archived: false, order: nextOrder(siblings), createdAt: at };
}

/**
 * The docs of every collection whose category is one of `keys`, records apart: a record is history, so it follows
 * a move but never asks for one. A project's tasks follow their project, so they are not here.
 */
function usersOf(data, keys) {
  const uses = (d) => d.category != null && keys.has(d.category);
  return {
    items: {
      projects: data.projects.filter(uses),
      routines: data.routines.filter(uses),
      tasks: data.tasks.filter((t) => t.project == null && uses(t)),
      life: data.life.filter(uses),
      events: data.events.filter(uses),
      memos: data.memos.filter(uses),
    },
    records: data.records.filter(uses),
  };
}

/** Every doc in `found` with its category set to `category`, as a patch's put. */
function recategorized(found, category) {
  const put = {};
  for (const [collection, list] of Object.entries({ ...found.items, records: found.records })) {
    if (list.length) put[collection] = list.map((d) => ({ ...d, category }));
  }
  return put;
}

const openProject = (p) => !p.archived && p.status !== 'done';
// A task on hold is not finished, but it does not hold a category open either (LS-02, 2026-11-22).
const openTask = (t) => t.status !== 'done' && t.status !== 'hold';
const openRoutine = (r) => !r.archived;

/** Why `key` cannot be archived now (what still uses it), or null (LS-02). */
export function archiveRefusal(data, key) {
  const c = categoryOf(data, key);
  const keys = new Set([key, ...(c.parent == null ? data.categories.filter((s) => s.parent === key).map((s) => s.key) : [])]);
  const u = usersOf(data, keys).items;
  const projects = u.projects.filter(openProject).length;
  const tasks = u.tasks.filter(openTask).length;
  const routines = u.routines.filter(openRoutine).length;
  if (c.parent != null) {
    if (projects + tasks + routines === 0) return null;
    return `이 세부 카테고리를 쓰는 ${counted([['프로젝트', projects], ['할 일', tasks], ['루틴', routines]])}가 있어요. 다른 세부 카테고리로 옮기거나 먼저 마쳐 주세요.`;
  }
  const subs = subCategories(data, key).length;
  if (subs + projects + tasks + routines === 0) return null;
  return `이 카테고리에 ${counted([['세부 카테고리', subs], ['프로젝트', projects], ['루틴', routines], ['할 일', tasks]])}가 남아 있어요. 다른 카테고리로 옮기거나 먼저 마쳐 주세요.`;
}

/** Why an archived category cannot come back now, or null. */
export function restoreRefusal(data, key) {
  const c = categoryOf(data, key);
  return c.parent != null && categoryOf(data, c.parent)?.archived
    ? '상위 카테고리를 먼저 복원해 주세요.' : null;
}

/** The category brought back; a top one with no color takes the first free preset (LS-01). */
export function restoredCategory(data, c) {
  return { ...c, archived: false, color: c.parent == null && c.color == null ? nextColor(data) : c.color };
}

/**
 * What deleting the archived top category `key` does: every item that names it or one of its 세부 카테고리 moves to a
 * kept category (`moving`, `count`), its 세부 카테고리 go with it (`subs`), and `targets` are where things can go.
 */
export function deleteImpact(data, key) {
  const subs = data.categories.filter((c) => c.parent === key);
  const found = usersOf(data, new Set([key, ...subs.map((s) => s.key)]));
  const count = Object.values(found.items).reduce((n, list) => n + list.length, 0);
  return { moving: found.items, count, subs, targets: topCategories(data).filter((c) => c.key !== key) };
}

/**
 * The patch that deletes the top category `key` and moves what names it to `target` (LS-02). Records follow to
 * `target`, or keep no category when nothing else had to move.
 */
export function deletePatch(data, key, target) {
  const subs = data.categories.filter((c) => c.parent === key);
  const found = usersOf(data, new Set([key, ...subs.map((s) => s.key)]));
  const count = Object.values(found.items).reduce((n, list) => n + list.length, 0);
  if (count > 0 && !isOpenCategory(data, target)) throw new Error('a kept category is needed');
  return { put: recategorized(found, count > 0 ? target : null), remove: { categories: [key, ...subs.map((s) => s.key)] } };
}

/** The patch that deletes the 세부 카테고리 `key`: what used it keeps its parent category. */
export function deleteSubPatch(data, key) {
  const parent = categoryOf(data, key).parent;
  return { put: recategorized(usersOf(data, new Set([key])), parent), remove: { categories: [key] } };
}

/** Active and held items, grouped under their active 세부 카테고리 when applicable. */
export function categoryListing(data, top) {
  const subs = subCategories(data, top);
  const nested = new Set(subs.map((s) => s.key));
  const inTop = (key) => key != null && topCategory(data, key) === top;
  const rows = [
    ...data.projects.filter((p) => !p.archived && p.status !== 'done' && inTop(p.category)).sort(kept).map((p) => ({
      kind: 'project', id: p.key, title: p.title, category: p.category,
      detail: `할 일 ${data.tasks.filter((t) => t.project === p.key && t.status !== 'hold').length}개`,
    })),
    ...data.tasks.filter((t) => t.project == null && t.status !== 'done' && inTop(t.category)).sort(kept).map((t) => ({
      kind: 'task', id: t.id, title: t.title, category: t.category, detail: null,
      badge: t.status === 'hold' ? '보류' : null,
    })),
    ...data.routines.filter((r) => !r.archived && inTop(r.category)).sort(kept).map((r) => ({
      kind: 'routine', id: r.key, title: r.title, category: r.category, detail: routineAmount(r).weekly,
    })),
  ];
  const items = rows.filter((r) => !nested.has(r.category));
  const groups = subs.map((sub) => ({ sub, items: rows.filter((r) => r.category === sub.key) }));
  return { items, groups, empty: !rows.length && !subs.length };
}

// ---- projects

export const PROJECT_ORDER = ['focus', 'maintain', 'hold', 'done'];
const rankOf = (p) => PROJECT_ORDER.indexOf(p.status);
const projectKept = (a, b) => rankOf(a) - rankOf(b) || kept(a, b);

/**
 * 관리 › 프로젝트 (PJ-01): 집중 and 유지 in one list, the nearest deadline first, then the ones with none in the kept
 * order (집중 before 유지); 보류 and 완료 apart. Archived projects are in none of them.
 */
export function projectList(data) {
  const live = data.projects.filter((p) => !p.archived);
  const active = live.filter((p) => p.status === 'focus' || p.status === 'maintain').sort((a, b) => {
    if (a.due && b.due && a.due !== b.due) return a.due < b.due ? -1 : 1;
    if (!a.due !== !b.due) return a.due ? -1 : 1;
    return projectKept(a, b);
  });
  return {
    active,
    hold: live.filter((p) => p.status === 'hold').sort(kept),
    done: live.filter((p) => p.status === 'done').sort(kept),
  };
}

/** A project's tasks in their order, with how many are done and whether a 핵심 할 일 is left. */
export function projectTasks(data, key) {
  const list = data.tasks.filter((t) => t.project === key).sort(kept);
  return { list, done: list.filter((t) => t.status === 'done').length, total: list.length, criticalLeft: list.some((t) => t.critical && t.status !== 'done') };
}

/**
 * The projects a routine, task, or 보호 일정 may join: 집중, 유지, then 보류, never 완료 or archived. `current` comes
 * back apart when the item keeps a project that is not offered, so the picker can show it last.
 */
export function projectChoices(data, current = null) {
  const offered = data.projects.filter((p) => !p.archived && p.status !== 'done').sort(projectKept);
  const kept_ = current && !offered.some((p) => p.key === current) ? data.projects.find((p) => p.key === current) ?? null : null;
  return { offered, current: kept_ };
}

/** Whether a routine rests because its project does: on hold, done, or archived (RT-01). */
export function restsWithProject(data, routine) {
  const p = routine.project && data.projects.find((x) => x.key === routine.project);
  return !!p && (p.archived || p.status === 'hold' || p.status === 'done');
}

export function newProject(data, fields, at) {
  return {
    key: newId('p'), title: '', notes: '', category: null, status: 'maintain', due: null, availability: { kind: 'anytime' },
    archived: false, ...fields, order: nextOrder(data.projects), createdAt: at,
  };
}

/** Why `project` cannot be saved over what is stored, or null. */
export function projectProblem(data, project) {
  if (!project.title.trim()) return '프로젝트 이름을 입력해 주세요.';
  const before = data.projects.find((p) => p.key === project.key);
  if (!categoryOf(data, project.category)) return '프로젝트에 카테고리를 지정하세요.';
  if (before?.category !== project.category && !isOpenCategory(data, project.category)) return '사용 중인 카테고리를 선택하세요.';
  return availabilityProblem(project.availability);
}

/** Saving a project: the routines and 보호 일정 that belong to it follow a change of its category (PJ-02). */
export function saveProjectPatch(data, project) {
  const before = data.projects.find((p) => p.key === project.key);
  const put = { projects: [{ ...project, title: project.title.trim() }] };
  if (before && before.category !== project.category) {
    const follow = (d) => ({ ...d, category: project.category });
    const routines = data.routines.filter((r) => r.project === project.key).map(follow);
    const life = data.life.filter((f) => f.project === project.key).map(follow);
    if (routines.length) put.routines = routines;
    if (life.length) put.life = life;
  }
  return { put };
}

export function restoreProjectRefusal(data, project) {
  return isOpenCategory(data, project.category) ? null : '프로젝트에 연결된 카테고리를 먼저 복원해 주세요.';
}

/** Deleting an archived project for good: its tasks and its 보통 주 slots go, its routines and 보호 일정 stay unlinked. */
export function deleteProjectPatch(data, key) {
  const tasks = data.tasks.filter((t) => t.project === key).map((t) => t.id);
  const gone = new Set([key, ...tasks]);
  const unlink = (d) => ({ ...d, project: null });
  const put = {};
  const routines = data.routines.filter((r) => r.project === key).map(unlink);
  const life = data.life.filter((f) => f.project === key).map(unlink);
  if (routines.length) put.routines = routines;
  if (life.length) put.life = life;
  return { put, remove: { projects: [key], tasks, slots: data.slots.filter((s) => gone.has(s.item)).map((s) => s.id) } };
}

// ---- tasks

export const TASK_ORDER = ['todo', 'doing', 'hold', 'done'];

/** 관리 › 할 일 (WI-02): the tasks with no project, open ones in their order, then done ones, the latest done first. */
export function taskList(data) {
  const own = data.tasks.filter((t) => t.project == null);
  return {
    open: own.filter((t) => t.status !== 'done').sort(kept),
    done: own.filter((t) => t.status === 'done').sort((a, b) => String(b.doneAt ?? '').localeCompare(String(a.doneAt ?? '')) || kept(a, b)),
  };
}

/** The category a task is in: its project's when it has one. */
export function taskCategory(data, task) {
  return task.project ? data.projects.find((p) => p.key === task.project)?.category ?? null : task.category;
}

export function newTask(data, fields, at) {
  const task = {
    id: newId('t'), title: '', notes: '', project: null, category: null, status: 'todo', critical: false, estimate: null,
    due: null, doneAt: null, ...fields, createdAt: at,
  };
  return { ...task, category: task.project ? null : task.category, order: nextOrder(data.tasks.filter((t) => (t.project ?? null) === (task.project ?? null))) };
}

export function taskProblem(data, task) {
  if (!task.title.trim()) return '할 일 이름을 입력해 주세요.';
  if (task.project == null && !categoryOf(data, task.category)) return '카테고리 또는 프로젝트를 선택하세요.';
  return null;
}

/** The task with a new 상태 (WI-03): 완료 notes when, and leaving 완료 clears it. Null when nothing changes. */
export function withStatus(task, status, at) {
  if (task.status === status) return null;
  return { ...task, status, doneAt: status === 'done' ? at : null };
}

/**
 * The task moved into `project`, or out of its project (`null`) into that project's top category with no 세부
 * 카테고리 (WI-02). It goes last in its new list. Null when nothing changes.
 */
export function movedTask(data, task, project) {
  if ((task.project ?? null) === (project ?? null)) return null;
  const siblings = data.tasks.filter((t) => t.id !== task.id && (t.project ?? null) === (project ?? null));
  if (project) return { ...task, project, category: null, order: nextOrder(siblings) };
  const from = data.projects.find((p) => p.key === task.project);
  return { ...task, project: null, category: from ? topCategory(data, from.category) : task.category, order: nextOrder(siblings) };
}

/** A task's 마감 on a new day, keeping a time it has (WI-02). */
export function dueOn(task, date) {
  return task.due && task.due.length > 10 ? `${date}${task.due.slice(10)}` : date;
}

/** Deleting a task for good, with its 보통 주 slots. */
export function deleteTaskPatch(data, id) {
  return { remove: { tasks: [id], slots: data.slots.filter((s) => s.item === id).map((s) => s.id) } };
}

// ---- routines

/** The level a routine shows: its own, or 쉼 while its project rests (RT-01). */
export const levelOf = (data, routine) => (restsWithProject(data, routine) ? 'rest' : routine.level);

/** 관리 › 루틴: the unarchived routines in the user's order. */
export function routineList(data) {
  return data.routines.filter((r) => !r.archived).sort(kept);
}

/** { weekly: '주 3회' | '주간 목표 없음', length: '한 회 30분' | '시간 미정' } */
export function routineAmount(routine) {
  return {
    weekly: routine.weeklyTarget ? `주 ${routine.weeklyTarget}회` : '주간 목표 없음',
    length: routine.minutes ? `한 회 ${duration(routine.minutes)}` : '시간 미정',
  };
}

/** One quarter hour longer or shorter (RT-03): a length off the grid goes to the nearest quarter that way; 15분 to 24시간. */
export function stepLength(minutes, up) {
  const m = minutes ?? 30;
  const next = up ? Math.floor(m / 15) * 15 + 15 : Math.ceil(m / 15) * 15 - 15;
  return Math.min(DAY, Math.max(15, next));
}

/** 최소 within 0..the weekly target; 0 is none (RT-02). */
export function clampMinimum(minimum, target) {
  return minimum == null || target === 0 ? null : Math.min(Math.max(0, minimum), target) || null;
}

export function newRoutine(data, fields, at) {
  return {
    key: newId('r'), title: '', notes: '', category: null, project: null, level: 'maintain', minutes: 30, weeklyTarget: 3,
    minimumCount: null, availability: { kind: 'usualSlots' }, archived: false, ...fields, order: nextOrder(data.routines), createdAt: at,
  };
}

/** Why `routine` cannot be saved, or null. A routine in a project takes the project's category. */
export function routineProblem(data, routine) {
  if (!routine.title.trim()) return '루틴 이름을 입력해 주세요.';
  const before = data.routines.find((r) => r.key === routine.key);
  if (!categoryOf(data, routine.category)) return '루틴에 카테고리를 지정하세요.';
  if (before?.category !== routine.category && !isOpenCategory(data, routine.category)) return '사용 중인 카테고리를 선택하세요.';
  if (routine.minutes != null && routine.minutes < 15) return '한 회 시간은 최소 15분이에요.';
  return availabilityProblem(routine.availability);
}

/**
 * The routine as saved: the title trimmed, a project's category, 최소 kept only at 집중 or 유지 and within the target,
 * and a stored level left as it was while its project rests (the level is locked then).
 */
export function savedRoutine(data, routine) {
  const project = routine.project && data.projects.find((p) => p.key === routine.project);
  const before = data.routines.find((r) => r.key === routine.key);
  const level = restsWithProject(data, routine) && before ? before.level : routine.level;
  return {
    ...routine, title: routine.title.trim(), category: project ? project.category : routine.category, level,
    minimumCount: level === 'rest' ? null : clampMinimum(routine.minimumCount, routine.weeklyTarget),
  };
}

export function restoreRoutineRefusal(data, routine) {
  return isOpenCategory(data, routine.category) ? null : '루틴에 연결된 카테고리를 먼저 복원해 주세요.';
}

/** Deleting an archived routine for good, with its 보통 주 slots. */
export function deleteRoutinePatch(data, key) {
  return { remove: { routines: [key], slots: data.slots.filter((s) => s.item === key).map((s) => s.id) } };
}

// ---- 할 수 있는 시간 (availability)

export const AVAILABILITY = [['usualSlots', '평소 칸만'], ['anytime', '언제든'], ['windows', '직접 정하기']];

/** The windows of an availability as rows of days with one span each: { days, start, end }. */
export function windowRows(availability) {
  if (availability?.kind !== 'windows') return [];
  const rows = new Map();
  for (const [day, spans] of Object.entries(availability.byDay)) {
    for (const [start, end] of spans) {
      const k = `${start}-${end}`;
      if (!rows.has(k)) rows.set(k, { days: [], start, end });
      rows.get(k).days.push(Number(day));
    }
  }
  return [...rows.values()].map((r) => ({ ...r, days: r.days.sort((a, b) => a - b) }))
    .sort((a, b) => a.days[0] - b.days[0] || a.start - b.start);
}

/** Rows back into an availability of windows. */
export function windowsOf(rows) {
  const byDay = {};
  for (const r of rows) for (const d of r.days) (byDay[d] ??= []).push([r.start, r.end]);
  for (const spans of Object.values(byDay)) spans.sort((a, b) => a[0] - b[0]);
  return { kind: 'windows', byDay };
}

export function availabilityProblem(availability) {
  if (availability.kind !== 'windows') return null;
  const rows = windowRows(availability);
  if (!rows.length) return '할 수 있는 시간을 하나 이상 선택하세요.';
  return rows.every((r) => r.start < r.end) ? null : '끝나는 시간은 시작 시간 뒤로 정해 주세요.';
}

// ---- 보호 일정 (life)

export const isSleep = (f) => f.title.trim() === '수면';
const NOON = 720;

/**
 * The days a 보호 일정 is shown on. A 수면 is read by the night it starts: one that starts after midnight and before
 * noon belongs to the night before (RL-01), so its stored days are one later than the days shown.
 */
export function shownDays(f) {
  return isSleep(f) && f.start < NOON ? f.days.map((d) => (d + 6) % 7).sort((a, b) => a - b) : [...f.days];
}

/** 관리 › 보호 일정: 고정 and 유동 (`need` set) apart; 수면 first in each, by its first night from Sunday; then by start. */
export function lifeList(data) {
  const night = (f) => Math.min(...shownDays(f).map((d) => (d + 1) % 7));
  const order = (a, b) => Number(isSleep(b)) - Number(isSleep(a)) || (isSleep(a) && isSleep(b) ? night(a) - night(b) : 0)
    || a.start - b.start || a.title.localeCompare(b.title, 'ko') || a.id.localeCompare(b.id);
  return { fixed: data.life.filter((f) => f.need == null).sort(order), flexible: data.life.filter((f) => f.need != null).sort(order) };
}

/** What a 보호 일정's row says: { days, time, period }; `period` is null without dates. */
export function lifeText(f, today) {
  const days = isSleep(f) ? sleepDaysText(shownDays(f)) : daysText(f.days);
  const span = `${clock(f.start)}–${clock(f.end % DAY)}`;
  const time = f.need == null ? span
    : f.start === 0 && f.end === DAY ? `하루 중 어딘가 약 ${duration(f.need)}` : `${span} 사이 약 ${duration(f.need)}`;
  const period = f.from && f.to ? `${dateText(f.from, today)}부터 ${dateText(f.to, today)}까지`
    : f.from ? `${dateText(f.from, today)}부터` : f.to ? `${dateText(f.to, today)}까지` : null;
  return { days, time, period };
}

/** The editor's draft of a stored item, or of a new one. Times are clock minutes 0..1425; `band` is a 유동 시간대. */
export function lifeDraft(f = null) {
  if (!f) {
    return { title: '', days: [...DAY_NAMES.keys()], flexible: false, band: false, start: 9 * 60, end: 10 * 60, need: 60, travelBefore: 0, travelAfter: 0, from: null, to: null, category: null, project: null };
  }
  const whole = f.need != null && f.start === 0 && f.end === DAY;
  return {
    title: f.title, days: shownDays(f), flexible: f.need != null, band: f.need != null && !whole,
    start: whole ? 9 * 60 : f.start, end: whole ? 9 * 60 + f.need : f.end === DAY ? DAY : f.end % DAY, need: f.need ?? Math.max(15, f.end - f.start),
    travelBefore: f.travelBefore, travelAfter: f.travelAfter, from: f.from, to: f.to, category: f.category, project: f.project,
  };
}

/** The stored item of a draft. An end at or before the start runs into the next day; 유동 without 시간대 keeps the whole day. */
export function lifeOf(draft, id) {
  const sleep = draft.title.trim() === '수면';
  const wholeDay = draft.flexible && !sleep && !draft.band;
  const start = wholeDay ? 0 : draft.start;
  const end = wholeDay ? DAY : draft.end <= draft.start ? draft.end + DAY : draft.end;
  const days = sleep && start < NOON ? draft.days.map((d) => (d + 1) % 7) : draft.days;
  const travels = !sleep && !draft.flexible;
  return {
    id, title: draft.title.trim(), days: [...days].sort((a, b) => a - b), start, end, need: draft.flexible ? draft.need : null,
    from: sleep ? null : draft.from, to: sleep ? null : draft.to,
    travelBefore: travels ? draft.travelBefore : 0, travelAfter: travels ? draft.travelAfter : 0,
    category: draft.category, project: draft.project,
  };
}

const sleepNights = (life) => new Set(life.filter(isSleep).flatMap(shownDays));

/** Why a change that leaves `after` in place of `before` is refused: a night that had 수면 would have none (RL-01). */
export function sleepRefusal(before, after) {
  const now = sleepNights(after);
  const lost = [...sleepNights(before)].filter((d) => !now.has(d));
  if (!lost.length) return null;
  return `${lost.length === 7 ? '매일' : `${sleepDaysText(lost)}에`} 잠드는 시간이 사라집니다. 해당 요일을 다른 수면 시간에 먼저 추가하세요.`;
}

/** Why the draft cannot be saved over `data.life`, or null. */
export function lifeProblem(data, draft, id) {
  if (!draft.title.trim()) return '이름을 입력해 주세요.';
  if (!draft.days.length) return '요일을 하나 이상 선택하세요.';
  const f = lifeOf(draft, id);
  if (f.need == null && draft.start === draft.end) return '시작과 종료 시간을 서로 다르게 정하세요.';
  if (f.need != null && f.need > f.end - f.start) return '필요한 시간보다 넓은 시간대를 골라 주세요.';
  if (f.from && f.to && f.from > f.to) return '끝나는 날짜를 시작 날짜보다 이르게 정할 수 없어요.';
  const after = data.life.some((x) => x.id === id) ? data.life.map((x) => (x.id === id ? f : x)) : [...data.life, f];
  return sleepRefusal(data.life, after);
}

/** What a save drops from a stored item, said before it is saved, or null. */
export function lifeDropNote(stored, draft) {
  if (!stored) return null;
  const f = lifeOf(draft, stored.id);
  const travel = stored.travelBefore + stored.travelAfter > 0 && f.travelBefore + f.travelAfter === 0;
  const period = (stored.from || stored.to) && !f.from && !f.to && isSleep(f);
  return travel && period ? '저장하면 이동 시간과 기간이 빠져요.' : travel ? '저장하면 이동 시간이 빠져요.' : period ? '저장하면 기간이 빠져요.' : null;
}

// ---- first run

export const SUGGESTED_CATEGORIES = ['학업', '일·커리어', '건강', '관계', '가족·돌봄', '재정', '취미·여가'];

/**
 * What the guided first run writes, in one patch: the categories in the order picked with the presets in order, 수면
 * per group of nights, the other 보호 일정, routines (유지, 시간 미정 as in the app's first run), and projects (유지).
 * Items name their category by its name in the draft.
 */
export function startPatch(draft, at) {
  const categories = draft.categories.map((name, order) => ({
    key: newId('c'), name, color: PALETTE[order] ?? null, parent: null, archived: false, order, createdAt: at,
  }));
  const keyOf = (name) => categories.find((c) => c.name === name)?.key ?? categories[0]?.key ?? null;
  const life = [
    ...draft.sleep.filter((s) => s.nights.length).map((s) => ({ title: '수면', days: s.nights, start: s.start, end: s.end })),
    ...draft.life,
  ].map((x) => lifeOf({ ...lifeDraft(), ...x }, newId('l')));
  const routines = draft.routines.map((r, order) => ({
    key: newId('r'), title: r.title, notes: '', category: keyOf(r.category), project: null, level: 'maintain', minutes: null,
    weeklyTarget: r.weeklyTarget, minimumCount: r.minimumCount ?? null, availability: { kind: 'usualSlots' }, archived: false, order, createdAt: at,
  }));
  const projects = draft.projects.map((p, order) => ({
    key: newId('p'), title: p.title, notes: '', category: keyOf(p.category), status: 'maintain', due: null,
    availability: { kind: 'usualSlots' }, archived: false, order, createdAt: at,
  }));
  const put = { categories, life, routines, projects };
  for (const k of Object.keys(put)) if (!put[k].length) delete put[k];
  return { put };
}

// ---- 변경 기록

/** The newest `count` entries of the change log. */
export function logPage(changelog, count) {
  return [...changelog].sort((a, b) => b.seq - a.seq).slice(0, count);
}
