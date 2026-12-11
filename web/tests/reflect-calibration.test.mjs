// 예상 시간 고치기 (RF-03), on iOS's DurationCalibrationPolicy: three or more 완료, all within max(15분, median/4) of
// their median, and a current length outside that band suggest the median itself; applying it changes only the
// routine's 한 회 시간 or the 할 일's 예상 시간. Run from web/: node --test tests/reflect-calibration.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { applyPatch, calibrations, evaluate, median } from '../app/reflect/logic/calibration.js';
import { example, plan, recordOf } from './reflect-fixture.mjs';

test('R50: fewer than three samples ask for more', () => {
  assert.equal(evaluate(60, []).status, 'more');
  assert.equal(evaluate(60, [40, 40]).status, 'more');
});

test('R50: three close samples away from the current length suggest their median as it is', () => {
  const r = evaluate(90, [50, 55, 60]); // median 55, band 15; 90 is 35 away
  assert.deepEqual({ status: r.status, median: r.median, suggested: r.suggested }, { status: 'suggest', median: 55, suggested: 55 });
  assert.equal(evaluate(61, [40, 45, 50]).suggested, 45); // 16 away
  assert.equal(evaluate(130, [100, 100, 100]).suggested, 100); // band 25, 30 away
});

test('R51: inside the band but not the median is no suggestion, and reads as 지금은 바꿀 수 없는 항목 as iOS', () => {
  assert.equal(evaluate(60, [40, 45, 50]).status, 'locked'); // 15 away, band 15
  assert.equal(evaluate(120, [100, 100, 100]).status, 'locked'); // band 25, 20 away
  assert.equal(evaluate(45, [40, 45, 50]).status, 'same');
});

test('R51: samples far from their median are uneven; an item that cannot change now is locked', () => {
  assert.deepEqual([evaluate(60, [30, 60, 90]).status, evaluate(60, [30, 60, 90]).suggested], ['uneven', null]);
  assert.equal(evaluate(90, [50, 55, 60], false).status, 'locked');
  assert.equal(evaluate(55, [50, 55, 60], false).status, 'same');
});

test('an even count takes the lower middle plus half the gap, rounded down', () => {
  assert.equal(median([70, 40, 60, 50]), 55);
  assert.equal(median([40, 45]), 42);
});

test('R48: the list is every routine with a 한 회 시간, then every 할 일 with an 예상 시간, by key', () => {
  const rows = calibrations(example());
  assert.deepEqual(rows.map((r) => r.key), [
    'routine|english', 'routine|exercise', 'routine|guitar', 'routine|reading', 'task|homework', 'task|report', 'task|slides']);
  assert.deepEqual(rows.map((r) => r.current), [30, 60, 60, 60, 180, 120, 240]);
  assert.equal(rows.every((r) => r.status === 'more' && r.samples.length === 0), true);
});

test('R49: only a 완료 with entered minutes is a sample; Today\'s quick 완료 (no minutes) and 일부 never are', () => {
  let data = example();
  data = {
    ...data,
    records: [
      recordOf(data, plan(data, 'exercise', 0, '19:00'), 'done', 45),
      recordOf(data, plan(data, 'exercise', 2, '19:00'), 'done'),
      recordOf(data, plan(data, 'exercise', 4, '19:00'), 'partial', 30),
      recordOf(data, plan(data, 'guitar', 1, '21:00'), 'done', 50),
    ],
  };
  const rows = calibrations(data);
  assert.deepEqual(rows.find((r) => r.key === 'routine|exercise').samples, [45]);
  assert.deepEqual(rows.find((r) => r.key === 'routine|guitar').samples, [50]);
});

test('R49: the pieces of one 할 일 are one sample, their minutes summed', () => {
  let data = example();
  const p = plan(data, 'team', 1, '15:00');
  const q = plan(data, 'team', 3, '15:00');
  data = {
    ...data,
    weeks: data.weeks.map((w) => ({ ...w, plans: w.plans.map((x) => (x.id === p.id || x.id === q.id ? { ...x, task: 'slides' } : x)) })),
  };
  data = { ...data, records: [recordOf(data, { ...p, task: 'slides' }, 'done', 100), recordOf(data, { ...q, task: 'slides' }, 'done', 120)] };
  assert.deepEqual(calibrations(data).find((r) => r.key === 'task|slides').samples, [220]);
});

test('R50: a routine with three 40-minute 완료 against its 1시간 is offered 40분', () => {
  let data = example();
  data = { ...data, records: [0, 2, 4].map((d, i) => recordOf(data, plan(data, 'exercise', d, '19:00'), 'done', [40, 35, 40][i])) };
  const row = calibrations(data).find((r) => r.key === 'routine|exercise');
  assert.deepEqual({ current: row.current, status: row.status, suggested: row.suggested }, { current: 60, status: 'suggest', suggested: 40 });
});

test('R50: a resting routine is not offered a change, and applying to it writes nothing', () => {
  let data = example();
  data = { ...data, records: [0, 2, 4].map((d) => recordOf(data, plan(data, 'exercise', d, '19:00'), 'done', 40)) };
  data = { ...data, routines: data.routines.map((r) => (r.key === 'exercise' ? { ...r, level: 'rest' } : r)) };
  assert.equal(calibrations(data).find((r) => r.key === 'routine|exercise').status, 'locked');
  assert.equal(applyPatch(data, { kind: 'routine', id: 'exercise' }, 60, 40), null);
});

test('R52: applying writes only the routine\'s 한 회 시간, and logs 예상 시간 조정 as iOS', () => {
  const data = example();
  const out = applyPatch(data, { kind: 'routine', id: 'exercise' }, 60, 40);
  assert.deepEqual(Object.keys(out.patch.put), ['routines']);
  assert.equal(out.patch.put.routines[0].minutes, 40);
  assert.equal(out.summary, '60분 → 40분');
});

test('R52: applying to a 할 일 writes its 예상 시간; a changed current value or a lost item writes nothing', () => {
  const data = example();
  const out = applyPatch(data, { kind: 'task', id: 'slides' }, 240, 200);
  assert.deepEqual(Object.keys(out.patch.put), ['tasks']);
  assert.equal(out.patch.put.tasks[0].estimate, 200);
  assert.equal(applyPatch(data, { kind: 'task', id: 'slides' }, 180, 200), null);
  assert.equal(applyPatch(data, { kind: 'routine', id: 'gone' }, 60, 40), null);
});
