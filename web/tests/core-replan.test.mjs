// The web app's week read and 이번 주 맞추기 against the landing's demo, then a proposal applied and taken back.
// Run from web/: node --test tests/core-replan.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import * as PRESET from '../demo/preset.js';
import { readWeek as demoRead } from '../demo/week.js';
import { makeReport as demoReport } from '../demo/report.js';
import { emptyData, fromPreset } from '../core/model.js';
import { applyPatch } from '../core/patch.js';
import { applyReport, makeReport, toggleProposal } from '../core/replan.js';
import { stamp } from '../core/time.js';
import { readWeek, saveEvent, stampWeek } from '../core/week.js';

const WEEK = '2026-12-07';
const NOW = WEEK + 'T07:00';

function exampleWeek() {
  const data = fromPreset(PRESET, WEEK, '2026-12-06T00:00:00.000Z');
  data.weeks = [stampWeek(data, WEEK, '2026-12-06T00:00:00.000Z')];
  return data;
}

/** `data` with `patch` written, as app/store.js writes it. */
function write(data, patch) {
  const out = { ...data };
  for (const [c, docs] of Object.entries(patch.put ?? {})) {
    const key = c === 'weeks' ? 'week' : 'id';
    out[c] = out[c].filter((x) => !docs.some((d) => d[key] === x[key])).concat(docs);
  }
  for (const [c, ids] of Object.entries(patch.remove ?? {})) out[c] = out[c].filter((x) => !ids.includes(x.id));
  return out;
}

function withEvent(ev) {
  const data = exampleWeek();
  const event = { id: 'e1', title: ev.title, start: stamp(WEEK, ev.day * 1440 + ev.start), end: stamp(WEEK, ev.day * 1440 + ev.end), category: null, project: null, location: '', notes: '' };
  const saved = saveEvent(data, event, NOW);
  return write(data, saved.patch);
}

// The demo names plans by slot and day; the app by its own ids. Compare what they are.
const plain = (pushed) => pushed.map(({ item, title, category, day, start, end }) => ({ item, title, category, day, start, end }));
const blocksOnly = (read) => read.blocks.map(({ id, day, start, end, kind, key, source, protected: p }) => ({ id, day, start, end, kind, key, source, protected: p }));

for (const q of [null, ...PRESET.QUICK_EVENTS]) {
  test(`the demo's week ${q ? `with ${q.title}` : 'alone'} reads and replans as the demo does`, () => {
    const data = q ? withEvent(q) : exampleWeek();
    const mine = readWeek(data, data.weeks[0], PRESET.NOW);
    const theirs = demoRead(q);
    assert.deepEqual(mine.items, theirs.items);
    assert.deepEqual(mine.usualWeek, theirs.usualWeek);
    assert.deepEqual(blocksOnly(mine), blocksOnly(theirs));
    assert.deepEqual(mine.tasks, theirs.tasks);
    assert.deepEqual(mine.deadlines, theirs.deadlines);
    assert.deepEqual(plain(mine.pushedOut), plain(theirs.pushedOut));

    const a = makeReport(mine), b = demoReport(theirs);
    const displayChanges = a.changes.map(({ moves, requires, ...change }) => change);
    // The app names the bar of 일정 with no 카테고리 as iOS does (P38); the landing's demo names it by the 일정.
    const named = (bars) => bars.map((bar) => (bar.id === 'event-none' ? { ...bar, name: '카테고리 없음' } : bar));
    assert.deepEqual({ ...a, changes: displayChanges, pushedOut: plain(a.pushedOut) }, { ...b, bars: named(b.bars), pushedOut: plain(b.pushedOut) });
    if (q) assert.ok(a.pushedOut.length > 0, 'the quick event pushes something out');
  });
}

test('applying the proposal writes the engine\'s week, and the next proposal has nothing left to do for deadlines', () => {
  const q = PRESET.QUICK_EVENTS[0]; // 친구 약속, Wednesday 18:00 to 22:00
  const data = withEvent(q);
  const doc = data.weeks[0];
  const read = readWeek(data, doc, PRESET.NOW);
  const report = makeReport(read);
  assert.ok(report.changes.length > 0);
  const out = applyReport(data, doc, read, report);
  assert.ok(out.doc, out.error);
  const after = write(data, { put: { weeks: [out.doc] } });
  const again = readWeek(after, out.doc, PRESET.NOW);

  // The stored week now holds what the engine's end state holds, item minute for item minute.
  const minutes = (blocks) => {
    const m = {};
    for (const b of blocks) if (b.kind === 'item') m[b.key] = (m[b.key] ?? 0) + b.end - b.start;
    return m;
  };
  assert.deepEqual(minutes(again.blocks), minutes(report.after));
  assert.equal(out.made, report.proposal.moves.filter((m) => m.item != null).length);
  const next = makeReport(again);
  assert.deepEqual(next.deadlines.filter((d) => d.status === 'short'), report.deadlines.filter((d) => d.status === 'short'));
  assert.equal(next.changes.filter((c) => c.phase === 'deadline').length, 0);
});

