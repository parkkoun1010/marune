// 검색 (CA-12): every word typed must be in a thing's names (its title, place, project, and 카테고리), case and width
// aside. Dated things are planned blocks, 일정, and 메모 from a year back to a year ahead: what is still to come first,
// nearest first, and what is past below, newest first. Undated things are 할 일, 프로젝트, and 루틴, a title that starts
// with what was typed first. 보호 일정, and plans pushed out, taken back, or cancelled, are not found.

import { itemOf } from '../../../core/model.js';
import { addDays, dayKey, stamp } from '../../../core/time.js';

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
        type: 'plan', id: p.id, title: found.item.title, kind: found.kind, category: o.category, start, end,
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
  for (const p of data.projects) {
    if (p.archived) continue;
    out.push({ type: 'project', id: p.key, title: p.title, kind: 'project', category: p.category, closed: p.status === 'done', names: names(p.title, ...category(p.category)) });
  }
  for (const t of data.tasks) {
    const p = project(t.project);
    const cat = p ? p.category : t.category;
    out.push({ type: 'task', id: t.id, title: t.title, kind: 'task', category: cat, closed: t.status === 'done', names: names(t.title, p?.title, ...category(cat)) });
  }
  for (const r of data.routines) {
    if (r.archived) continue;
    out.push({ type: 'routine', id: r.key, title: r.title, kind: 'routine', category: r.category, closed: r.level === 'rest', names: names(r.title, project(r.project)?.title, ...category(r.category)) });
  }
  return out;
}

const KIND_ORDER = { project: 0, task: 1, routine: 2 };

/**
 * What `query` finds in `index` at `nowStamp`: { upcoming, items, past }, or null when nothing is typed. Items rank a
 * title that starts with the query first, then by how many typed words the title itself holds; open before done or
 * resting; then by title.
 */
export function search(index, query, nowStamp) {
  const ws = words(query);
  if (!ws.length) return null;
  const whole = ws.join(' ');
  const found = index.filter((e) => ws.every((w) => e.names.includes(w)));
  const dated = found.filter((e) => e.start);
  const byStart = (a, b) => (a.start < b.start ? -1 : a.start > b.start ? 1 : a.end < b.end ? -1 : a.end > b.end ? 1 : a.id < b.id ? -1 : 1);
  // A title that starts with the query, then the fewer typed words left for the other names to hold.
  const rank = (e) => {
    const title = fold(e.title);
    return title.startsWith(whole) ? 0 : 1 + ws.filter((w) => !title.includes(w)).length;
  };
  const items = found.filter((e) => !e.start)
    .sort((a, b) => rank(a) - rank(b) || Number(!!a.closed) - Number(!!b.closed) || a.title.localeCompare(b.title)
      || KIND_ORDER[a.type] - KIND_ORDER[b.type] || (a.id < b.id ? -1 : 1));
  return {
    upcoming: dated.filter((e) => e.end > nowStamp).sort(byStart),
    items,
    past: dated.filter((e) => e.end <= nowStamp).sort(byStart).reverse(),
  };
}
