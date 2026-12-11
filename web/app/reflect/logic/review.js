// What Reflect counts for a period (RF-01), on the iOS app's rules (AreaTimeShareCalculator, ReviewWorkCardsCalculator,
// ReviewSnapshotBuilder, ReviewPresentation). Pure: the same data, period, and now give the same answer.
//
// A period's blocks are the plans of the stored weeks, in any state, and the 일정 that overlap it. Reflect counts a
// plan that stands and an 일정 when a 카테고리 that exists holds it: its item's now, or, for a plan whose item is gone,
// its record's. 보호 일정 never count. Names sort by code point, as Swift's String < does.

import { isSubCategory, itemOf, recordId, topCategory } from '../../../core/model.js';
import { addDays, dayKey, stamp } from '../../../core/time.js';
import { span } from './period.js';

/** The color of a part with no color of its own: an archived 카테고리's (DESIGN.md). */
export const NEUTRAL = '#7A8CC4';

const ms = (value) => Date.parse(value);
const lengthOf = (start, end) => Math.round((ms(end) - ms(start)) / 60000);
const compare = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const byOrder = (a, b) => (a.order ?? 0) - (b.order ?? 0) || compare(String(a.createdAt ?? ''), String(b.createdAt ?? ''));

function groupBy(list, keyOf) {
  const out = new Map();
  for (const x of list) {
    const key = keyOf(x);
    if (!out.has(key)) out.set(key, []);
    out.get(key).push(x);
  }
  return out;
}

/** The top 카테고리 a category key counts under, or null when none that exists holds it. */
function topOf(data, key) {
  const top = key == null ? null : topCategory(data, key);
  return top != null && data.categories.some((c) => c.key === top) ? top : null;
}

/** Whose time a plan's item is: the 카테고리 it counts in, the project it counts for, and its row in 항목별. */
function ownerOf(data, found) {
  const { kind, item } = found;
  if (kind === 'routine') return { category: item.category, project: item.project ?? null, source: { key: `routine|${item.key}`, kind, id: item.key } };
  if (kind === 'project') return { category: item.category, project: item.key, source: { key: `project|${item.key}`, kind, id: item.key } };
  const project = item.project ? data.projects.find((p) => p.key === item.project) : null;
  if (project) return { category: project.category, project: project.key, source: { key: `project|${project.key}`, kind: 'project', id: project.key } };
  return { category: item.category, project: null, source: { key: `workItem|${item.id}`, kind: 'task', id: item.id } };
}

/** How a block ended: its record's status, else 기록 없음 once it ended, else 진행 중. Without a now, all have ended. */
function kindAt(record, end, nowStamp) {
  if (record) return record.status;
  return nowStamp == null || end <= nowStamp ? 'unknown' : 'ongoing';
}

/** Every plan, in any state, and every 일정 that overlap [from, to) (stamps), by start. */
function periodBlocks(data, from, to, nowStamp) {
  const records = new Map(data.records.map((r) => [r.id, r]));
  const out = [];
  const add = (b) => out.push({ ...b, minutes: lengthOf(b.start, b.end), kind: kindAt(b.record, b.end, nowStamp) });
  for (const doc of data.weeks) {
    if (`${dayKey(doc.week, 7)}T00:00` <= from || to <= `${doc.week}T00:00`) continue;
    for (const p of doc.plans) {
      const date = dayKey(doc.week, p.day);
      const start = stamp(date, p.start), end = stamp(date, p.end);
      if (!(start < to && from < end)) continue;
      const ref = { kind: 'block', id: p.id };
      const record = records.get(recordId(ref)) ?? null;
      const found = itemOf(data, p.item);
      const o = found ? ownerOf(data, found) : null;
      const category = topOf(data, o ? o.category : record?.category);
      add({
        id: recordId(ref), ref, title: found?.item.title ?? (record?.title || '일정'), start, end, record, category,
        project: o?.project ?? null, source: o?.source ?? { key: `item|${p.item}`, kind: 'gone', id: p.item },
        counted: p.state === 'planned' && category != null,
      });
    }
  }
  for (const e of data.events) {
    if (!(e.start < to && from < e.end)) continue;
    const ref = { kind: 'event', id: e.id };
    const project = e.project ? data.projects.find((p) => p.key === e.project) ?? null : null;
    const category = topOf(data, project?.category ?? e.category);
    add({
      id: recordId(ref), ref, title: e.title, start: e.start, end: e.end, record: records.get(recordId(ref)) ?? null,
      category, project: project?.key ?? null,
      source: project ? { key: `project|${project.key}`, kind: 'project', id: project.key } : { key: `workItem|${e.id}`, kind: 'event', id: e.id },
      counted: category != null,
    });
  }
  return out.sort((a, b) => compare(a.start, b.start) || compare(a.end, b.end) || compare(a.id, b.id));
}

