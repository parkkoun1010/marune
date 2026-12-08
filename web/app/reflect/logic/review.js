// What Reflect counts for a period (RF-01), on the iOS app's rules (AreaTimeShareCalculator,
// ReviewWorkCardsCalculator, ReviewPresentation): the period's blocks by 카테고리 against the 보통 주 and the plan, how
// each ended, the 루틴, 프로젝트, and 할 일 cards, and each item's plan and results. Pure: the same data, period, and
// now give the same answer.
//
// A block is a plan of a stored week that stands (or has a record), an 일정, or a record whose plan or 일정 is gone,
// read from the record's snapshot: anything planned, plus anything recorded. 보호 일정 never count.

import { itemOf, recordId, topCategory } from '../../../core/model.js';
import { NONE, readWeek } from '../../../core/week.js';
import { DAY, WEEK, addDays, dayKey, stamp, weekMinute } from '../../../core/time.js';
import { span } from './period.js';

/** The color of an archived 카테고리, one with no color, and 카테고리 없음 (Reflect's neutral, DESIGN.md). */
export const NEUTRAL = '#7A8CC4';
export const NONE_NAME = '카테고리 없음';

const ms = (value) => Date.parse(value);
const lengthOf = (start, end) => Math.round((ms(end) - ms(start)) / 60000);
const byOrder = (a, b) => (a.order ?? 0) - (b.order ?? 0) || String(a.createdAt ?? '').localeCompare(String(b.createdAt ?? ''));

/** The top 카테고리 a category key counts under, or NONE. */
function topOf(data, key) {
  const top = key == null ? null : topCategory(data, key);
  return top != null && data.categories.some((c) => c.key === top) ? top : NONE;
}

/** The category, project, and task of a routine, project, or task as it is now. */
function owner(data, found) {
  const { kind, item } = found;
  if (kind === 'task') {
    const project = item.project ? data.projects.find((p) => p.key === item.project) : null;
    return { category: project ? project.category : item.category, project: item.project ?? null, task: item.id };
  }
  if (kind === 'project') return { category: item.category, project: item.key, task: null };
  return { category: item.category, project: item.project ?? null, task: null };
}

/** How a block ended at `nowStamp`: its record's status, or 'unknown' once it ended, or 'ongoing' while it runs. */
function stateOf(record, start, end, nowStamp) {
  if (record) return record.status;
  if (end <= nowStamp) return 'unknown';
  return start <= nowStamp ? 'ongoing' : 'scheduled';
}

/** Every block that overlaps [from, to) (stamps), by start. */
export function blocksIn(data, from, to, nowStamp) {
  const records = new Map(data.records.map((r) => [r.id, r]));
  const out = [];
  const seen = new Set();
  const add = (b) => {
    seen.add(b.id);
    if (b.start < to && from < b.end) out.push({ ...b, minutes: lengthOf(b.start, b.end), state: stateOf(b.record, b.start, b.end, nowStamp) });
  };
  for (const doc of data.weeks) {
    if (`${dayKey(doc.week, 7)}T00:00` <= from || to <= `${doc.week}T00:00`) continue;
    for (const p of doc.plans) {
      const ref = { kind: 'block', id: p.id };
      const id = recordId(ref);
      const record = records.get(id) ?? null;
      if (p.state !== 'planned' && !record) continue;
      const found = itemOf(data, p.item);
      if (!found) continue; // read from its record below, when it has one
      const date = dayKey(doc.week, p.day);
      const o = owner(data, found);
      add({
        id, ref, title: found.item.title, item: p.item, kind: found.kind, task: p.task ?? o.task, project: o.project,
        category: topOf(data, o.category), start: stamp(date, p.start), end: stamp(date, p.end), record,
      });
    }
  }
  for (const e of data.events) {
    const ref = { kind: 'event', id: e.id };
    const id = recordId(ref);
    add({
      id, ref, title: e.title, item: null, kind: 'event', task: null, project: e.project ?? null,
      category: topOf(data, e.category), start: e.start, end: e.end, record: records.get(id) ?? null,
    });
  }
  for (const r of data.records) {
    if (seen.has(r.id)) continue;
    const found = r.item ? itemOf(data, r.item) : null;
    add({
      id: r.id, ref: r.ref, title: r.title, item: r.item, kind: r.ref.kind === 'event' ? 'event' : found?.kind ?? null,
      task: r.task, project: found ? owner(data, found).project : null, category: topOf(data, r.category),
      start: r.start, end: r.end, record: r,
    });
  }
  return out.sort((a, b) => (a.start < b.start ? -1 : a.start > b.start ? 1 : a.end < b.end ? -1 : a.end > b.end ? 1 : a.id < b.id ? -1 : 1));
}

