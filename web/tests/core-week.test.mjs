// A week as the user runs it: stamping from the 보통 주, 일정 pushing plans out and giving them back, records, and
// 이번 주 다시 채우기. Run from web/: node --test tests/core-week.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import * as PRESET from '../demo/preset.js';
import { fromPreset, recordId } from '../core/model.js';
import { stamp } from '../core/time.js';
import { deleteEvent, lifePieces, lifeUnder, readWeek, refillWeek, saveEvent, stampWeek } from '../core/week.js';

const WEEK = '2026-12-07';
const at = (day, hhmm) => stamp(WEEK, day * 1440 + Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3)));

function example() {
  const data = fromPreset(PRESET, WEEK, '2026-12-06T00:00:00.000Z');
  data.weeks = [stampWeek(data, WEEK, '2026-12-06T00:00:00.000Z')];
  return data;
}

function write(data, patch) {
  const out = { ...data };
  for (const [c, docs] of Object.entries(patch.put ?? {})) {
    const key = c === 'weeks' ? 'week' : 'id';
    out[c] = out[c].filter((x) => !docs.some((d) => d[key] === x[key])).concat(docs);
  }
  for (const [c, ids] of Object.entries(patch.remove ?? {})) out[c] = out[c].filter((x) => !ids.includes(x.id));
  return out;
}

const event = (id, title, start, end) => ({ id, title, start, end, category: null, project: null, location: '', notes: '' });
const plan = (data, item, day, start) => data.weeks[0].plans.find((p) => p.item === item && p.day === day && p.start === start);

test('stamping gives one plan per item slot and day, each slot-day once', () => {
  const data = example();
  const doc = data.weeks[0];
  const expected = PRESET.SLOTS.filter((s) => s.item).reduce((n, s) => n + s.days.length, 0);
  assert.equal(doc.plans.length, expected);
  assert.ok(doc.plans.every((p) => p.state === 'planned' && p.source === 'usual'));
  assert.equal(new Set(doc.plans.map((p) => p.id)).size, expected);
  // A routine resting or a project on hold is not stamped.
  data.routines.find((r) => r.key === 'guitar').level = 'rest';
  data.projects.find((p) => p.key === 'portfolio').status = 'hold';
  const resting = stampWeek(data, WEEK);
  assert.ok(!resting.plans.some((p) => p.item === 'guitar' || p.item === 'portfolio'));
});

test('an 일정 already in the week makes the plans under it stamped pushed out', () => {
  const data = example();
  data.events = [event('e1', '병원', at(0, '19:00'), at(0, '20:30'))];
  const doc = stampWeek(data, WEEK);
  const exercise = doc.plans.find((p) => p.item === 'exercise' && p.day === 0);
  assert.equal(exercise.state, 'pushed');
  assert.equal(exercise.by, 'e1');
});

test('a new 일정 pushes out every plan it covers by a minute that has not started and has no record', () => {
  let data = example();
  // Wednesday: assignment 15:00-17:00 (recorded already), exercise 19:00-20:00, reading 21:00-22:00.
  const recorded = plan(data, 'assignment', 2, 900);
  data.records = [{ id: recordId({ kind: 'block', id: recorded.id }), ref: { kind: 'block', id: recorded.id }, date: '2026-12-09', status: 'done', minutes: null, task: null, title: '과제', category: 'study', item: 'assignment', start: at(2, '15:00'), end: at(2, '17:00'), at: '2026-12-09T08:00:00.000Z' }];
  const out = saveEvent(data, event('e1', '친구 약속', at(2, '16:59'), at(2, '21:01')), at(0, '07:00'));
  data = write(data, out.patch);
  assert.deepEqual(out.pushed.sort(), [plan(data, 'exercise', 2, 1140).id, plan(data, 'reading', 2, 1260).id].sort());
  assert.equal(plan(data, 'assignment', 2, 900).state, 'planned');
  // A plan that has started stays beside the 일정.
  let later = example();
  const started = saveEvent(later, event('e2', '회의', at(0, '08:15'), at(0, '09:00')), at(0, '08:10'));
  assert.deepEqual(started.pushed, []);
  later = example();
  const before = saveEvent(later, event('e2', '회의', at(0, '08:15'), at(0, '09:00')), at(0, '07:59'));
  assert.equal(before.pushed.length, 1);
});

test('a new 일정 leaves the plans in keep planned beside it and pushes out the rest (+ 일정\'s 그대로 두기)', () => {
  const data = example();
  const exercise = plan(data, 'exercise', 2, 1140), reading = plan(data, 'reading', 2, 1260);
  const out = saveEvent(data, event('e1', '친구 약속', at(2, '19:00'), at(2, '22:00')), at(0, '07:00'), { keep: [exercise.id] });
  assert.deepEqual(out.pushed, [reading.id]);
  const after = write(data, out.patch);
  assert.equal(plan(after, 'exercise', 2, 1140).state, 'planned');
  assert.equal(plan(after, 'reading', 2, 1260).state, 'pushed');
});

