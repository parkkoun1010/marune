// A week as the user runs it: stamped from the 보통 주, 일정 that push out the plans they cover and give them back
// when deleted, and the week as the engine reads it. These follow the iOS app's meanings
// (ScheduleStoreActor+UsualWeekStamp.swift, +UsualWeekPushOut.swift, +UsualWeekBalance.swift readUsualWeek) and
// generalize web/demo/week.js from one made-up event to the stored data. Every function is pure: it returns new
// documents, or a patch { put: { collection: [docs] }, remove: { collection: [ids] } } for app/store.js to write.

import { makeBlock } from '../engine/usual-week-engine.js';
import { itemOf, recordId, slotKind, topCategory } from './model.js';
import { DAY, WEEK, addDays, dayKey, daysBetween, keyDate, mondayOf, parseStamp, stamp, weekMinute, weekPieces } from './time.js';
import { weekSlots } from './usual.js';

export const NONE = 'none';

const byDayStart = (a, b) => a.day - b.day || a.start - b.start;
const meets = (a, b) => a.day === b.day && a.start < b.end && b.start < a.end;
const abs = (p) => p.day * DAY + p.start;

// ---- what takes part

/** Whether the routine, project, or task named `key` is planned this week (§1.4): not resting, held, done, or archived. */
export function takesPart(data, key) {
  const found = itemOf(data, key);
  if (!found) return false;
  const { kind, item } = found;
  const project = (k) => data.projects.find((p) => p.key === k);
  const open = (p) => p && !p.archived && (p.status === 'focus' || p.status === 'maintain');
  if (kind === 'routine') return !item.archived && item.level !== 'rest' && (item.project == null || open(project(item.project)));
  if (kind === 'project') return open(item);
  return item.status !== 'done' && item.status !== 'hold' && (item.project == null || !project(item.project)?.archived);
}

function itemSlotsOn(slots, day) {
  return slots.filter((s) => slotKind(s) === 'item' && s.days.includes(day)).sort((a, b) => a.start - b.start);
}

// ---- 보호 일정

/** Whether a 보호 일정 is in force on the date. */
export const inForce = (f, date) => (f.from == null || f.from <= date) && (f.to == null || date <= f.to);

/**
 * The 보호 일정 of `week` as day pieces, their travel as '이동' (`travel` set), in the app's order. A
 * block whose end passes midnight goes on into the next day, so last Sunday's sleep reaches this Monday morning.
 */
export function lifePieces(data, week) {
  const out = [];
  for (const f of data.life) {
    for (let offset = -1; offset < 7; offset++) {
      const weekday = (offset + 7) % 7;
      if (!f.days.includes(weekday) || !inForce(f, dayKey(week, offset))) continue;
      const base = offset * DAY;
      const spans = [[f.title, f.start, f.end, false]];
      if (f.travelBefore) spans.push(['이동', f.start - f.travelBefore, f.start, true]);
      if (f.travelAfter) spans.push(['이동', f.end, f.end + f.travelAfter, true]);
      for (const [title, a, z, travel] of spans) {
        for (let d = 0; d < 7; d++) {
          const s = Math.max(base + a, d * DAY), e = Math.min(base + z, (d + 1) * DAY);
          if (s < e) out.push({ id: f.id, title, category: f.category, day: d, start: s - d * DAY, end: e - d * DAY, travel });
        }
      }
    }
  }
  return out.sort(byDayStart);
}

/** The 일정 of `week` as day pieces [{ id, title, category, day, start, end }], by time. */
export function eventPieces(data, week) {
  const out = [];
  const from = week + 'T00:00', to = dayKey(week, 7) + 'T00:00';
  for (const e of data.events) {
    if (!(e.start < to && from < e.end)) continue;
    for (const p of weekPieces(week, e.start, e.end)) out.push({ id: e.id, title: e.title, category: e.category, project: e.project, ...p });
  }
  return out.sort((a, b) => byDayStart(a, b) || (a.id < b.id ? -1 : 1));
}

// ---- stamping (UsualWeekStamp.plan)

/**
 * Plans the slots still owe `doc`: one per item slot and day, for items that take part, from `from` (minutes into
 * the week) on, where no plan of that slot and day exists yet. One that meets a standing block is made pushed out,
 * by it when it is an 일정.
 */
