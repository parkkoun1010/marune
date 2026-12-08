// This week as the app reads it for the engine (ScheduleStoreActor+UsualWeekBalance.swift, readUsualWeek): the
// usual week stamped into plans, a new 일정 that pushes out the plans it covers (…+UsualWeekPushOut.swift), then
// the engine's blocks in the app's order: room first (자유, 완충, then freed slot time), then everything that
// stands, by time.

import { makeBlock } from '../engine/usual-week-engine.js';
import * as PRESET from './preset.js?v=20261207-university-task';

const NONE = 'none';

/** Engine items as the app builds them: shortenable only when every slot of the item is. */
export function engineItems(preset = PRESET) {
  return preset.ITEMS.map((it) => {
    const own = preset.SLOTS.filter((s) => s.item === it.key);
    return {
      key: it.key, category: it.category, target: it.target,
      shortenable: own.length > 0 && own.every((s) => s.shortenable),
      availability: it.availability, travelAfter: 0,
    };
  });
}

function slotsOn(preset, day) {
  return preset.SLOTS.filter((s) => s.days.includes(day)).sort((a, b) => a.start - b.start);
}

/** 자유 spans with their 꼭 쉬는 시간 apart, and 완충 spans, in the app's order. */
function roomSpans(preset) {
  const free = [], buffer = [];
  for (let d = 0; d < 7; d++) {
    for (const s of slotsOn(preset, d)) {
      if (s.free) {
        const rest = Math.max(s.start, s.end - s.rest);
        if (rest > s.start) free.push({ day: d, start: s.start, end: rest, protected: false });
        if (s.end > rest) free.push({ day: d, start: rest, end: s.end, protected: true });
      } else if (s.buffer) {
        buffer.push({ day: d, start: s.start, end: s.end });
      }
    }
  }
  return { free, buffer };
}

/** The usual week the engine measures against: item slots by day and start, then 자유, then 완충. */
export function usualWeek(preset = PRESET) {
  const usual = [];
  for (let d = 0; d < 7; d++) {
    for (const s of slotsOn(preset, d)) {
      if (s.item) usual.push(makeBlock({ day: d, start: s.start, end: s.end, kind: 'item', key: s.item }));
    }
  }
  const { free, buffer } = roomSpans(preset);
  for (const s of free) usual.push(makeBlock({ ...s, kind: 'free', key: '자유' }));
  for (const s of buffer) usual.push(makeBlock({ ...s, kind: 'buffer', key: '완충' }));
  return usual.map((b, i) => ({ ...b, id: i }));
}

/** This week's plans, one per item slot and day, as stamping makes them. */
export function stampedPlans(preset = PRESET) {
  const plans = [];
  for (let d = 0; d < 7; d++) {
    for (const s of slotsOn(preset, d)) {
      if (s.item) plans.push({ id: `plan-${d}-${s.start}-${s.item}`, item: s.item, day: d, start: s.start, end: s.end });
    }
  }
  return plans;
}

export function lifeBlocks(preset = PRESET) {
  const out = [];
  for (const f of preset.LIFE) for (const d of f.days) out.push({ title: f.title, day: d, start: f.start, end: f.end });
  return out.sort((a, b) => a.day - b.day || a.start - b.start);
}

const overlaps = (a, b) => a.day === b.day && a.start < b.end && b.start < a.end;

/** Swift `carve(_:by:)`: what is left of a span once the taken spans are cut out, left part first. */
function carveSpan(span, taken) {
  let parts = [span];
  for (const t of taken) {
    parts = parts.flatMap((p) => (t[0] < p[1] && p[0] < t[1] ? [[p[0], t[0]], [t[1], p[1]]].filter((q) => q[0] < q[1]) : [p]));
  }
  return parts;
}

/**
 * The week the engine reads after `event` ({ day, start, end, title }, or null for the usual week alone).
 * A plan the 일정 covers by any minute and that has not started is pushed out whole (§2.2).
 */
export function readWeek(event, preset = PRESET) {
  const now = preset.NOW;
  const items = engineItems(preset);
  const info = Object.fromEntries(preset.ITEMS.map((it) => [it.key, it]));
  const plans = stampedPlans(preset);
  const life = lifeBlocks(preset);
  const pushed = event ? plans.filter((p) => overlaps(p, event) && p.day * 1440 + p.start >= now) : [];
  const kept = plans.filter((p) => !pushed.includes(p));

  const occupying = [];
  if (event) occupying.push({ block: makeBlock({ day: event.day, start: event.start, end: event.end, kind: 'event', key: event.title }) });
  for (const p of kept) occupying.push({ block: makeBlock({ day: p.day, start: p.start, end: p.end, kind: 'item', key: p.item }), plan: p.id });
  for (const f of life) occupying.push({ block: makeBlock({ day: f.day, start: f.start, end: f.end, kind: 'life', key: f.title }) });

  // Room: 자유, then 완충, then time freed by a push, each where nothing stands.
  const taken = occupying.map((o) => [o.block.day, o.block.start, o.block.end]);
  const room = [];
  const addRoom = (day, start, end, kind, key, isProtected = false) => {
    for (const [a, z] of carveSpan([start, end], taken.filter((t) => t[0] === day).map((t) => [t[1], t[2]]))) {
      room.push(makeBlock({ day, start: a, end: z, kind, key, protected: isProtected }));
      taken.push([day, a, z]);
    }
  };
  const { free, buffer } = roomSpans(preset);
  for (const s of free) addRoom(s.day, s.start, s.end, 'free', '자유', s.protected);
  for (const s of buffer) addRoom(s.day, s.start, s.end, 'buffer', '완충');
  const freed = plans.map((p) => [p.day, p.start, p.end]).concat(pushed.map((p) => [p.day, p.start, p.end]))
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

  const tasks = [], deadlines = [], passed = [];
  for (const task of preset.TASKS) {
    const pool = info[task.pool] ? task.pool : null;
    const row = { id: task.id, title: task.title, due: task.due, pool, remaining: task.estimate, ownPlannedMinutes: 0 };
    if (task.due <= now) { passed.push(row); continue; }
    deadlines.push(row);
    if (pool && row.remaining != null) tasks.push({ pool, name: task.id, estimate: row.remaining, due: task.due });
  }

  const pushedOut = pushed.map((p) => ({ id: p.id, item: p.item, title: info[p.item].title, category: info[p.item].category, day: p.day, start: p.start, end: p.end }))
    .sort((a, b) => a.day - b.day || a.start - b.start);
  const events = {};
  if (event) events[NONE] = event.end - event.start;
  return {
    now, items, info, categories: preset.CATEGORIES, usualWeek: usualWeek(preset), blocks, planOf, tasks,
    deadlines, passed, pushedOut, events, event,
    lifeOverlap: event ? life.filter((f) => overlaps(f, event)).map((f) => f.title) : [],
  };
}