test('two 일정 cannot overlap', () => {
  let data = example();
  data = write(data, saveEvent(data, event('e1', '약속', at(1, '18:00'), at(1, '20:00')), at(0, '07:00')).patch);
  const out = saveEvent(data, event('e2', '회의', at(1, '19:45'), at(1, '21:00')), at(0, '07:00'));
  assert.equal(out.error, 'overlap');
  assert.equal(out.with.id, 'e1');
});

test('an 일정 that has not started moves only to a time that has not come, as on iOS; a new one may be in the past', () => {
  let data = example();
  data = write(data, saveEvent(data, event('e1', '약속', at(1, '18:00'), at(1, '20:00')), at(0, '07:00')).patch);
  const now = at(1, '12:00');
  assert.equal(saveEvent(data, event('e1', '약속', at(1, '09:00'), at(1, '11:00')), now).error, 'past');
  assert.equal(saveEvent(data, event('e1', '약속', at(1, '12:00'), at(1, '14:00')), now).error, undefined, 'now itself is not past');
  assert.equal(saveEvent(data, event('e1', '약속 장소', at(1, '18:00'), at(1, '20:00')), at(1, '19:00')).error, undefined,
    'a started one keeps its time and still saves');
  assert.equal(saveEvent(data, event('e2', '병원', at(0, '09:00'), at(0, '10:00')), now).error, undefined, 'a new 일정 may be in the past');
});

test('deleting an 일정 gives back what it pushed out, unless something else stands there or its time has come', () => {
  let data = example();
  data = write(data, saveEvent(data, event('e1', '친구 약속', at(2, '18:00'), at(2, '22:00')), at(0, '07:00')).patch);
  assert.equal(plan(data, 'exercise', 2, 1140).state, 'pushed');
  // A plan placed since then holds part of reading's time.
  const doc = data.weeks[0];
  const placed = { id: `${WEEK}:bx`, item: 'english', day: 2, start: 1290, end: 1320, source: 'balance', slot: null, task: null, state: 'planned', by: null, pinned: false };
  data = write(data, { put: { weeks: [{ ...doc, plans: doc.plans.concat([placed]) }] } });
  const out = deleteEvent(data, 'e1', at(2, '12:00'));
  data = write(data, out.patch);
  assert.equal(plan(data, 'exercise', 2, 1140).state, 'planned');
  assert.equal(plan(data, 'reading', 2, 1260).state, 'pushed');
  assert.deepEqual(out.restored, [plan(data, 'exercise', 2, 1140).id]);
  assert.deepEqual(data.events, []);

  // After the plan's time has come, deleting the 일정 does not bring it back.
  let late = example();
  late = write(late, saveEvent(late, event('e1', '친구 약속', at(2, '18:00'), at(2, '22:00')), at(0, '07:00')).patch);
  late = write(late, deleteEvent(late, 'e1', at(2, '19:30')).patch);
  assert.equal(plan(late, 'exercise', 2, 1140).state, 'pushed');
  assert.equal(plan(late, 'reading', 2, 1260).state, 'planned');
});

test('moving an 일정 gives back what its old time pushed out and pushes out what its new time covers', () => {
  let data = example();
  data = write(data, saveEvent(data, event('e1', '약속', at(0, '19:00'), at(0, '20:00')), at(0, '07:00')).patch);
  assert.equal(plan(data, 'exercise', 0, 1140).state, 'pushed');
  const out = saveEvent(data, event('e1', '약속', at(2, '19:00'), at(2, '20:00')), at(0, '07:00'));
  data = write(data, out.patch);
  assert.equal(plan(data, 'exercise', 0, 1140).state, 'planned');
  assert.equal(plan(data, 'exercise', 2, 1140).state, 'pushed');
  assert.deepEqual(out.restored, [plan(data, 'exercise', 0, 1140).id]);
  assert.deepEqual(out.pushed, [plan(data, 'exercise', 2, 1140).id]);
  // Moving it again over the same plan does not count that plan as newly pushed out.
  const again = saveEvent(data, event('e1', '약속', at(2, '19:30'), at(2, '20:30')), at(0, '07:00'));
  assert.deepEqual(again.pushed, []);
  assert.deepEqual(again.restored, []);
});

test('a plan that ended counts by its record: 완료 whole, 일부 its minutes, 못 함 nothing, none as 미확인', () => {
  const data = example();
  const p = plan(data, 'exercise', 0, 1140); // Monday 19:00-20:00
  const now = 2 * 1440; // Wednesday 00:00
  const item = (read) => read.blocks.filter((b) => b.kind === 'item' && b.key === 'exercise' && b.day === 0);
  const rec = (status, minutes = null) => ({ ...data, records: [{ id: recordId({ kind: 'block', id: p.id }), ref: { kind: 'block', id: p.id }, date: '2026-12-07', status, minutes, task: null, title: '운동', category: 'health', item: 'exercise', start: at(0, '19:00'), end: at(0, '20:00'), at: 'x' }] });
  const none = readWeek(data, data.weeks[0], now);
  assert.equal(item(none)[0].end - item(none)[0].start, 60);
  assert.ok(none.unknown.health >= 60);
  const partial = readWeek(rec('partial', 25), data.weeks[0], now);
  assert.deepEqual(item(partial).map((b) => [b.start, b.end, b.source]), [[1140, 1165, 'deadline']]);
  assert.ok(partial.blocks.some((b) => b.kind === 'missed' && b.day === 0 && b.start === 1165 && b.end === 1200));
  const missed = readWeek(rec('missed'), data.weeks[0], now);
  assert.equal(item(missed).length, 0);
});