function stampPlans(data, doc, slots, from) {
  const taken = eventPieces(data, doc.week).map((e) => ({ day: e.day, start: e.start, end: e.end, event: e.id }));
  for (const p of doc.plans) if (p.state === 'planned') taken.push(p);
  const made = [];
  for (let day = 0; day < 7; day++) {
    for (const slot of itemSlotsOn(slots, day)) {
      if (!takesPart(data, slot.item) || day * DAY + slot.start < from) continue;
      // The id is the stamp's key: a slot gives a date one plan, wherever the user has moved it since.
      const id = `${doc.week}:${slot.id}:${day}`;
      if (doc.plans.some((p) => p.id === id)) continue;
      const plan = {
        id, item: slot.item, day, start: slot.start, end: slot.end, source: 'usual',
        slot: slot.id, task: itemOf(data, slot.item)?.kind === 'task' ? slot.item : null, state: 'planned', by: null, pinned: false,
      };
      const pusher = taken.find((t) => meets(t, plan));
      if (pusher) Object.assign(plan, { state: 'pushed', by: pusher.event ?? null });
      else taken.push(plan);
      made.push(plan);
    }
  }
  return made;
}

/** `week` stamped whole from the 보통 주 in force that week, the first time it is opened. */
export function stampWeek(data, week, at = new Date().toISOString()) {
  const doc = { week, usual: { slots: weekSlots(data.slots, week) }, plans: [], stampedAt: at };
  doc.plans = stampPlans(data, doc, doc.usual.slots, 0);
  return doc;
}

/**
 * This week as the app opens or comes back to it (stampUsualWeek): stamped whole the first time, then given only the
 * stamps it lacks, so it runs at every open. A week stamped before it began (an older app stamped weeks ahead) is
 * first refilled whole, so the plans nobody touched follow the 보통 주 in force now. `at` is a Date. Null when nothing changes.
 */
export function thisWeekDoc(data, week, at) {
  const doc = data.weeks.find((w) => w.week === week);
  const slots = weekSlots(data.slots, week);
  if (!doc) return slots.length ? stampWeek(data, week, at.toISOString()) : null;
  const early = new Date(doc.stampedAt) < keyDate(week);
  const base = early ? { ...refillWeek(data, doc, 0), stampedAt: at.toISOString() } : doc;
  const plans = stampPlans(data, base, slots, 0);
  if (!early && !plans.length && JSON.stringify(doc.usual.slots) === JSON.stringify(slots)) return null;
  return { ...base, usual: { slots }, plans: base.plans.concat(plans) };
}


/**
 * A save from 이번 주부터 (restampUsualWeek): `doc` on the 보통 주 in force now, from `now` (minutes into the week) on.
 * Stamped plans from `now` on with no record that the 보통 주 no longer gives the same are taken back; what it gives
 * now is stamped. Plans that started, have a record, were moved by the user, came from a proposal, or are not
 * planned (pushed out, cancelled) stay.
 */
export function refillWeek(data, doc, now) {
  const records = recordMap(data);
  const slots = weekSlots(data.slots, doc.week);
  const gives = (p) => {
    const s = slots.find((x) => x.id === p.slot);
    return s && slotKind(s) === 'item' && s.item === p.item && s.days.includes(p.day) && s.start === p.start
      && s.end === p.end && takesPart(data, p.item);
  };
  const plans = doc.plans.filter((p) => p.source !== 'usual' || p.state !== 'planned' || abs(p) < now || p.pinned
    || records.has(recordId({ kind: 'block', id: p.id })) || gives(p));
  const next = { ...doc, usual: { slots }, plans };
  next.plans = plans.concat(stampPlans(data, next, slots, now));
  return next;
}

// ---- 일정 and push-out (+UsualWeekPushOut.swift)

function recordMap(data) {
  return new Map(data.records.map((r) => [r.id, r]));
}

/** The stored weeks `event` (old or new) reaches. */
function weeksMet(data, ...events) {
  return data.weeks.filter((w) => {
    const from = w.week + 'T00:00', to = dayKey(w.week, 7) + 'T00:00';
    return events.some((e) => e && e.start < to && from < e.end);
  });
}