/** Where ‹ and › may go: the spans of every counted block with a length, in any period. */
export function countedSpans(data) {
  return periodBlocks(data, '', '￿', null).filter((b) => b.counted && b.minutes > 0).map((b) => ({ start: b.start, end: b.end }));
}

/** 한 것 of a counted block: 완료 at its planned length whatever was entered, 일부 at the minutes entered, else nothing. */
export function doneMinutes(block) {
  if (block.kind === 'done') return block.minutes;
  if (block.kind === 'partial') return Math.max(0, block.record.minutes ?? 0);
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

// ---- the edge of a dark color (MaruneCategoryPalette.edge)

const CARD = [0.08, 0.09, 0.2];
const linear = (v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
const encoded = (v) => {
  const c = Math.min(Math.max(v, 0), 1);
  return c <= 0.0031308 ? 12.92 * c : 1.055 * c ** (1 / 2.4) - 0.055;
};
const luminance = ([r, g, b]) => 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
function contrast(x, y) {
  const a = luminance(x), b = luminance(y);
  return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
}
function oklch([red, green, blue]) {
  const r = linear(red), g = linear(green), b = linear(blue);
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  const a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s;
  const axis = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s;
  const hue = (Math.atan2(axis, a) * (180 / Math.PI)) % 360;
  return [0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s, Math.sqrt(a * a + axis * axis), hue < 0 ? hue + 360 : hue];
}
function linearOf(lightness, chroma, hue) {
  const a = chroma * Math.cos(hue * (Math.PI / 180)), b = chroma * Math.sin(hue * (Math.PI / 180));
  const l = (lightness + 0.3963377774 * a + 0.2158037573 * b) ** 3;
  const m = (lightness - 0.1055613458 * a - 0.0638541728 * b) ** 3;
  const s = (lightness - 0.0894841775 * a - 1.291485548 * b) ** 3;
  return [
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s,
  ];
}
const byte = (v) => Math.round(Math.min(Math.max(v, 0), 1) * 255);

/**
 * The edge a part of `color` ('#RRGGBB') gets on the Reflect card: null when the color reaches 3:1 there, else the
 * color lifted in OKLCH lightness by 0.002 steps, its chroma cut until it is in sRGB, to the first step that does.
 */
export function edgeColor(color) {
  const fill = [1, 3, 5].map((i) => parseInt(color.slice(i, i + 2), 16) / 255);
  if (contrast(fill, CARD) >= 3) return null;
  const [start, chroma0, hue] = oklch(fill);
  for (let lightness = start; lightness < 1;) {
    lightness += 0.002;
    let chroma = chroma0;
    let lin = linearOf(lightness, chroma, hue);
    while (!lin.every((v) => v >= -1e-9 && v <= 1 + 1e-9) && chroma > 0) {
      chroma = Math.max(0, chroma - 0.002);
      lin = linearOf(lightness, chroma, hue);
    }
    const candidate = lin.map((v) => byte(encoded(v)) / 255);
    if (contrast(candidate, CARD) >= 3) return `#${candidate.map((v) => byte(v).toString(16).padStart(2, '0')).join('').toUpperCase()}`;
  }
  return '#FFFFFF';
}

// ---- the cards

/**
 * 카테고리별 시간: minutes and shares per top 카테고리 for 계획 and 한 것 of the counted blocks. Rows are the active
 * 카테고리 in their order, then an archived one with time, without its color.
 */
export function categoryTime(data, blocks) {
  const sum = { plan: {}, done: {} };
  for (const b of blocks) {
    sum.plan[b.category] = (sum.plan[b.category] ?? 0) + b.minutes;
    sum.done[b.category] = (sum.done[b.category] ?? 0) + doneMinutes(b);
  }
  const has = (key) => (sum.plan[key] ?? 0) > 0 || (sum.done[key] ?? 0) > 0;
  const tops = data.categories.filter((c) => !isSubCategory(c));
  const rows = [...tops.filter((c) => !c.archived).sort(byOrder), ...tops.filter((c) => c.archived && has(c.key)).sort(byOrder)]
    .map((c) => {
      const color = !c.archived && c.color ? c.color : null;
      return { key: c.key, name: c.name, color, edge: color ? edgeColor(color) : null, empty: !has(c.key), minutes: {}, percent: {} };
    });
  const out = { rows, totals: {}, bars: {} };
  for (const basis of ['plan', 'done']) {
    const minutes = rows.map((r) => sum[basis][r.key] ?? 0);
    const percents = shares(minutes);
    rows.forEach((r, i) => { r.minutes[basis] = minutes[i]; r.percent[basis] = percents[i]; });
    out.totals[basis] = minutes.reduce((a, m) => a + m, 0);
    // A bar's parts in row order; neighboring parts without a color are one part.
    const parts = [];
    rows.forEach((r, i) => {
      if (!minutes[i]) return;
      const last = parts.at(-1);
      if (last && last.color == null && r.color == null) last.minutes += minutes[i];
      else parts.push({ key: r.key, color: r.color, edge: r.edge, minutes: minutes[i] });
    });
    out.bars[basis] = parts;
  }
  return out;
}

/** How the counted blocks ended: 완료, 일부, 못 함, 기록 없음, and 진행 중. */
export function recordCounts(blocks) {
  const out = { done: 0, partial: 0, missed: 0, unknown: 0, ongoing: 0 };
  for (const b of blocks) out[b.kind] += 1;
  return out;
}

/** Whether an ISO time (a doc's createdAt or doneAt) happened in the read span, which ends at `to` (a stamp). */
function happenedBy(iso, sp) {
  return sp.current ? ms(iso) <= ms(sp.to) : ms(iso) < ms(sp.to);
}

/**
 * The 루틴 card: per routine, its counted blocks, how many ended 완료 (일부 apart), and whether it rests now. A routine
 * with no block is listed while it could have had one; an archived one only for its history. Blocks first, the most
 * first, then active routines without one, then resting ones. Every 완료 is at the routine's one length (평소).
 */
export function routineCards(data, blocks, sp) {
  const own = groupBy(blocks.filter((b) => b.source.kind === 'routine'), (b) => b.source.id);
  const entries = [];
  for (const r of data.routines) {
    const bs = own.get(r.key) ?? [];
    if (!bs.length && (r.archived || !happenedBy(r.createdAt, sp))) continue;
    const done = bs.filter((b) => b.kind === 'done').length;
    entries.push({
      key: r.key, title: r.title, order: r.order ?? 0, resting: r.level === 'rest',
      planned: bs.length, done, partial: bs.filter((b) => b.kind === 'partial').length, normal: done,
    });
  }
  const group = (e) => (e.planned > 0 ? 0 : e.resting ? 2 : 1);
  return entries.sort((a, b) => group(a) - group(b) || (group(a) === 0 ? b.planned - a.planned : a.order - b.order)
    || compare(a.title, b.title) || compare(a.key, b.key));
}

/**
 * The 프로젝트 card: per project, its deadline, its 할 일 now (보류 apart), and the 한 것 of its counted blocks: its own,
 * its 할 일's, its 일정's, and its routines' now. Listed with a block, or while open and made by the period's end.
 * Blocks first by 한 것 and then plan, then open projects without one, then 보류.
 */
export function projectCards(data, blocks, sp) {
  const own = groupBy(blocks.filter((b) => b.project), (b) => b.project);
  const entries = [];
  for (const p of data.projects) {
    const bs = own.get(p.key) ?? [];
    if (!bs.length && (p.archived || p.status === 'done' || !happenedBy(p.createdAt, sp))) continue;
    const tasks = data.tasks.filter((t) => t.project === p.key);
    entries.push({
      key: p.key, title: p.title, order: p.order ?? 0, onHold: p.status === 'hold', due: p.due ?? null,
      steps: tasks.filter((t) => t.status !== 'hold').length, stepsDone: tasks.filter((t) => t.status === 'done').length,
      stepsOnHold: tasks.filter((t) => t.status === 'hold').length,
      minutes: bs.reduce((a, b) => a + doneMinutes(b), 0), planned: bs.reduce((a, b) => a + b.minutes, 0), hasBlocks: bs.length > 0,
    });
  }
  const group = (e) => (e.hasBlocks ? 0 : e.onHold ? 2 : 1);
  return entries.sort((a, b) => group(a) - group(b)
    || (group(a) === 0 ? b.minutes - a.minutes || b.planned - a.planned : a.order - b.order)
    || compare(a.title, b.title) || compare(a.key, b.key));
}

/** The instant a deadline passes: a stamp as it is, a bare date at the start of the next day. */
const dueInstant = (due) => (due.length === 10 ? `${addDays(due, 1)}T00:00` : due);

/**
 * The 할 일 card, of 할 일 outside projects that a 카테고리 holds: how many were set to 완료 in the period, how many are
 * left now (시작 전 or 진행 중), and the nearest deadline among those left: the earliest still ahead, else the latest
 * passed. 할 일 sharing it are named together, those with a time before those with a bare date.
 */
export function taskCard(data, sp, nowStamp) {
  const tasks = data.tasks.filter((t) => !t.project && topOf(data, t.category) != null);
  const done = tasks.filter((t) => t.status === 'done' && t.doneAt && ms(t.doneAt) >= ms(sp.from) && happenedBy(t.doneAt, sp)).length;
  const left = tasks.filter((t) => t.status === 'todo' || t.status === 'doing');
  const dated = left.filter((t) => t.due).map((t) => ({ t, at: dueInstant(t.due), rank: t.due.length > 10 ? 0 : 1 }));
  const ahead = dated.filter((d) => d.at > nowStamp);
  const pool = ahead.length ? ahead : dated;
  if (!pool.length) return { done, left: left.length, nearest: null };
  const at = pool.map((d) => d.at).reduce((m, x) => ((ahead.length ? x < m : x > m) ? x : m));
  const same = pool.filter((d) => d.at === at).sort((a, b) => a.rank - b.rank || compare(a.t.title, b.t.title) || compare(a.t.id, b.t.id));
  const named = same.filter((d) => d.rank === same[0].rank);
  return { done, left: left.length, nearest: { titles: named.map((d) => d.t.title), due: named[0].t.due } };
}

/**
 * A routine's weekly target as Reflect may read it for `period`: only on a week, and for a past week only when the
 * routine was made before the week began. iOS also asks that it was not changed since; the web keeps no such time.
 */
function targetOf(data, key, period, sp) {
  const r = data.routines.find((x) => x.key === key);
  if (!r || period.unit !== 'week') return { kind: 'unknown' };
  if (!sp.current && !(ms(r.createdAt) <= ms(`${period.start}T00:00`))) return { kind: 'unknown' };
  if (!(r.weeklyTarget > 0)) return { kind: 'none' };
  return r.minimumCount > 0
    ? { kind: 'band', desired: r.weeklyTarget, minimum: Math.min(r.minimumCount, r.weeklyTarget) }
    : { kind: 'desired', desired: r.weeklyTarget, minimum: null };
}

/** The name of an item row: the item's as it is now, else the first block's. */
function sourceTitle(data, source, fallback) {
  if (source.kind === 'routine') return data.routines.find((r) => r.key === source.id)?.title ?? fallback;
  if (source.kind === 'project') return data.projects.find((p) => p.key === source.id)?.title ?? fallback;
  if (source.kind === 'task') return data.tasks.find((t) => t.id === source.id)?.title ?? fallback;
  return fallback;
}

/**
 * 항목별: per routine, project (its 할 일 and 일정 with it), 할 일 outside projects, or 일정 outside projects with counted
 * blocks, how each block ended, its planned minutes by kind, the 일부 minutes entered, and a routine's target. The
 * biggest plan first.
 */
export function itemRows(data, blocks, period, sp) {
  const rows = [];
  for (const [key, bs] of groupBy(blocks, (b) => b.source.key)) {
    const { kind, id } = bs[0].source;
    const minutes = {}, counts = {};
    let entered = 0;
    for (const b of bs) {
      minutes[b.kind] = (minutes[b.kind] ?? 0) + b.minutes;
      counts[b.kind] = (counts[b.kind] ?? 0) + 1;
      if (b.kind === 'partial') entered += Math.max(0, b.record.minutes ?? 0);
    }
    rows.push({
      key, id, title: sourceTitle(data, bs[0].source, bs[0].title), routine: kind === 'routine',
      planned: bs.reduce((a, b) => a + b.minutes, 0), count: bs.length, kinds: bs.map((b) => b.kind), minutes, counts, entered,
      target: kind === 'routine' ? targetOf(data, id, period, sp) : { kind: 'unknown' },
    });
  }
  return rows.sort((a, b) => b.planned - a.planned || compare(a.title, b.title) || compare(a.key, b.key));
}

/** How many records of the period no block of it holds: one whose plan or 일정 is gone, by its planned start. */
function unlinkedCount(data, all, sp) {
  const held = new Set(all.map((b) => b.id));
  return data.records.filter((r) => !held.has(r.id) && r.start >= sp.from && r.start < sp.to).length;
}

/** Everything Reflect shows for `period` at `nowStamp`. */
export function review(data, period, nowStamp) {
  const sp = span(period, nowStamp);
  const all = periodBlocks(data, sp.from, sp.to, nowStamp);
  const blocks = all.filter((b) => b.counted);
  return {
    span: sp,
    blocks,
    categories: categoryTime(data, blocks),
    records: recordCounts(blocks),
    routines: routineCards(data, blocks, sp),
    projects: projectCards(data, blocks, sp),
    tasks: taskCard(data, sp, nowStamp),
    items: itemRows(data, blocks, period, sp),
    unlinked: unlinkedCount(data, all, sp),
  };
}

/**
 * 돌아보기 of a week (ReviewSnapshotBuilder): every plan, in any state, and every 일정 of it and how each ended, read
 * without now, and per item its target and what was done against it. 진행 중 is a live record, which the web has none of.
 */
export function lookBack(data, period, nowStamp) {
  const sp = span(period, nowStamp);
  const facts = periodBlocks(data, sp.from, sp.to, null);
  const commitments = [];
  for (const [key, bs] of groupBy(facts, (b) => b.source.key)) {
    const { kind, id } = bs[0].source;
    const target = kind === 'routine' ? targetOf(data, id, period, sp) : { kind: 'unknown' };
    const of = (k) => bs.filter((b) => b.kind === k);
    const total = (list, f) => list.reduce((a, b) => a + f(b), 0);
    const coverage = target.kind === 'desired' || target.kind === 'band'
      ? { by: 'occurrences', planned: bs.length, done: of('done').length, partial: of('partial').length, missed: of('missed').length, unknown: of('unknown').length, ongoing: 0 }
      : {
        by: 'duration', planned: total(bs, (b) => b.minutes), done: total(of('done'), (b) => b.record.minutes ?? b.minutes),
        partial: total(of('partial'), (b) => b.record.minutes ?? 0), missed: total(of('missed'), (b) => b.minutes),
        unknown: total(of('unknown'), (b) => b.minutes), ongoing: 0,
      };
    const unresolved = bs.some((b) => b.kind === 'unknown' || (b.kind === 'partial' && b.record.minutes == null));
    commitments.push({
      key, title: sourceTitle(data, bs[0].source, bs[0].title), target, coverage, hasUnknown: of('unknown').length > 0,
      complete: unresolved ? 'incomplete' : sp.current ? 'provisional' : 'exact',
    });
  }
  return { span: sp, facts, commitments: commitments.sort((a, b) => compare(a.key, b.key)), unlinked: unlinkedCount(data, facts, sp) };
}