test('a task\'s recorded minutes come off its 예상 시간 for the deadline check', () => {
  const data = example();
  data.records = [{ id: 'rec:block:x', ref: { kind: 'block', id: 'x' }, date: '2026-12-07', status: 'partial', minutes: 60, task: 'homework', title: '과제 3', category: 'study', item: 'assignment', start: at(0, '15:00'), end: at(0, '17:00'), at: 'x' }];
  const read = readWeek(data, data.weeks[0], 420);
  assert.equal(read.deadlines.find((d) => d.id === 'homework').remaining, 180 - 60);
});

test('이번 주 다시 채우기 restamps only what changed, from now on, and keeps what started or has a record', () => {
  const data = example();
  const doc = data.weeks[0];
  // Exercise moves from 19:00 to 20:00 on Monday, Wednesday, Friday; it is Wednesday 12:00.
  const slot = data.slots.find((s) => s.item === 'exercise');
  slot.start = 1200; slot.end = 1260;
  const free = data.slots.find((s) => s.free && s.days.includes(0) && s.start === 1200);
  free.start = 1260; free.rest = 60; // 자유 21:00-23:00 keeps its hour of 꼭 쉬는 시간
  const next = refillWeek(data, doc, 2 * 1440 + 720);
  const ex = (day) => next.plans.filter((p) => p.item === 'exercise' && p.day === day).map((p) => p.start);
  assert.deepEqual(ex(0), [1140]); // Monday has passed: kept as it was
  assert.deepEqual(ex(2), [1200]);
  assert.deepEqual(ex(4), [1200]);
  assert.equal(next.plans.filter((p) => p.item === 'english').length, 5);
});

test('a plan the user moved stays where it was put through 이번 주 다시 채우기, and its slot is not stamped again', () => {
  const data = example();
  const doc = data.weeks[0];
  const english = doc.plans.find((p) => p.item === 'english' && p.day === 1);
  const moved = { ...doc, plans: doc.plans.map((p) => (p === english ? { ...p, day: 5, start: 1260, end: 1290, pinned: true } : p)) };
  const slot = data.slots.find((s) => s.item === 'english');
  slot.start = 465; slot.end = 495; // the 보통 주 moves English to 07:45 from Tuesday on
  const next = refillWeek(data, moved, 420);
  const tuesday = next.plans.filter((p) => p.item === 'english' && (p.day === 1 || p.id === english.id));
  assert.deepEqual(tuesday.map((p) => [p.day, p.start, p.pinned]), [[5, 1260, true]]);
});

test('보호 일정 that pass midnight reach the next day, and last Sunday\'s reach this Monday', () => {
  const data = { life: [{ id: 'l', title: '수면', days: [6, 0], start: 1380, end: 1440 + 450, need: null, from: null, to: null, travelBefore: 0, travelAfter: 0, category: null, project: null }] };
  const pieces = lifePieces(data, WEEK).map((p) => [p.id, p.day, p.start, p.end]);
  assert.deepEqual(pieces, [['l', 0, 0, 450], ['l', 0, 1380, 1440], ['l', 1, 0, 450], ['l', 6, 1380, 1440]]);
  // Not in force before its first date.
  data.life[0].from = '2026-12-08';
  assert.deepEqual(lifePieces(data, WEEK).map((p) => [p.day, p.start, p.end]), [[6, 1380, 1440]]);
});

test('the 보호 일정 under an 일정 read as iOS lines them: the whole occurrence, its travel, by time and once', () => {
  const frame = (id, title, days, start, end, more = {}) => ({ id, title, days, start, end, need: null, from: null, to: null,
    travelBefore: 0, travelAfter: 0, category: null, project: null, ...more });
  const data = { life: [
    frame('class', '수업', [0, 1, 2, 3, 4], 540, 720, { travelBefore: 30 }),
    frame('sleep', '수면', [0, 1, 2, 3, 4, 5, 6], 1380, 1440 + 420),
    frame('meal', '식사', [0, 1, 2, 3, 4, 5, 6], 720, 840, { need: 30 }),
  ] };
  // Tuesday 06:00–10:00: Monday night's sleep reaches it, then the travel and the class.
  assert.deepEqual(lifeUnder(data, { start: at(1, '06:00'), end: at(1, '10:00') }), ['수면 23:00–07:00', '수업 이동 08:30–09:00', '수업 09:00–12:00']);
  // A 유동 one is left out, as iOS leaves out flexibleProtected.
  assert.deepEqual(lifeUnder(data, { start: at(1, '12:00'), end: at(1, '13:00') }), []);
  // Over two days each line is said once.
  assert.deepEqual(lifeUnder(data, { start: at(1, '08:00'), end: at(2, '10:00') }), ['수업 이동 08:30–09:00', '수업 09:00–12:00', '수면 23:00–07:00']);
});