/**
 * 한 것 of a block: 완료 at the minutes entered, or at its planned length when none were (the one place a plan stands in
 * for done time, and the screen says so); 일부 at its minutes; nothing for 못 함, 기록 없음, or one still running.
 */
export function doneMinutes(block) {
  if (block.state === 'done') return block.record.minutes ?? block.minutes;
  if (block.state === 'partial') return block.record.minutes ?? 0;
  return 0;
}

/**
 * Percents that sum to 100: every share floored, then the missing points to the largest remainders, the larger
 * minutes first on a tie and then the given order. All zeros when the total is zero.
 */
export function shares(minutes) {
  const total = minutes.reduce((a, m) => a + m, 0);
  if (total <= 0) return minutes.map(() => 0);
  const order = minutes.map((m, i) => i).sort((a, b) => minutes[b] - minutes[a] || a - b);
  const out = minutes.map((m) => Math.floor((m * 100) / total));
  const rest = (i) => (minutes[i] * 100) % total;
  const ranked = order.slice().sort((a, b) => rest(b) - rest(a) || order.indexOf(a) - order.indexOf(b));
  let missing = 100 - out.reduce((a, v) => a + v, 0);
  for (const i of ranked) {
    if (missing <= 0) break;
    out[i] += 1;
    missing -= 1;
  }
  return out;
}

/**
 * Minutes per top 카테고리 of the week's 보통 주, as Plan's 이번 주 맞추기 reads it (readWeek: the slots the week was
 * stamped from, of items that take part), counting a slot that starts before `nowStamp` while the week runs.
 */
export function usualMinutes(data, doc, nowStamp) {
  const cut = Math.min(WEEK, Math.max(0, weekMinute(doc.week, nowStamp)));
  const read = readWeek(data, doc, cut);
  const out = {};
  for (const b of read.usualWeek) {
    if (b.kind !== 'item' || b.day * DAY + b.start >= cut) continue;
    const key = read.info[b.key]?.category ?? NONE;
    out[key] = (out[key] ?? 0) + b.end - b.start;
  }
  return out;
}

/**
 * 카테고리별 시간: minutes and shares per top 카테고리 for 보통 주 (when `usual` is given), 계획, and 한 것. Rows are
 * the active 카테고리 in their order, an archived one with time, and 카테고리 없음 with time.
 */
export function categoryTime(data, blocks, usual = null) {
  const sum = { usual: usual ?? {}, plan: {}, done: {} };
  for (const b of blocks) {
    sum.plan[b.category] = (sum.plan[b.category] ?? 0) + b.minutes;
    sum.done[b.category] = (sum.done[b.category] ?? 0) + doneMinutes(b);
  }
  const has = (key) => ['usual', 'plan', 'done'].some((k) => (sum[k][key] ?? 0) > 0);
  const tops = data.categories.filter((c) => c.parent == null);
  const rows = [
    ...tops.filter((c) => !c.archived).sort(byOrder),
    ...tops.filter((c) => c.archived && has(c.key)).sort(byOrder),
  ].map((c) => ({ key: c.key, name: c.name, color: !c.archived && c.color ? c.color : NEUTRAL }));
  if (has(NONE)) rows.push({ key: NONE, name: NONE_NAME, color: NEUTRAL });
  const bases = usual ? ['usual', 'plan', 'done'] : ['plan', 'done'];
  const out = { bases, rows: rows.map((r) => ({ ...r, minutes: {}, percent: {}, empty: !has(r.key) })), totals: {}, bars: {} };
  for (const basis of bases) {
    const minutes = out.rows.map((r) => sum[basis][r.key] ?? 0);
    const percents = shares(minutes);
    out.rows.forEach((r, i) => { r.minutes[basis] = minutes[i]; r.percent[basis] = percents[i]; });
    out.totals[basis] = minutes.reduce((a, m) => a + m, 0);
    // A bar's parts in row order; neighboring neutral parts are one part.
    const segments = [];
    out.rows.forEach((r, i) => {
      if (!minutes[i]) return;
      const last = segments.at(-1);
      if (last && last.color === NEUTRAL && r.color === NEUTRAL) last.minutes += minutes[i];
      else segments.push({ key: r.key, color: r.color, minutes: minutes[i] });
    });
    out.bars[basis] = segments;
  }
  return out;
}