/** Plans `event` pushed out come back where nothing else stands now and their time has not come (§1.5). */
function restore(data, doc, eventId, now, others) {
  const records = recordMap(data);
  const standing = doc.plans.filter((p) => p.state === 'planned').concat(others);
  return doc.plans.map((p) => {
    if (!(p.state === 'pushed' && p.by === eventId && abs(p) > now)) return p;
    if (records.has(recordId({ kind: 'block', id: p.id })) || standing.some((s) => s !== p && meets(s, p))) return p;
    return { ...p, state: 'planned', by: null };
  });
}

/** Plans under `event`'s pieces that have not started and have no record are pushed out by it, but for `keep`. */
function pushOut(data, doc, event, now, keep) {
  const records = recordMap(data);
  const pieces = weekPieces(doc.week, event.start, event.end);
  const pushed = [];
  const plans = doc.plans.map((p) => {
    if (p.state !== 'planned' || abs(p) < now || keep.includes(p.id) || records.has(recordId({ kind: 'block', id: p.id }))) return p;
    if (!pieces.some((e) => meets(e, p))) return p;
    pushed.push(p.id);
    return { ...p, state: 'pushed', by: event.id };
  });
  return { doc: { ...doc, plans }, pushed };
}

/**
 * The 보호 일정 an 일정 stands over, as iOS lines them (DirectScheduleConflictText.lifeFrameTitle), so the app asks once
 * before saving it (RP-03): each occurrence with its whole times, '수업 09:00–12:00', its travel as '수업 이동
 * 08:30–09:00', a sleep past midnight as '수면 23:00–07:00'; by time, and a line once. A 유동 one (need) is left out,
 * as iOS leaves out flexibleProtected.
 */
export function lifeUnder(data, event) {
  const found = [];
  // An occurrence from up to two days before reaches past midnight, and travel before one on the next day reaches back.
  const last = addDays(event.end.slice(0, 10), 1);
  for (let date = addDays(event.start.slice(0, 10), -2); date <= last; date = addDays(date, 1)) {
    const weekday = daysBetween(mondayOf(date), date);
    for (const f of data.life) {
      if (f.need != null || !f.days.includes(weekday) || !inForce(f, date)) continue;
      const spans = [[f.title, f.start, f.end]];
      if (f.travelBefore) spans.push([`${f.title} 이동`, f.start - f.travelBefore, f.start]);
      if (f.travelAfter) spans.push([`${f.title} 이동`, f.end, f.end + f.travelAfter]);
      for (const [name, a, z] of spans) {
        const from = stamp(date, a), to = stamp(date, z);
        if (from < event.end && event.start < to) found.push({ from, line: `${name} ${from.slice(11)}–${to.slice(11)}` });
      }
    }
  }
  return [...new Set(found.sort((x, y) => (x.from < y.from ? -1 : x.from > y.from ? 1 : 0)).map((x) => x.line))];
}

/** Whole-week minutes of `stamp` in `doc`'s week, kept inside it. */
const nowOf = (doc, stamp) => Math.min(WEEK, Math.max(0, weekMinute(doc.week, stamp)));

/**
 * Saves `event` (new, or moved when its id exists): 일정 cannot overlap, so another one under it refuses the save.
 * Plans the old time pushed out come back where they can, and the plans the new time covers that have not started
 * and have no record are pushed out. `now` is a stamp. Returns { patch, pushed, restored } or { error, with }: pushed
 * lists the plans it pushes out that were not out already, restored the ones that come back. As on iOS, a saved 일정
 * whose time changes may not start before now ({ error: 'past' }); a new one may be in the past. `keep` lists plans
 * left planned beside it, as + 일정's 그대로 두기 leaves the plans the user moved or placed.
 */
export function saveEvent(data, event, now, { keep = [] } = {}) {
  const old = data.events.find((e) => e.id === event.id) ?? null;
  if (old && (event.start !== old.start || event.end !== old.end) && event.start < now) return { error: 'past' };
  const clash = data.events.find((e) => e.id !== event.id && e.start < event.end && event.start < e.end);
  if (clash) return { error: 'overlap', with: clash };
  const others = (doc) => eventPieces({ events: data.events.filter((e) => e.id !== event.id) }, doc.week);
  const weeks = [];
  const pushed = [], restored = [], already = new Set();
  for (const doc of weeksMet(data, old, event)) {
    for (const p of doc.plans) if (p.state === 'pushed' && p.by === event.id) already.add(p.id);
    const n = nowOf(doc, now);
    let next = doc;
    if (old) {
      const plans = restore(data, doc, event.id, n, others(doc));
      plans.forEach((p, i) => { if (p !== doc.plans[i]) restored.push(p.id); });
      next = { ...doc, plans };
    }
    const out = pushOut(data, next, event, n, keep);
    pushed.push(...out.pushed);
    weeks.push(out.doc);
  }
  // What changed for the user: plans pushed out now that were not before, and plans back in place.
  return {
    patch: { put: { events: [event], weeks } },
    pushed: pushed.filter((id) => !already.has(id)), restored: restored.filter((id) => !pushed.includes(id)),
  };
}

