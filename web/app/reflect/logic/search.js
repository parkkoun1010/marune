// 검색 (CA-12), as iOS's ScheduleSearchIndex: every word typed must be in a block's names (its title, place, project,
// and 카테고리), case and width aside. Blocks are planned plans, 일정, and 메모 from a year back to a year ahead: what
// is still to come first, nearest first, and what is past below, newest first. 할 일, 프로젝트, and 루틴 themselves are
// not found (D42), nor 보호 일정, nor plans pushed out, taken back, or cancelled.

import { itemOf } from '../../../core/model.js';
import { addDays, dayKey, stamp } from '../../../core/time.js';
import { rowIcon } from './today.js';

/** Case and width folded, so 'ＡＰＩ' finds 'api'. */
export const fold = (text) => String(text ?? '').normalize('NFKC').toLowerCase();

const words = (query) => fold(query).split(/\s+/).filter(Boolean);

function names(...parts) {
  return fold(parts.filter((p) => p != null && p !== '').join('\n'));
}

/** Builds the searchable list once per data change. `nowStamp` sets the year back and ahead. */
export function buildIndex(data, nowStamp) {
  const from = `${addDays(nowStamp.slice(0, 10), -366)}T00:00`, to = `${addDays(nowStamp.slice(0, 10), 367)}T00:00`;
  const category = (key) => {
    const c = data.categories.find((x) => x.key === key);
    const parent = c?.parent ? data.categories.find((x) => x.key === c.parent) : null;
    return [c?.name, parent?.name];
  };
  const project = (key) => data.projects.find((p) => p.key === key) ?? null;
  const owner = (found) => {
    const p = found.kind === 'project' ? found.item : project(found.item.project);
    return { project: p, category: found.kind === 'task' && p ? p.category : found.item.category };
  };
  const out = [];
  for (const doc of data.weeks) {
    for (const p of doc.plans) {
      if (p.state !== 'planned') continue;
      const found = itemOf(data, p.item);
      if (!found) continue;
      const date = dayKey(doc.week, p.day);
      const start = stamp(date, p.start), end = stamp(date, p.end);
      if (!(start < to && from < end)) continue;
      const o = owner(found);
      const task = p.task && p.task !== p.item ? data.tasks.find((t) => t.id === p.task) : null;
      out.push({
        type: 'plan', id: p.id, title: found.item.title, kind: found.kind, source: p.source, category: o.category, start, end,
        names: names(found.item.title, task?.title, found.kind === 'project' ? null : o.project?.title, ...category(o.category)),
      });
    }
  }
  for (const e of data.events) {
    if (!(e.start < to && from < e.end)) continue;
    out.push({
      type: 'event', id: e.id, title: e.title, kind: 'event', category: e.category, start: e.start, end: e.end, location: e.location,
      names: names(e.title, e.location, project(e.project)?.title, ...category(e.category)),
    });
  }
  for (const m of data.memos) {
    const start = `${m.start}T00:00`, end = `${addDays(m.end, 1)}T00:00`;
    if (!(start < to && from < end)) continue;
    out.push({ type: 'memo', id: m.id, title: m.title, kind: 'memo', category: m.category, start, end, memo: m, names: names(m.title, ...category(m.category)) });
  }
  return out;
}

/** What `query` finds in `index` at `nowStamp`: { upcoming, past }, or null when nothing is typed. */
export function search(index, query, nowStamp) {
  const ws = words(query);
  if (!ws.length) return null;
  const found = index.filter((e) => ws.every((w) => e.names.includes(w)));
  const byStart = (a, b) => (a.start < b.start ? -1 : a.start > b.start ? 1 : a.end < b.end ? -1 : a.end > b.end ? 1 : a.id < b.id ? -1 : 1);
  return {
    upcoming: found.filter((e) => e.end > nowStamp).sort(byStart),
    past: found.filter((e) => e.end <= nowStamp).sort(byStart).reverse(),
  };
}

/**
 * A result's icon, as iOS's row draws MaruneTodayFlowEntry's: the kind on its 카테고리's tile, as Today's list does. A
 * 할 일 put at a time with + 일정 › 기존 항목 is an 일정 there (iOS's fixedEvent), and a 메모 takes its note.
 */
export function resultIcon(entry, color) {
  if (entry.type === 'memo') return { ...rowIcon({ type: 'event' }, color), icon: 'memo' };
  if (entry.type === 'event' || (entry.kind === 'task' && entry.source === 'user')) return rowIcon({ type: 'event' }, color);
  return rowIcon({ type: 'plan', itemKind: entry.kind }, color);
}
