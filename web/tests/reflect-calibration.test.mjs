// 예상 시간 고치기 (RF-03): three or more 완료 with entered minutes, all close to their median, and a current length
// outside that band suggest the median on the quarter hour; applying it changes the routine and the 보통 주 slots that
// followed its length where the new length fits. Run from web/: node --test tests/reflect-calibration.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { applyPatch, calibrations, evaluate, median, routineSamples } from '../app/reflect/logic/calibration.js';
import { example, plan, recordOf } from './reflect-fixture.mjs';

test('fewer than three samples ask for more', () => {
  assert.equal(evaluate(60, []).status, 'more');
  assert.equal(evaluate(60, [40, 40]).status, 'more');
});

test('three close samples away from the current length suggest their median on the quarter hour', () => {
  const r = evaluate(90, [50, 55, 60]); // median 55, band 15; 90 is 35 away
  assert.equal(r.status, 'suggest');
  assert.equal(r.median, 55);
  assert.equal(r.suggested, 60);
  assert.equal(evaluate(70, [40, 45, 45]).suggested, 45);
});

test('a current length within max(15분, median/4) of the median is the same', () => {
  assert.equal(evaluate(60, [40, 45, 50]).status, 'same'); // 15 away, band 15
  assert.equal(evaluate(61, [40, 45, 50]).status, 'suggest'); // 16 away
});

test('the band grows with the median: a quarter of it once that passes 15분', () => {
  assert.equal(evaluate(120, [100, 100, 100]).status, 'same'); // band 25, 20 away
  const r = evaluate(130, [100, 100, 100]); // 30 away
  assert.equal(r.status, 'suggest');
  assert.equal(r.suggested, 105);
});

test('samples far from their median are uneven, and nothing is suggested', () => {
  const r = evaluate(60, [30, 60, 90]);
  assert.equal(r.status, 'uneven');
  assert.equal(r.suggested, null);
});

test('an even count takes the lower middle plus half the gap', () => {
  assert.equal(median([70, 40, 60, 50]), 55);
  assert.equal(median([40, 45]), 42);
});

test('only 완료 with entered minutes of that routine are samples', () => {
  let data = example();
  data = {
    ...data,
    records: [
      recordOf(data, plan(data, 'exercise', 0, '19:00'), 'done', 45),
      recordOf(data, plan(data, 'exercise', 2, '19:00'), 'done'), // a quick 완료 has no minutes
      recordOf(data, plan(data, 'exercise', 4, '19:00'), 'partial', 30),
      recordOf(data, plan(data, 'guitar', 1, '21:00'), 'done', 50),
    ],
  };
  assert.deepEqual(routineSamples(data, 'exercise'), [45]);
});

test('a routine with three 40-minute 완료 against its 1시간 is offered 45분, the quarter hour nearest', () => {
  let data = example();
  data = {
    ...data,
    records: [0, 2, 4].map((d, i) => recordOf(data, plan(data, 'exercise', d, '19:00'), 'done', [40, 35, 40][i])),
  };
  const [row] = calibrations(data, ['exercise']);
  assert.equal(row.current, 60);
  assert.equal(row.status, 'suggest');
  assert.equal(row.suggested, 45);
});

test('applying 45분 shortens the routine and its 1시간 slots', () => {
  const data = example();
  const exercise = data.routines.find((r) => r.key === 'exercise');
  const out = applyPatch(data, exercise, 60, 45);
  assert.equal(out.patch.put.routines[0].minutes, 45);
  assert.deepEqual(out.patch.put.slots.map((s) => [s.start, s.end]), [[1140, 1185]]);
  assert.equal(out.slotsChanged, 1);
  assert.equal(out.summary, '운동 한 회 시간을 45분으로 변경');
});

test('a longer length that would run into another slot leaves that slot as it is', () => {
  const data = example();
  const exercise = data.routines.find((r) => r.key === 'exercise');
  // 운동 is Mon, Wed, Fri 19:00–20:00 and 자유 starts at 20:00 on all three.
  const out = applyPatch(data, exercise, 60, 75);
  assert.equal(out.slotsChanged, 0);
  assert.equal(out.slotsKept, 1);
  assert.equal(out.patch.put.routines[0].minutes, 75);
  assert.equal(out.patch.put.slots, undefined);
});
