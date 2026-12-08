// Writes as data. A patch is { put: { collection: [docs] }, remove: { collection: [ids] } }: every change to the
// stored model is one, written in one transaction by app/store.js. A change the user can take back keeps an undo
// entry: the patch that restores what it replaced, and what it wrote, so that 되돌리기 refuses once anything it
// wrote has changed since (as the iOS app refuses a stale 되돌리기).

import { COLLECTIONS, idOf, newId, recordId } from './model.js';

/** `data` with `patch` written; replaced docs keep their place, new ones go last, untouched collections stay as they are. */
export function applyPatch(data, patch) {
  const out = { ...data };
  for (const c of new Set([...Object.keys(patch.put ?? {}), ...Object.keys(patch.remove ?? {})])) {
    if (!COLLECTIONS.includes(c)) throw new Error(`unknown collection ${c}`);
    const put = new Map((patch.put?.[c] ?? []).map((d) => [idOf(c, d), d]));
    const gone = new Set(patch.remove?.[c] ?? []);
    const list = [];
    for (const d of data[c]) {
      const id = idOf(c, d);
      if (put.has(id)) { list.push(put.get(id)); put.delete(id); } else if (!gone.has(id)) list.push(d);
    }
    out[c] = list.concat([...put.values()]);
  }
  return out;
}

/** The undo entry for writing `patch` over `data`. */
export function undoEntry(data, patch, label, at = new Date().toISOString()) {
  const before = { put: {}, remove: {} };
  const after = {};
  const add = (bucket, c, v) => { (bucket[c] ??= []).push(v); };
  for (const [c, docs] of Object.entries(patch.put ?? {})) {
    for (const d of docs) {
      const id = idOf(c, d);
      const old = data[c].find((x) => idOf(c, x) === id);
      if (old) add(before.put, c, old); else add(before.remove, c, id);
      (after[c] ??= {})[id] = d;
    }
  }
  for (const [c, ids] of Object.entries(patch.remove ?? {})) {
    for (const id of ids) {
      const old = data[c].find((x) => idOf(c, x) === id);
      if (!old) continue;
      add(before.put, c, old);
      (after[c] ??= {})[id] = null;
    }
  }
  return { id: newId('h'), at, label, before, after };
}

/**
 * Why `entry` cannot be taken back now, or null when it can: 'changed' when something it wrote has changed since,
 * 'recorded' when a plan it would take back or move has a record now.
 */
export function undoProblem(data, entry) {
  for (const [c, docs] of Object.entries(entry.after)) {
    for (const [id, written] of Object.entries(docs)) {
      const now = data[c].find((x) => String(idOf(c, x)) === id) ?? null;
      if (JSON.stringify(now) !== JSON.stringify(written)) return 'changed';
    }
  }
  const records = new Set(data.records.map((r) => r.id));
  for (const [week, written] of Object.entries(entry.after.weeks ?? {})) {
    const old = entry.before.put?.weeks?.find((w) => w.week === week);
    const was = new Map((old?.plans ?? []).map((p) => [p.id, JSON.stringify(p)]));
    for (const p of written?.plans ?? []) {
      if (was.get(p.id) !== JSON.stringify(p) && records.has(recordId({ kind: 'block', id: p.id }))) return 'recorded';
    }
  }
  return null;
}