test('applying selected proposals stores only the selected moves', () => {
  const data = withEvent(PRESET.QUICK_EVENTS[0]);
  const doc = data.weeks[0];
  const read = readWeek(data, doc, PRESET.NOW);
  const report = makeReport(read);
  assert.ok(report.changes.length >= 2);
  const item = report.changes.find((c) => c.item != null && c.requires.length === 0);
  assert.ok(item);
  const out = applyReport(data, doc, read, report, new Set([item.id]));
  assert.ok(out.doc, out.error);
  const previous = new Set(doc.plans.map((p) => p.id));
  const made = out.doc.plans.filter((p) => !previous.has(p.id));
  const range = ({ item, day, start, end }) => ({ item, day, start, end });
  assert.deepEqual(made.map(range), item.moves.map(range));
  assert.deepEqual(applyReport(data, doc, read, report, new Set()), { error: 'stale' });
});

test('unselecting a prerequisite drops its dependent proposals and reselecting one restores the chain', () => {
  const changes = [{ id: 0, requires: [] }, { id: 1, requires: [0] }, { id: 2, requires: [1] }, { id: 3, requires: [] }];
  const selected = new Set([0, 1, 2, 3]);
  const reduced = toggleProposal(changes, selected, 0);
  assert.deepEqual(reduced, new Set([3]));
  assert.deepEqual(toggleProposal(changes, reduced, 2), selected);
});

test('a proposal made before the week changed is refused, and nothing is written', () => {
  const data = withEvent(PRESET.QUICK_EVENTS[1]); // 가족 행사, Saturday
  const doc = data.weeks[0];
  const read = readWeek(data, doc, PRESET.NOW);
  const report = makeReport(read);
  assert.ok(report.proposal.moves.some((m) => m.item != null));
  // Another 일정 now stands where the first piece would go.
  const piece = report.proposal.moves.find((m) => m.item != null);
  const blocker = { id: 'e2', title: '막는 일정', start: stamp(WEEK, piece.day * 1440 + piece.start), end: stamp(WEEK, piece.day * 1440 + piece.end), category: null, project: null, location: '', notes: '' };
  const changed = write(data, { put: { events: [blocker] } });
  assert.deepEqual(applyReport(changed, doc, read, report), { error: 'stale' });
});

test('changing a routine’s availability unlocks a weekend proposal without restamping the current week', () => {
  const routine = {
    key: 'exercise', title: '운동', category: 'health', level: 'maintain', project: null, archived: false,
    minutes: 60, weeklyTarget: 3, availability: { kind: 'usualSlots' },
  };
  const data = {
    ...emptyData(),
    categories: [{ key: 'health', name: '건강', parent: null, color: null, order: 0 }],
    routines: [routine],
    slots: [
      { id: 'exercise-slot', days: [0, 2, 4], start: 1140, end: 1200, item: routine.key, shortenable: false },
      { id: 'weekend-buffer', days: [5], start: 840, end: 960, buffer: true },
    ],
  };
  data.weeks = [stampWeek(data, WEEK)];
  const event = { id: 'appointment', title: '친구 약속', start: '2026-12-09T19:00', end: '2026-12-09T20:00', category: null };
  const weekWithEvent = applyPatch(data, saveEvent(data, event, NOW).patch);
  const week = weekWithEvent.weeks[0];
  const minute = 1440 + 8 * 60;
  assert.equal(makeReport(readWeek(weekWithEvent, week, minute)).changes.length, 0);

  const changed = applyPatch(weekWithEvent, { put: { routines: [{ ...routine, availability: { kind: 'anytime' } }] } });
  assert.equal(changed.weeks[0], week);
  const report = makeReport(readWeek(changed, week, minute));
  const exercise = report.changes.find((change) => change.item === routine.key);
  assert.ok(exercise?.moves.some((move) => move.day === 5 && move.start >= 840 && move.end <= 960 && move.end - move.start === 60));
});
