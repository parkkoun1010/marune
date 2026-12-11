// The rules of 관리 that need no screen: what each list shows, in which order and words, what a change writes (one
// patch for store.write, core/patch.js), and the sentence that says why a change is refused. Pure: no DOM, no store.

import { PALETTE, PROJECT_LEVELS, TASK_STATUSES, isSubCategory, newId, topCategory } from '../../core/model.js';
import { DAY, DAY_NAMES, addDays, clock, dateKey, daysBetween, duration, stamp } from '../../core/time.js';
import { cancelPlansOf } from '../../core/week.js';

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

/** 매일, 평일, 주말, or the days Monday first ("월·수·금"), as iOS's weekdayLabel. */
export function daysText(days) {
  const set = new Set(days);
  if (set.size === 7) return '매일';
  if (set.size === 5 && [0, 1, 2, 3, 4].every((d) => set.has(d))) return '평일';
  if (set.size === 2 && set.has(5) && set.has(6)) return '주말';
  return [...set].sort((a, b) => a - b).map((d) => LETTERS[d]).join('·');
}

/** A sleep's days, the nights it starts, Sunday first ("일·월·화·수·목"), and never 평일 or 주말 (iOS's sleepDayLabel). */
export function sleepDaysText(days) {
  const set = new Set(days);
  return set.size === 7 ? '매일' : [6, 0, 1, 2, 3, 4, 5].filter((d) => set.has(d)).map((d) => LETTERS[d]).join('·');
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

/** The deadline as one line, as iOS's ProjectDeadlineText: '12월 15일까지 · 24일 남음'. */
export function deadlineLine(due, today, counts = true) {
  const { date, left } = deadlineText(due, today, counts);
  return left ? `${date} · ${left}` : date;
}

/** An 일정's time, as iOS's ProjectItemPresentation: '11월 25일 14:00–15:00', the end's date too when it is another day. */
export function eventTimeText(event, today) {
  const day = (s) => dateText(s.slice(0, 10), today);
  const start = `${day(event.start)} ${event.start.slice(11, 16)}`;
  return event.start.slice(0, 10) === event.end.slice(0, 10)
    ? `${start}–${event.end.slice(11, 16)}` : `${start}–${day(event.end)} ${event.end.slice(11, 16)}`;
}

/** A start as iOS's Date.formatted(date: .abbreviated, time: .shortened) reads in Korean: '2026년 12월 8일 오후 2:00'. */
export function blockStartText(value) {
  const [y, m, d] = value.slice(0, 10).split('-').map(Number);
  const hour = Number(value.slice(11, 13));
  return `${y}년 ${m}월 ${d}일 ${hour < 12 ? '오전' : '오후'} ${hour % 12 || 12}:${value.slice(14, 16)}`;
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

// ---- categories

export const topCategories = (data, archived = false) =>
  data.categories.filter((c) => !isSubCategory(c) && c.archived === archived).sort(kept);

/** The 세부 카테고리 of the 카테고리 `parent`, or with `parent` null the ones that have no 카테고리 (C18). */
export const subCategories = (data, parent, archived = false) =>
  data.categories.filter((c) => isSubCategory(c) && (c.parent ?? null) === parent && c.archived === archived).sort(kept);

const categoryOf = (data, key) => data.categories.find((c) => c.key === key) ?? null;

/** The top category an item belongs to. Archived ones draw no color; one with no icon a circle, as on iOS. */
export function categoryLook(data, key) {
  const top = categoryOf(data, topCategory(data, key));
  return top ? { key: top.key, name: top.name, color: top.archived ? null : top.color, icon: top.icon ?? 'circle' }
    : { key: null, name: null, color: null, icon: null };
}

/**
 * The 세부 카테고리 menu of an item in category `key` (iOS's ProjectActivityCategoryMenu): the active ones of its
 * category in order, then the one it keeps when that was archived, which it may keep. `value` is what the row says,
 * `current` the 세부 카테고리 it has, and `shown` whether the row is there at all.
 */
export function subMenu(data, key) {
  const top = topCategory(data, key);
  const own = key && key !== top ? categoryOf(data, key) : null;
  const active = top ? subCategories(data, top) : [];
  const choices = active.map((c) => [c.key, c.name]);
  if (own && !active.some((c) => c.key === own.key)) choices.push([own.key, `${own.name} · 보관됨`]);
  const value = choices.find(([k]) => k === own?.key)?.[1] ?? own?.name ?? '없음';
  return { top, choices, value, current: own?.key ?? null, shown: active.length > 0 || own != null };
}

/**
 * Whether `key` names a category an item may newly take: it exists, neither it nor its parent is archived, and it
 * is no 세부 카테고리 without a 카테고리.
 */
export function isOpenCategory(data, key) {
  const c = categoryOf(data, key);
  return !!c && !c.archived && (c.parent == null ? !c.sub : categoryOf(data, c.parent)?.archived === false);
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

/** A new 카테고리, or 세부 카테고리 (under `parent`, or `sub` with none), last in its list. */
export function newCategory(data, { name, color = null, icon = null, parent = null, sub = parent != null }, at) {
  const siblings = data.categories.filter((c) => isSubCategory(c) === sub && (c.parent ?? null) === parent);
  return { key: newId('c'), name: name.trim(), color: sub ? null : color, ...(!sub && icon ? { icon } : {}),
    parent, ...(sub && parent == null ? { sub: true } : {}), archived: false, order: nextOrder(siblings), createdAt: at };
}

/** How many projects, standalone tasks, and routines name the 세부 카테고리 `key`, finished or not. */
export function subUsage(data, key) {
  const named = (d) => d.category === key;
  return { projects: data.projects.filter(named).length, tasks: data.tasks.filter((t) => t.project == null && named(t)).length,
    routines: data.routines.filter(named).length };
}

/**
 * Why the 세부 카테고리 `key` cannot move to the 카테고리 `parent` (null for none), or null (iOS's
 * updateActivityCategory): an item that names it keeps the 카테고리 it has, so any item holds the move back.
 */
export function subMoveRefusal(data, key, parent) {
  if ((categoryOf(data, key).parent ?? null) === (parent ?? null)) return null;
  if (parent != null && categoryOf(data, parent)?.archived) return '보관된 카테고리에는 세부 카테고리를 둘 수 없어요. 카테고리를 먼저 복원해 주세요.';
  const { projects, tasks, routines } = subUsage(data, key);
  if (projects + tasks > 0) {
    return `이 세부 카테고리를 옮기면 연결된 프로젝트 ${projects}개, 할 일 ${tasks}개, 루틴 ${routines}개의 카테고리와 맞지 않아요. 먼저 다른 세부 카테고리로 옮겨 주세요.`;
  }
  return routines > 0 ? `이 세부 카테고리를 옮기면 연결된 루틴 ${routines}개의 카테고리와 맞지 않아요. 루틴을 먼저 다른 세부 카테고리로 옮겨 주세요.` : null;
}

/**
 * The patch that saves the 세부 카테고리 `key` as `name` under `parent` (null for none); check subMoveRefusal first.
 * A move puts it last among the active ones there and closes the gap it leaves, as iOS does. A 보호 일정, 일정, 메모,
 * or record that names it stays in the 카테고리 it had, as iOS keeps their 카테고리 apart from the 세부 카테고리.
 */
export function subPatch(data, key, { name, parent }) {
  const c = categoryOf(data, key);
  const from = c.parent ?? null;
  const to = parent ?? null;
  if (from === to) return { put: { categories: [{ ...c, name: name.trim() }] } };
  const { sub: _, ...rest } = c;
  const moved = { ...rest, name: name.trim(), parent: to, ...(to == null ? { sub: true } : {}),
    order: c.archived ? c.order : nextOrder(subCategories(data, to)) };
  const gap = c.archived ? [] : subCategories(data, from).filter((s) => s.key !== key)
    .map((s, order) => (s.order === order ? null : { ...s, order })).filter(Boolean);
  const put = from == null ? {} : recategorized(usersOf(data, new Set([key])), from);
  return { put: { ...put, categories: [moved, ...gap] } };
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

/** Whether an item's category is in the 카테고리 `top`, itself or one of its 세부 카테고리. */
const inArea = (data, top) => (d) => d.category != null && topCategory(data, d.category) === top;

/** Why `key` cannot be archived now, in iOS's words (LS-02), or null. */
export function archiveRefusal(data, key) {
  const c = categoryOf(data, key);
  if (isSubCategory(c)) {
    const named = (d) => d.category === key;
    const projects = data.projects.filter((p) => named(p) && openProject(p)).length;
    const tasks = data.tasks.filter((t) => t.project == null && named(t) && openTask(t)).length;
    const routines = data.routines.filter((r) => named(r) && openRoutine(r)).length;
    if (projects + tasks > 0) {
      return `이 세부 카테고리를 쓰는 프로젝트 ${projects}개, 할 일 ${tasks}개, 루틴 ${routines}개가 있어요. 먼저 다른 세부 카테고리로 옮기거나 끝내 주세요.`;
    }
    return routines > 0 ? `이 세부 카테고리를 쓰는 루틴이 ${routines}개 있어요. 루틴을 먼저 다른 세부 카테고리로 옮기거나 보관해 주세요.` : null;
  }
  // A 카테고리 is held by any project not archived, a finished one too, as on iOS.
  const within = inArea(data, key);
  const subs = subCategories(data, key).length;
  const projects = data.projects.filter((p) => within(p) && !p.archived).length;
  const routines = data.routines.filter((r) => within(r) && openRoutine(r)).length;
  const tasks = data.tasks.filter((t) => t.project == null && within(t) && openTask(t)).length;
  if (subs + projects + routines + tasks === 0) return null;
  return `이 카테고리에 세부 카테고리 ${subs}개, 프로젝트 ${projects}개, 루틴 ${routines}개, 할 일 ${tasks}개가 남아 있어요. 먼저 다른 카테고리로 옮기거나 끝내 주세요.`;
}

/** Why an archived category cannot come back now, or null. */
export function restoreRefusal(data, key) {
  const c = categoryOf(data, key);
  return c.parent != null && categoryOf(data, c.parent)?.archived
    ? '이 세부 카테고리가 속한 카테고리가 보관돼 있어요. 그 카테고리를 먼저 복원해 주세요.' : null;
}

/** The category brought back, last among the active ones of its list; a 카테고리 with no color takes a free preset (LS-01). */
export function restoredCategory(data, c) {
  const sub = isSubCategory(c);
  return { ...c, archived: false, order: nextOrder(sub ? subCategories(data, c.parent ?? null) : topCategories(data)),
    color: !sub && c.color == null ? nextColor(data) : c.color };
}

/** What a 보관함 row says a 카테고리 or 세부 카테고리 holds, finished or not, in iOS's words. */
export function archivedCategoryLine(data, c) {
  if (isSubCategory(c)) {
    const { projects, tasks, routines } = subUsage(data, c.key);
    return projects === 0 && tasks === 0 ? `연결 루틴 ${routines}` : `연결 프로젝트 ${projects} · 할 일 ${tasks} · 루틴 ${routines}`;
  }
  const within = inArea(data, c.key);
  return `세부 카테고리 ${data.categories.filter((s) => s.parent === c.key).length} · 프로젝트 ${data.projects.filter(within).length}`
    + ` · 루틴 ${data.routines.filter(within).length} · 할 일 ${data.tasks.filter((t) => t.project == null && within(t)).length}`;
}

const byTitle = (a, b) => a.title.localeCompare(b.title, 'ko', { numeric: true }) || String(a.key).localeCompare(String(b.key));

/**
 * What deleting the archived 카테고리 `key` does (iOS's deletion review): the projects, routines, and standalone tasks
 * that name it move to one of `targets` (`movable` in all), the 일정 with no project and the 메모 that name it let it
 * go (`detached`), and its 세부 카테고리 stay as categories with what they hold (`subs`, C37).
 */
export function deleteImpact(data, key) {
  const named = (d) => d.category === key;
  const row = (kind) => (d) => ({ kind, key: idOf(d), title: d.title, archived: d.archived === true });
  const projects = data.projects.filter(named).map(row('project')).sort(byTitle);
  const routines = data.routines.filter(named).map(row('routine')).sort(byTitle);
  const tasks = data.tasks.filter((t) => t.project == null && named(t)).map(row('task')).sort(byTitle);
  const hasProject = (e) => e.project != null && data.projects.some((p) => p.key === e.project);
  const detached = data.events.filter((e) => named(e) && !hasProject(e)).length + data.memos.filter(named).length;
  return { projects, routines, tasks, movable: projects.length + routines.length + tasks.length, detached,
    subs: data.categories.filter((c) => c.parent === key).sort(kept), targets: topCategories(data).filter((c) => c.key !== key) };
}

/**
 * The patch that deletes the archived 카테고리 `key` (LS-02, iOS's reassignDependentsAndDeleteLifeArea). What names it
 * moves to `target`, and so do its 보호 일정 and records; with nothing to move they keep no category. An 일정 follows
 * its project, and one with none, like a 메모, lets the category go. Decided 2026-12-09: its 세부 카테고리 are not
 * deleted; each becomes a category of its own, in the deleted one's color and icon, after the others, still archived.
 */
export function deletePatch(data, key, target) {
  const top = categoryOf(data, key);
  const { movable, subs, targets } = deleteImpact(data, key);
  if (movable > 0 && !targets.some((c) => c.key === target)) throw new Error('a kept category is needed');
  const to = movable > 0 ? target : null;
  const named = (d) => d.category === key;
  const projectCategory = (p) => (p.category === key ? to : p.category);
  const events = data.events.filter(named).map((e) => {
    const project = e.project == null ? null : data.projects.find((p) => p.key === e.project);
    return { ...e, category: project ? projectCategory(project) : null };
  });
  const put = recategorized({ items: {
    projects: data.projects.filter(named), routines: data.routines.filter(named),
    tasks: data.tasks.filter((t) => t.project == null && named(t)), life: data.life.filter(named),
  }, records: data.records.filter(named) }, to);
  const memos = data.memos.filter(named);
  if (memos.length) put.memos = memos.map((m) => ({ ...m, category: null }));
  if (events.length) put.events = events;
  const order = nextOrder(data.categories.filter((c) => !isSubCategory(c) && c.key !== key));
  if (subs.length) {
    put.categories = subs.map((s, i) => ({ ...s, parent: null, color: top.color, ...(top.icon ? { icon: top.icon } : {}), order: order + i }));
  }
  return { put, remove: { categories: [key] } };
}

/** The patch that deletes the 세부 카테고리 `key`: what used it keeps its 카테고리, or none when it had none. */
export function deleteSubPatch(data, key) {
  const parent = categoryOf(data, key).parent ?? null;
  return { put: recategorized(usersOf(data, new Set([key])), parent), remove: { categories: [key] } };
}

const listed = (a, b) => (a.order ?? 0) - (b.order ?? 0) || (a.title < b.title ? -1 : a.title > b.title ? 1 : 0)
  || String(idOf(a)).localeCompare(String(idOf(b)));

/**
 * What 관리 › 카테고리 lists under the 카테고리 `top` (iOS's CategoryItemListingCalculator): its projects, standalone
 * tasks, and routines, each kind in order, under their active 세부 카테고리 when they have one. A finished item (완료 or
 * 보관됨) is listed only with `showsFinished`; a task on hold says 보류 and is listed. `counts` follow what is listed,
 * and `empty` is what the 카테고리 says when it lists nothing.
 */
export function categoryListing(data, top, showsFinished = false) {
  const subs = subCategories(data, top);
  const nested = new Set(subs.map((s) => s.key));
  const within = inArea(data, top);
  const rows = [
    ...data.projects.filter(within).sort(listed).map((p) => {
      const badge = p.archived ? '보관됨' : p.status === 'done' ? '완료' : null;
      return { kind: 'project', id: p.key, title: p.title, category: p.category, badge, finished: badge != null,
        detail: `할 일 ${data.tasks.filter((t) => t.project === p.key && t.status !== 'hold').length}개` };
    }),
    ...data.tasks.filter((t) => t.project == null && within(t)).sort(listed).map((t) => ({
      kind: 'task', id: t.id, title: t.title, category: t.category, detail: null,
      badge: t.status === 'done' ? '완료' : t.status === 'hold' ? '보류' : null, finished: t.status === 'done',
    })),
    ...data.routines.filter(within).sort(listed).map((r) => ({
      kind: 'routine', id: r.key, title: r.title, category: r.category, badge: r.archived ? '보관됨' : null, finished: r.archived,
      detail: `${r.weeklyTarget === 0 ? '주간 목표 없음' : `주 ${r.weeklyTarget}회`} · ${r.minutes != null ? `${r.minutes}분` : '시간 미정'}`,
    })),
  ];
  const shown = (list) => (showsFinished ? list : list.filter((r) => !r.finished));
  const items = shown(rows.filter((r) => !nested.has(r.category)));
  const groups = subs.map((sub) => ({ sub, items: shown(rows.filter((r) => r.category === sub.key)) }));
  const all = [...items, ...groups.flatMap((g) => g.items)];
  const hidden = showsFinished ? 0 : rows.filter((r) => r.finished).length;
  const count = (kind) => all.filter((r) => r.kind === kind).length;
  return {
    items, groups, counts: { subs: subs.length, projects: count('project'), tasks: count('task'), routines: count('routine') },
    empty: all.length ? null : hidden > 0 ? { kind: 'allFinished', count: hidden } : subs.length ? null : { kind: 'noItems' },
  };
}

/** The projects and routines with no 카테고리 (iOS's LifeAreaResolution): the current ones, then the archived ones. */
export function unresolvedItems(data) {
  const none = (d) => topCategory(data, d.category) == null;
  const row = (kind) => (d) => ({ kind, key: d.key, title: d.title, archived: d.archived });
  const rows = [...data.projects.filter(none).map(row('project')).sort(byTitle), ...data.routines.filter(none).map(row('routine')).sort(byTitle)];
  return { active: rows.filter((r) => !r.archived), archived: rows.filter((r) => r.archived) };
}

/** The patch that gives each item with no 카테고리 the one `picks` names for `kind:key`; throws if one has none. */
export function resolvePatch(data, picks) {
  const open = new Set(topCategories(data).map((c) => c.key));
  const { active, archived } = unresolvedItems(data);
  const put = {};
  for (const item of [...active, ...archived]) {
    const to = picks[`${item.kind}:${item.key}`];
    if (!open.has(to)) throw new Error('every item needs an active 카테고리');
    const collection = item.kind === 'project' ? 'projects' : 'routines';
    (put[collection] ??= []).push({ ...data[collection].find((d) => d.key === item.key), category: to });
  }
  return { put };
}

/** The patch that moves the doc at `from` in `list` (its shown order) to `to`, renumbering the list; null if it stays. */
export function moveTo(collection, list, from, to) {
  if (from === to || from < 0 || to < 0 || from >= list.length || to >= list.length) return null;
  const next = [...list];
  next.splice(to, 0, ...next.splice(from, 1));
  return { put: { [collection]: next.map((d, order) => (d.order === order ? null : { ...d, order })).filter(Boolean) } };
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

/**
 * A project's tasks in their order, with how many are done and whether a 핵심 할 일 is left: one 시작 전 or 진행 중, as
 * iOS counts (보류 is set aside, not left).
 */
export function projectTasks(data, key) {
  const list = data.tasks.filter((t) => t.project === key).sort(kept);
  return { list, done: list.filter((t) => t.status === 'done').length, total: list.length,
    criticalLeft: list.some((t) => t.critical && (t.status === 'todo' || t.status === 'doing')) };
}

/** A project's 일정 (일정 made in it), by start. */
export const projectEvents = (data, key) => data.events.filter((e) => e.project === key)
  .sort((a, b) => (a.start < b.start ? -1 : a.start > b.start ? 1 : 0));

/** A project's 분류 (iOS's ProjectLevel): 반드시 or 여유 for a 집중 or 유지 project that stores one, else its status. */
export function projectLevel(p) {
  return (p.status === 'focus' || p.status === 'maintain') && (p.level === 'required' || p.level === 'optional') ? p.level : p.status;
}

const LEVEL_STATUS = { required: 'focus', focus: 'focus', maintain: 'maintain', optional: 'maintain', hold: 'hold', done: 'done' };

/** The project at `level`: 반드시 is stored as 집중 and 여유 as 유지, with `level` saying which. Null when nothing changes. */
export function withLevel(p, level) {
  if (projectLevel(p) === level) return null;
  return { ...p, status: LEVEL_STATUS[level], level: level === 'required' || level === 'optional' ? level : null };
}

/** How a picker names a project (iOS's pickerTitle): its title, with · 완료 or · 보관됨 when it could not be picked anew. */
export const pickerTitle = (p) => (p.archived ? `${p.title} · 보관됨` : p.status === 'done' ? `${p.title} · 완료` : p.title);

/** 보관함's line under a project: '공부 · 유지 · 할 일 3개'. */
export function archiveLine(data, p) {
  return `${categoryLook(data, p.category).name ?? '미지정'} · ${PROJECT_LEVELS[projectLevel(p)]} · 할 일 ${projectTasks(data, p.key).total}개`;
}

/** The project out of 보관함, last among the unarchived projects of its status (iOS restores to the end of its group). */
export function restoredProject(data, p) {
  const group = data.projects.filter((x) => !x.archived && x.key !== p.key && x.status === p.status);
  return { ...p, archived: false, order: nextOrder(group) };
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
    key: newId('p'), title: '', notes: '', category: null, status: 'maintain', level: null, due: null, availability: { kind: 'anytime' },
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
  return isOpenCategory(data, project.category) ? null : '프로젝트의 카테고리가 보관돼 있어요. 카테고리를 먼저 복원해 주세요.';
}

/**
 * Deleting a project for good at `now` (a stamp): its tasks and its 보통 주 slots go, the plans of both that have not
 * started are cancelled, and its routines and 보호 일정 stay unlinked.
 */
export function deleteProjectPatch(data, key, now) {
  const tasks = data.tasks.filter((t) => t.project === key).map((t) => t.id);
  const gone = new Set([key, ...tasks]);
  const unlink = (d) => ({ ...d, project: null });
  const put = {};
  const routines = data.routines.filter((r) => r.project === key).map(unlink);
  const life = data.life.filter((f) => f.project === key).map(unlink);
  const weeks = cancelPlansOf(data, [...gone], now);
  if (routines.length) put.routines = routines;
  if (life.length) put.life = life;
  if (weeks.length) put.weeks = weeks;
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
  // An archived project's detail still opens from a block, and its + stays, as on iOS, whose store refuses this (W25).
  if (data.projects.find((p) => p.key === task.project)?.archived) return '보관된 프로젝트의 할 일은 바꿀 수 없어요. 프로젝트를 먼저 복원해 주세요.';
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

/** Deleting a task for good at `now` (a stamp), with its 보통 주 slots; its plans that have not started are cancelled. */
export function deleteTaskPatch(data, id, now) {
  const weeks = cancelPlansOf(data, [id], now);
  return { put: weeks.length ? { weeks } : {}, remove: { tasks: [id], slots: data.slots.filter((s) => s.item === id).map((s) => s.id) } };
}

/** The words under a project's 할 일 (iOS's ProjectStepRow): 할 일, its 상태 or '11월 21일 완료', and '예상 30분'. */
export function stepLine(task, today) {
  return ['할 일', task.status === 'done' && task.doneAt ? doneText(task.doneAt, today) : TASK_STATUSES[task.status],
    task.estimate != null ? `예상 ${task.estimate}분` : null].filter(Boolean);
}

/** The words under a row of 관리 › 할 일: its category, or 미지정, and its 상태. */
export const taskLine = (data, task) => [categoryLook(data, taskCategory(data, task)).name ?? '미지정', TASK_STATUSES[task.status]];

/**
 * The task as 할 일 편집 leaves it: the title trimmed, 0 or fewer minutes read as none. Null when the title is empty or
 * nothing changed.
 */
export function editedTask(task, { title, notes, estimate, critical }) {
  const next = { ...task, title: title.trim(), notes, estimate: estimate > 0 ? estimate : null, critical };
  if (!next.title) return null;
  return ['title', 'notes', 'estimate', 'critical'].some((k) => next[k] !== task[k]) ? next : null;
}

/** 예상 시간's choices: every quarter hour to 240분, and a stored length off that list where it falls. */
export function estimateChoices(value) {
  const quarters = Array.from({ length: 16 }, (_, i) => (i + 1) * 15);
  return value != null && !quarters.includes(value) ? [...quarters, value].sort((a, b) => a - b) : quarters;
}

/** A new task's 마감 from + 할 일: none ('none'), the end of a day ('date'), or a day and time ('exact'). */
export const taskDue = (mode, date, minute) => (mode === 'none' ? null : mode === 'date' ? date : stamp(date, minute));

/** The planned blocks of a task that have not ended at `now` (a stamp), by start: [{ id, start, end }] (iOS's futureBlocks). */
export function futureBlocks(data, id, now) {
  const out = [];
  for (const w of data.weeks) {
    for (const p of w.plans) {
      if (p.state !== 'planned' || (p.task !== id && p.item !== id)) continue;
      const day = addDays(w.week, p.day);
      const block = { id: p.id, start: stamp(day, p.start), end: stamp(day, p.end) };
      if (block.end > now) out.push(block);
    }
  }
  return out.sort((a, b) => (a.start < b.start ? -1 : a.start > b.start ? 1 : 0));
}

// ---- routines

/**
 * A routine's level in iOS's five words (PlanningLevel). `level` is its pace, the group of 관리 › 루틴: 반드시 is kept
 * as 집중 and 여유 as 유지, with `strength` saying which, so data stored before still reads as it did.
 */
export const ROUTINE_LEVEL_NAMES = { required: '반드시', focus: '집중', maintain: '유지', optional: '여유', rest: '쉼' };
const PACE = { required: 'focus', focus: 'focus', maintain: 'maintain', optional: 'maintain', rest: 'rest' };

/** A routine's own level, as stored (iOS's storedDefault). */
export const ownLevel = (routine) =>
  (routine.level !== 'rest' && (routine.strength === 'required' || routine.strength === 'optional') ? routine.strength : routine.level);

/** The level a routine shows: its own, or 쉼 while its project rests (RT-01). */
export const levelOf = (data, routine) => (restsWithProject(data, routine) ? 'rest' : ownLevel(routine));

/** 관리 › 루틴: the unarchived routines in the user's order. */
export function routineList(data) {
  return data.routines.filter((r) => !r.archived).sort(kept);
}

/** 관리 › 루틴's groups as iOS's PaceState: 집중, 유지, and 쉼, each shown when it has a routine, in the user's order. */
export function routineGroups(data) {
  const list = routineList(data);
  return [['focus', '집중'], ['maintain', '유지'], ['rest', '쉼']]
    .map(([pace, word]) => ({ pace, word, routines: list.filter((r) => r.level === pace) })).filter((g) => g.routines.length);
}

/** A routine's row, as iOS's RoutineRow: its level, '학업 / 시험' (or 미지정), '한 회 30분', and '주 3회'. */
export function routineFacts(data, routine) {
  const own = categoryOf(data, routine.category);
  const area = categoryOf(data, topCategory(data, routine.category))?.name ?? '미지정';
  return { level: ROUTINE_LEVEL_NAMES[levelOf(data, routine)], classification: own?.parent != null ? `${area} / ${own.name}` : area,
    ...routineAmount(routine) };
}

/** 보관함's line under a routine: its own level and its length, '유지 · 한 회 30분'. */
export const routineArchiveLine = (routine) => `${ROUTINE_LEVEL_NAMES[ownLevel(routine)]} · ${routineAmount(routine).length}`;

/** A routine's line in a project's detail, as iOS's routineDetail: '주 3회 · 한 회 30분' (the length in minutes). */
export const routineLine = (routine) =>
  `${routine.weeklyTarget ? `주 ${routine.weeklyTarget}회` : '주간 목표 없음'} · ${routine.minutes ? `한 회 ${routine.minutes}분` : '시간 미정'}`;

/** { weekly: '주 3회' | '주간 목표 없음', length: '한 회 90분' | '시간 미정' }, the length in minutes as iOS writes it. */
export function routineAmount(routine) {
  return {
    weekly: routine.weeklyTarget ? `주 ${routine.weeklyTarget}회` : '주간 목표 없음',
    length: routine.minutes != null ? `한 회 ${routine.minutes}분` : '시간 미정',
  };
}

/**
 * One quarter hour longer or shorter (RT-03): a length off the grid goes to the nearest quarter that way; 0 to 24시간,
 * as iOS's stepper, whose save then refuses 0분.
 */
export function stepLength(minutes, up) {
  const m = minutes ?? 30;
  const next = up ? Math.floor(m / 15) * 15 + 15 : Math.ceil(m / 15) * 15 - 15;
  return Math.min(DAY, Math.max(0, next));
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

/** Why `routine` cannot be saved, in iOS's words (RoutineErrorPresentation), or null. A category it keeps is not asked again. */
export function routineProblem(data, routine) {
  if (!routine.title.trim()) return '루틴 제목을 입력해 주세요.';
  if (routine.minutes != null && routine.minutes < 1) return '한 회 시간은 1분 이상이어야 해요.';
  const own = categoryOf(data, routine.category);
  if (!own) return '루틴에 카테고리를 하나 정해 주세요.';
  if (data.routines.find((r) => r.key === routine.key)?.category === routine.category) return null;
  if (categoryOf(data, topCategory(data, routine.category))?.archived) return '보관된 카테고리에는 루틴을 둘 수 없어요. 카테고리를 먼저 복원해 주세요.';
  return own.archived ? '보관된 세부 카테고리에는 루틴을 둘 수 없어요. 세부 카테고리를 먼저 복원해 주세요.' : null;
}

/** The category a routine takes from its project: the project's, or its 카테고리 when its 세부 카테고리 is archived (iOS). */
export function followedCategory(data, key) {
  const c = categoryOf(data, key);
  return c?.parent != null && c.archived ? c.parent : key;
}

/**
 * The routine as saved at `level` (반드시 to 쉼): the title trimmed, its project's category, 최소 kept only at 집중 or
 * 유지 and within the target, and last in its group when its pace changes. While its project rests the level is
 * locked: it keeps its own level and 최소 as stored, and a new one starts at 유지 with none (iOS's RoutineListViewModel).
 */
export function savedRoutine(data, routine, level = ownLevel(routine)) {
  const project = routine.project && data.projects.find((p) => p.key === routine.project);
  const before = data.routines.find((r) => r.key === routine.key);
  const base = { ...routine, title: routine.title.trim(), category: project?.category ? followedCategory(data, project.category) : routine.category };
  const doc = restsWithProject(data, routine)
    ? { ...base, level: before?.level ?? 'maintain', strength: before?.strength ?? null, minimumCount: before?.minimumCount ?? null }
    : { ...base, level: PACE[level], strength: level === 'required' || level === 'optional' ? level : null,
      minimumCount: level === 'focus' || level === 'maintain' ? clampMinimum(routine.minimumCount, routine.weeklyTarget) : null };
  if (before?.level === doc.level) return doc;
  return { ...doc, order: nextOrder(data.routines.filter((r) => !r.archived && r.key !== doc.key && r.level === doc.level)) };
}

/** + › 루틴 (iOS's canSubmitRoutine): a title, a 카테고리, and 최소 at most the 목표 횟수. */
export const directRoutineReady = (draft) => Boolean(draft.title.trim() && draft.category && (draft.minimum ?? 1) <= draft.desired);

/**
 * The routine + › 루틴 adds (iOS's submitRoutine): at 유지 and last in it, with its 목표 횟수, 최소, and length, no 메모,
 * and no 세부 카테고리 but its project's.
 */
export function directRoutine(data, draft, at) {
  const project = draft.project && data.projects.find((p) => p.key === draft.project);
  const doc = newRoutine(data, { title: draft.title.trim(), category: project?.category ? followedCategory(data, project.category) : draft.category,
    project: draft.project, minutes: draft.minutes, weeklyTarget: draft.desired, minimumCount: draft.minimum }, at);
  return { ...doc, order: nextOrder(data.routines.filter((r) => !r.archived && r.level === doc.level)) };
}

/** The routine out of 보관함, last among the unarchived routines of its level (iOS restores to the end of its group). */
export function restoredRoutine(data, routine) {
  const group = data.routines.filter((r) => !r.archived && r.key !== routine.key && r.level === routine.level);
  return { ...routine, archived: false, order: nextOrder(group) };
}

/** Why a routine cannot come out of 보관함, in iOS's words, or null. */
export function restoreRoutineRefusal(data, routine) {
  const own = categoryOf(data, routine.category);
  if (!own) return '루틴에 카테고리를 하나 정해 주세요.';
  if (categoryOf(data, topCategory(data, routine.category))?.archived) return '루틴의 카테고리가 보관돼 있어요. 카테고리를 먼저 복원해 주세요.';
  return own.archived ? '루틴의 세부 카테고리가 보관돼 있어요. 세부 카테고리를 먼저 복원해 주세요.' : null;
}

/** Deleting a routine for good at `now` (a stamp), with its 보통 주 slots; its plans that have not started are cancelled. */
export function deleteRoutinePatch(data, key, now) {
  const weeks = cancelPlansOf(data, [key], now);
  return { put: weeks.length ? { weeks } : {}, remove: { routines: [key], slots: data.slots.filter((s) => s.item === key).map((s) => s.id) } };
}

// ---- 할 수 있는 시간 (availability)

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

/**
 * 관리 › 보호 일정 as iOS's LifeFrameListPresentation: 고정 and 유동 (`need` set) apart; 수면 first in each, then by name
 * (code point order, as Swift compares), then by the first day shown (Monday first), the start, and the id.
 */
export function lifeList(data) {
  const before = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
  const order = (a, b) => Number(isSleep(b)) - Number(isSleep(a)) || before(a.title, b.title)
    || Math.min(...shownDays(a)) - Math.min(...shownDays(b)) || a.start - b.start || before(a.id, b.id);
  return { fixed: data.life.filter((f) => f.need == null).sort(order), flexible: data.life.filter((f) => f.need != null).sort(order) };
}

/** What a 보호 일정's row says, as iOS's: { days, time, period }; a 수면 adds its length, and `period` has no year. */
export function lifeText(f) {
  const days = isSleep(f) ? sleepDaysText(shownDays(f)) : daysText(f.days);
  const span = `${clock(f.start)}–${clock(f.end % DAY)}`;
  const time = f.need != null ? `${f.start === 0 && f.end === DAY ? '하루 중 어딘가' : `${span} 사이`} · 약 ${duration(f.need)}`
    : isSleep(f) ? `${span} · ${duration(f.end - f.start)}` : span;
  const day = (key) => `${Number(key.slice(5, 7))}월 ${Number(key.slice(8, 10))}일`;
  const period = f.from && f.to ? `${day(f.from)}~${day(f.to)}` : f.from ? `${day(f.from)}부터` : f.to ? `${day(f.to)}까지` : null;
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
  return `${lost.length === 7 ? '매일' : `${sleepDaysText(lost)}에`} 잠드는 수면이 없어져요. 그 요일을 먼저 다른 수면에 넣어 주세요.`;
}

// ---- 변경 기록

/** The newest `count` entries of the change log. */
export function logPage(changelog, count) {
  return [...changelog].sort((a, b) => b.seq - a.seq).slice(0, count);
}