/** How the blocks ended: 완료, 일부, 못 함, 기록 없음, and 진행 중. */
export function recordCounts(blocks) {
  const out = { done: 0, partial: 0, missed: 0, unknown: 0, ongoing: 0 };
  for (const b of blocks) if (b.state in out) out[b.state] += 1;
  return out;
}

/** Whether an ISO time (a doc's createdAt or doneAt) happened in the read span, which ends at `to` (a stamp). */
function happenedBy(iso, sp) {
  return sp.current ? ms(iso) <= ms(sp.to) : ms(iso) < ms(sp.to);
}

/**
 * The 루틴 card: per routine, its blocks in the period, how many ended 완료 (일부 apart), and whether it rests now. A
 * routine with no block is listed while it could have had one; an archived one only for its history. Blocks first, the
 * most first, then active routines without one, then resting ones.
 */
export function routineCards(data, blocks, sp) {
  const own = new Map();
  for (const b of blocks) if (b.kind === 'routine') own.set(b.item, [...(own.get(b.item) ?? []), b]);
  const entries = [];
  for (const r of data.routines) {
    const bs = own.get(r.key) ?? [];
    if (!bs.length && (r.archived || !happenedBy(r.createdAt, sp))) continue;
    entries.push({
      key: r.key, title: r.title, order: r.order ?? 0, resting: r.level === 'rest',
      planned: bs.length, done: bs.filter((b) => b.state === 'done').length, partial: bs.filter((b) => b.state === 'partial').length,
    });
  }
  const group = (e) => (e.planned > 0 ? 0 : e.resting ? 2 : 1);
  return entries.sort((a, b) => group(a) - group(b) || (group(a) === 0 ? b.planned - a.planned : a.order - b.order)
    || a.title.localeCompare(b.title) || (a.key < b.key ? -1 : 1));
}

/**
 * The 프로젝트 card: per project, its deadline, its 할 일 now (보류 apart), and the 한 것 minutes of its blocks in the period,
 * its 할 일, routines, and 일정 among them. Listed with a block, or while open and made by the period's end. Blocks
 * first by minutes, then open projects without one, then 보류.
 */
export function projectCards(data, blocks, sp) {
  const own = new Map();
  for (const b of blocks) if (b.project) own.set(b.project, [...(own.get(b.project) ?? []), b]);
  const entries = [];
  for (const p of data.projects) {
    const bs = own.get(p.key) ?? [];
    const open = p.status !== 'done';
    if (!bs.length && !(open && !p.archived && happenedBy(p.createdAt, sp))) continue;
    const tasks = data.tasks.filter((t) => t.project === p.key);
    entries.push({
      key: p.key, title: p.title, order: p.order ?? 0, onHold: p.status === 'hold', due: p.due,
      steps: tasks.filter((t) => t.status !== 'hold').length, stepsDone: tasks.filter((t) => t.status === 'done').length,
      stepsOnHold: tasks.filter((t) => t.status === 'hold').length,
      minutes: bs.reduce((a, b) => a + doneMinutes(b), 0), planned: bs.reduce((a, b) => a + b.minutes, 0), hasBlocks: bs.length > 0,
    });
  }
  const group = (e) => (e.hasBlocks ? 0 : e.onHold ? 2 : 1);
  return entries.sort((a, b) => group(a) - group(b)
    || (group(a) === 0 ? b.minutes - a.minutes || b.planned - a.planned : a.order - b.order)
    || a.title.localeCompare(b.title) || (a.key < b.key ? -1 : 1));
}