/**
 * Saves an 일정 at its new time alone (T49, D12): no plan is pushed out or given back, as iOS's drag and 일정 상세
 * leave the plans where they are until U2; only + 일정's save pushes out. A time that changes may not start before
 * now ({ error: 'past' }). Whether it may stand there is the caller's to ask (the drag allows overlaps, 일정 상세 does not).
 */
export function moveEvent(data, event, now) {
  const old = data.events.find((e) => e.id === event.id) ?? null;
  if (old && (event.start !== old.start || event.end !== old.end) && event.start < now) return { error: 'past' };
  return { patch: { put: { events: [event] } } };
}

/** Deletes the 일정 `id`; the plans it pushed out come back where nothing stands now and their time has not come. */
export function deleteEvent(data, id, now) {
  const event = data.events.find((e) => e.id === id);
  if (!event) return { patch: {}, restored: [] };
  const rest = { events: data.events.filter((e) => e.id !== id) };
  const weeks = [], restored = [];
  for (const doc of weeksMet(data, event)) {
    const plans = restore(data, doc, id, nowOf(doc, now), eventPieces(rest, doc.week));
    plans.forEach((p, i) => { if (p !== doc.plans[i]) restored.push(p.id); });
    weeks.push({ ...doc, plans });
  }
  return { patch: { put: { weeks }, remove: { events: [id] } }, restored };
}

/**
 * The weeks that change when the routines, projects, or tasks `keys` are deleted for good: their plans that have not
 * started and have no record are cancelled, so none stands unseen in its time and no 일정 gives one back. `now` is a stamp.
 */
export function cancelPlansOf(data, keys, now) {
  const records = recordMap(data);
  const weeks = [];
  for (const doc of data.weeks) {
    const n = nowOf(doc, now);
    let changed = false;
    const plans = doc.plans.map((p) => {
      if (!keys.includes(p.item) || (p.state !== 'planned' && p.state !== 'pushed') || abs(p) < n
        || records.has(recordId({ kind: 'block', id: p.id }))) return p;
      changed = true;
      return { ...p, state: 'cancelled' };
    });
    if (changed) weeks.push({ ...doc, plans });
  }
  return weeks;
}

// ---- the week as the engine reads it (readUsualWeek)

/**
 * `doc` as the engine reads it at `now` (minutes into the week): items, the 보통 주, this week's blocks (room first:
 * 자유, 완충, then freed slot time; then everything that stands, by time), deadlines, what was pushed out, 일정
 * minutes per 카테고리, and plans that ended with no record (미확인). `planOf` maps an engine block to its plan.
 */