/** The instant a task's deadline passes: a stamp as it is, a bare date at the start of the next day. */
const dueInstant = (due) => (due.length === 10 ? `${addDays(due, 1)}T00:00` : due);

/**
 * The 할 일 card, of 할 일 outside projects: how many were set to 완료 in the period, how many are left now (시작 전 or
 * 진행 중), and the nearest deadline among those left: the earliest still ahead, else the latest passed. 할 일 sharing it
 * are named together, a deadline with a time before a bare date.
 */
export function taskCard(data, sp, nowStamp) {
  const tasks = data.tasks.filter((t) => !t.project);
  const done = tasks.filter((t) => t.status === 'done' && t.doneAt && ms(t.doneAt) >= ms(sp.from) && happenedBy(t.doneAt, sp)).length;
  const left = tasks.filter((t) => t.status === 'todo' || t.status === 'doing');
  const dated = left.filter((t) => t.due).map((t) => ({ t, at: dueInstant(t.due), exact: t.due.length > 10 }));
  const ahead = dated.filter((d) => d.at > nowStamp);
  const pool = ahead.length ? ahead : dated;
  let nearest = null;
  if (pool.length) {
    const at = ahead.length ? pool.reduce((m, d) => (d.at < m ? d.at : m), pool[0].at) : pool.reduce((m, d) => (d.at > m ? d.at : m), pool[0].at);
    const same = pool.filter((d) => d.at === at);
    const exact = same.some((d) => d.exact);
    const named = same.filter((d) => d.exact === exact)
      .sort((a, b) => a.t.title.localeCompare(b.t.title) || (a.t.id < b.t.id ? -1 : 1));
    nearest = { titles: named.map((d) => d.t.title), due: named[0].t.due };
  }
  return { done, left: left.length, nearest };
}

/**
 * 항목별: per routine, project, or 할 일 with blocks in the period, its planned minutes, the planned minutes and counts by
 * how each block ended, the 일부 minutes entered, and a routine's weekly target on a week. The biggest plan first.
 */
export function itemRows(data, blocks, unit) {
  const groups = new Map();
  for (const b of blocks) if (b.kind !== 'event' && b.item) groups.set(b.item, [...(groups.get(b.item) ?? []), b]);
  const rows = [];
  for (const [key, bs] of groups) {
    const found = itemOf(data, key);
    const kind = found?.kind ?? bs[0].kind;
    const minutes = {}, counts = {};
    let entered = 0;
    for (const b of bs) {
      minutes[b.state] = (minutes[b.state] ?? 0) + b.minutes;
      counts[b.state] = (counts[b.state] ?? 0) + 1;
      if (b.state === 'partial') entered += b.record.minutes ?? 0;
    }
    rows.push({
      key, kind, title: found?.item.title ?? bs[0].title, planned: bs.reduce((a, b) => a + b.minutes, 0), count: bs.length,
      minutes, counts, partialMinutes: entered, states: bs.map((b) => b.state),
      target: kind === 'routine' && unit === 'week' && found ? found.item.weeklyTarget : null,
    });
  }
  return rows.sort((a, b) => b.planned - a.planned || a.title.localeCompare(b.title) || (a.key < b.key ? -1 : 1));
}

/** Everything Reflect shows for `period` at `nowStamp`. */
export function review(data, period, nowStamp) {
  const sp = span(period, nowStamp);
  const blocks = blocksIn(data, sp.from, sp.to, nowStamp);
  const doc = period.unit === 'week' ? data.weeks.find((w) => w.week === period.start) : null;
  const usual = doc && doc.usual.slots.some((s) => s.item != null) ? usualMinutes(data, doc, sp.to) : null;
  return {
    span: sp,
    blocks,
    categories: categoryTime(data, blocks, usual),
    records: recordCounts(blocks),
    routines: routineCards(data, blocks, sp),
    projects: projectCards(data, blocks, sp),
    tasks: taskCard(data, sp, nowStamp),
    items: itemRows(data, blocks, period.unit),
  };
}