export function readWeek(data, doc, now) {
  const week = doc.week;
  const slots = doc.usual.slots;
  const records = recordMap(data);

  // Items: what an item slot of this week's 보통 주 names and that takes part, by 카테고리, routines first.
  const catOrder = new Map(data.categories.filter((c) => c.parent == null).sort((a, b) => a.order - b.order).map((c, i) => [c.key, i]));
  const kinds = { routine: 0, project: 1, task: 2 };
  const models = [];
  for (const key of new Set(slots.filter((s) => slotKind(s) === 'item').map((s) => s.item))) {
    if (!takesPart(data, key)) continue;
    const { kind, item } = itemOf(data, key);
    const ownCategory = kind === 'task' && item.project ? data.projects.find((p) => p.key === item.project)?.category : item.category;
    const category = catOrder.has(topCategory(data, ownCategory)) ? topCategory(data, ownCategory) : NONE;
    const availability = kind === 'task' ? data.projects.find((p) => p.key === item.project)?.availability : item.availability;
    models.push({ key, kind, item, category, availability: availability ?? { kind: 'usualSlots' } });
  }
  const rank = (m) => [catOrder.get(m.category) ?? catOrder.size, kinds[m.kind], m.item.order ?? 0];
  models.sort((a, b) => {
    const x = rank(a), y = rank(b);
    return x[0] - y[0] || x[1] - y[1] || x[2] - y[2] || (a.key < b.key ? -1 : a.key > b.key ? 1 : 0);
  });
  const own = (key) => slots.filter((s) => s.item === key);
  const items = models.map((m) => ({
    key: m.key, category: m.category, target: m.kind,
    shortenable: m.kind !== 'routine' && own(m.key).length > 0 && own(m.key).every((s) => s.shortenable),
    availability: m.availability, travelAfter: Math.max(0, ...own(m.key).map((s) => s.travelAfter ?? 0)),
  }));
  const info = Object.fromEntries(models.map((m) => [m.key, { key: m.key, title: m.item.title, category: m.category, kind: m.kind }]));
  const categories = [...new Set(models.map((m) => m.category))]
    .sort((a, b) => (catOrder.get(a) ?? catOrder.size) - (catOrder.get(b) ?? catOrder.size))
    .map((key) => {
      const c = data.categories.find((x) => x.key === key);
      return { key, name: c?.name ?? '카테고리 없음', color: c?.color ?? null };
    });

  // The 보통 주: item slots by day and start, then 자유 (its 꼭 쉬는 시간 at its end), then 완충.
  const usualWeek = [], free = [], buffer = [], slotSpans = [];
  for (let d = 0; d < 7; d++) {
    for (const s of slots.filter((x) => x.days.includes(d)).sort((a, b) => a.start - b.start)) {
      const kind = slotKind(s);
      if (kind === 'item') {
        slotSpans.push([d, s.start, s.end]);
        if (info[s.item]) usualWeek.push(makeBlock({ day: d, start: s.start, end: s.end, kind: 'item', key: s.item }));
      } else if (kind === 'free') {
        const rest = Math.max(s.start, s.end - s.rest);
        if (rest > s.start) free.push({ day: d, start: s.start, end: rest, protected: false });
        if (s.end > rest) free.push({ day: d, start: rest, end: s.end, protected: true });
      } else {
        buffer.push({ day: d, start: s.start, end: s.end });
      }
    }
  }
  for (const s of free) usualWeek.push(makeBlock({ ...s, kind: 'free', key: '자유' }));
  for (const s of buffer) usualWeek.push(makeBlock({ ...s, kind: 'buffer', key: '완충' }));
  usualWeek.forEach((b, i) => { b.id = i; });

  // This week: 일정, then plans, then 보호 일정. A plan that ended counts by its record.
  const occupying = [];
  const events = {};
  for (const e of eventPieces(data, week)) {
    const key = catOrder.has(topCategory(data, e.category)) ? topCategory(data, e.category) : NONE;
    events[key] = (events[key] ?? 0) + e.end - e.start;
    occupying.push({ block: makeBlock({ day: e.day, start: e.start, end: e.end, kind: 'event', key: e.title }) });
  }
  const unknown = {};
  // Work placed directly on the calendar still occupies time if it has no slot in the baseline.
  for (const p of doc.plans) {
    if (p.source === 'user' && p.state === 'planned' && !info[p.item]) {
      occupying.push({ block: makeBlock({ day: p.day, start: p.start, end: p.end, kind: 'event', key: p.item }) });
    }
  }
  const live = doc.plans.filter((p) => info[p.item]).sort((a, b) => byDayStart(a, b) || a.end - b.end);
  for (const p of live) {
    if (p.state !== 'planned') continue;
    const record = records.get(recordId({ kind: 'block', id: p.id }));
    const source = p.source === 'balance' ? 'balance' : p.source !== 'usual' || p.pinned || record ? 'deadline' : 'other';
    let done = p.end - p.start;
    if (p.day * DAY + p.end <= now) {
      if (record?.status === 'partial') done = Math.min(done, record.minutes ?? 0);
      else if (record?.status === 'missed') done = 0;
      else if (!record) unknown[info[p.item].category] = (unknown[info[p.item].category] ?? 0) + done;
    }
    if (done > 0) occupying.push({ block: makeBlock({ day: p.day, start: p.start, end: p.start + done, kind: 'item', key: p.item, source }), plan: p.id });
    if (p.start + done < p.end) occupying.push({ block: makeBlock({ day: p.day, start: p.start + done, end: p.end, kind: 'missed', key: info[p.item].title }) });
    // A stamped plan carries its slot's travel.
    const slot = p.source === 'usual' ? data.slots.find((s) => s.id === p.slot) : null;
    const travel = slot ? [[abs(p) - (slot.travelBefore ?? 0), abs(p)], [p.day * DAY + p.end, p.day * DAY + p.end + (slot.travelAfter ?? 0)]] : [];
    for (const [a, z] of travel) {
      for (let d = 0; d < 7; d++) {
        const s = Math.max(a, d * DAY), e = Math.min(z, (d + 1) * DAY);
        if (s < e) occupying.push({ block: makeBlock({ day: d, start: s - d * DAY, end: e - d * DAY, kind: 'life', key: '이동' }) });
      }
    }
  }
  for (const f of lifePieces(data, week)) occupying.push({ block: makeBlock({ day: f.day, start: f.start, end: f.end, kind: 'life', key: f.title }) });

  // Room: 자유, then 완충, then slot time and time freed by a push or a proposal, each where nothing stands.
  const taken = occupying.map((o) => [o.block.day, o.block.start, o.block.end]);
  const room = [];
  const addRoom = (day, start, end, kind, key, isProtected = false) => {
    for (const [a, z] of carve([start, end], taken.filter((t) => t[0] === day).map((t) => [t[1], t[2]]))) {
      room.push(makeBlock({ day, start: a, end: z, kind, key, protected: isProtected }));
      taken.push([day, a, z]);
    }
  };
  for (const s of free) addRoom(s.day, s.start, s.end, 'free', '자유', s.protected);
  for (const s of buffer) addRoom(s.day, s.start, s.end, 'buffer', '완충');
  const freed = slotSpans.concat(doc.plans.filter((p) => p.state === 'pushed' || p.state === 'removed')
    .sort(byDayStart).map((p) => [p.day, p.start, p.end]))
    .sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  for (const [d, s, e] of freed) addRoom(d, s, e, 'empty', '빈 시간');

  const blocks = room.slice();
  const planOf = {};
  const standing = occupying.map((o, i) => ({ ...o, i }))
    .sort((a, b) => a.block.day - b.block.day || a.block.start - b.block.start || a.block.end - b.block.end || a.i - b.i);
  for (const o of standing) {
    if (o.plan) planOf[blocks.length] = o.plan;
    blocks.push(o.block);
  }
  blocks.forEach((b, i) => { b.id = i; });

  // Deadlines this week: what records leave of each task's 예상 시간 (§2.5).
  const recorded = {};
  for (const r of data.records) {
    if (r.task) recorded[r.task] = (recorded[r.task] ?? 0) + recordedMinutes(r);
  }
  const tasks = [], deadlines = [], passed = [];
  const taskOrder = [...data.tasks].sort((a, b) => (a.order ?? 0) - (b.order ?? 0)
    || String(a.createdAt ?? '').localeCompare(String(b.createdAt ?? '')) || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  for (const task of taskOrder) {
    if (task.status === 'done' || task.status === 'hold' || task.due == null) continue;
    const due = weekMinute(week, task.due);
    if (due < 0 || due > WEEK) continue;
    const pool = info[task.id] ? task.id : task.project && info[task.project] ? task.project : null;
    const remaining = task.estimate == null ? null : Math.max(0, task.estimate - (recorded[task.id] ?? 0));
    if (remaining === 0) continue;
    const ownPlannedMinutes = doc.plans.filter((p) => p.state === 'planned' && p.task === task.id && (info[p.item] || p.source === 'user'))
      .reduce((a, p) => a + Math.max(0, Math.min(p.day * DAY + p.end, due) - Math.max(abs(p), now)), 0);
    const row = { id: task.id, title: task.title, due, pool, remaining, ownPlannedMinutes };
    if (due <= now) { passed.push({ ...row, ownPlannedMinutes: 0 }); continue; }
    deadlines.push(row);
    if (pool && remaining != null) tasks.push({ pool, name: task.id, estimate: remaining, due });
  }

  const pushedOut = live.filter((p) => p.state === 'pushed')
    .map((p) => ({ id: p.id, item: p.item, title: info[p.item].title, category: info[p.item].category, day: p.day, start: p.start, end: p.end, by: p.by }))
    .sort(byDayStart);

  return {
    week, now, items, info, categories, usualWeek, blocks, planOf, tasks, deadlines, passed, pushedOut,
    events, unknown,
    categoryInfo: Object.fromEntries(data.categories.map((c) => [c.key, { name: c.name, color: c.color }])),
  };
}

/** Minutes a record counts: 완료 its entered minutes or else the planned length, 일부 its minutes, 못 함 none (NW-03). */
export function recordedMinutes(record) {
  if (record.status === 'partial') return record.minutes ?? 0;
  if (record.status === 'missed') return 0;
  if (record.minutes != null) return record.minutes;
  const a = parseStamp(record.start), z = parseStamp(record.end);
  return Math.max(0, daysBetween(a.date, z.date) * DAY + z.minute - a.minute);
}

/** Swift `carve(_:by:)`: what is left of a span once the taken spans are cut out, left part first. */
export function carve(span, taken) {
  let parts = [span];
  for (const t of taken) {
    parts = parts.flatMap((p) => (t[0] < p[1] && p[0] < t[1] ? [[p[0], t[0]], [t[1], p[1]]].filter((q) => q[0] < q[1]) : [p]));
  }
  return parts;
}

/** The plan `id` and its week document, wherever it is stored. */
export function findPlan(data, id) {
  const doc = data.weeks.find((w) => w.week === id.slice(0, 10));
  const plan = doc?.plans.find((p) => p.id === id);
  return plan ? { doc, plan } : null;
}

// ---- a day's blocks and their records

/**
 * The plans and 일정 on `date` ('YYYY-MM-DD') by time: [{ kind: 'plan'|'event', id, title, item, category, start,
 * end (stamps), plan | event }]. Plans are the planned ones of the stored week whose item still exists; pushed-out
 * plans are left out. The week must be stamped for its plans to show.
 */
export function dayItems(data, date) {
  const week = mondayOf(date);
  const day = daysBetween(week, date);
  const doc = data.weeks.find((w) => w.week === week);
  const out = [];
  for (const p of doc?.plans ?? []) {
    if (p.day !== day || p.state !== 'planned') continue;
    const found = itemOf(data, p.item);
    if (!found) continue;
    const category = found.kind === 'task' && found.item.project ? data.projects.find((x) => x.key === found.item.project)?.category ?? null : found.item.category ?? null;
    out.push({ kind: 'plan', id: p.id, title: found.item.title, item: p.item, category, start: stampOf(week, p.day, p.start), end: stampOf(week, p.day, p.end), plan: p });
  }
  for (const e of eventPieces(data, week)) {
    if (e.day !== day) continue;
    const event = data.events.find((x) => x.id === e.id);
    out.push({ kind: 'event', id: e.id, title: e.title, item: null, category: e.category, start: event.start, end: event.end, event });
  }
  return out.sort((a, b) => (a.start < b.start ? -1 : a.start > b.start ? 1 : a.kind === 'event' ? -1 : 1));
}

const stampOf = (week, day, minute) => stamp(dayKey(week, day), minute);

/**
 * The record of a plan or an 일정 with what it was then (records outlive their items, PJ-01): ref { kind 'block'|'event',
 * id }, status 'done'|'partial'|'missed', minutes: 일부's minutes, or the actual minutes entered for 완료 (null when
 * not entered). Null when the block or 일정 is not found.
 */
export function makeRecord(data, ref, status, minutes = null, at = new Date().toISOString()) {
  let snap;
  if (ref.kind === 'block') {
    const found = findPlan(data, ref.id);
    if (!found) return null;
    const { doc, plan } = found;
    const item = itemOf(data, plan.item);
    const category = item?.kind === 'task' && item.item.project ? data.projects.find((x) => x.key === item.item.project)?.category ?? null : item?.item.category ?? null;
    snap = { title: item?.item.title ?? '', category, item: plan.item, task: plan.task ?? null, start: stampOf(doc.week, plan.day, plan.start), end: stampOf(doc.week, plan.day, plan.end) };
  } else {
    const event = data.events.find((e) => e.id === ref.id);
    if (!event) return null;
    snap = { title: event.title, category: event.category, item: null, task: null, start: event.start, end: event.end };
  }
  return {
    id: recordId(ref), ref: { kind: ref.kind, id: ref.id }, date: snap.start.slice(0, 10), status,
    minutes: status === 'missed' ? null : minutes ?? null, task: snap.task, title: snap.title, category: snap.category,
    item: snap.item, start: snap.start, end: snap.end, at,
  };
}
