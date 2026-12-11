// Today's overlap regions (T12): the iOS cases of MaruneTodayTimelineTests on Today's rows (app/reflect/logic/today.js
// dayModel), and the web's plans the user put or pinned, which Plan keeps where they are.
import test from 'node:test';
import assert from 'node:assert/strict';
import { overlapRuns, sharedMinutes, offersMove } from '../app/plan/logic/weekly-overlap.js';
import { dayModel } from '../app/reflect/logic/today.js';
import { emptyData, routine, event, planOf, weekDoc, life } from './planning-fixture.mjs';

const DATE = '2026-12-09';
const at = (hour, minute = 0) => new Date(2026, 11, 9, hour, minute);
// TodayCommandTestSupport.now: 11:15.
const NOW = '2026-12-09T11:15';

/** One day of 일정 (fixed) and 루틴 plans, as Today lists them. */
function day(entries, plans = []) {
  const data = emptyData();
  data.routines.push(routine('run', { title: '달리기' }));
  for (const [id, h1, m1, h2, m2] of entries) data.events.push(event(id, at(h1, m1), at(h2, m2)));
  data.weeks.push(weekDoc(plans.map(([id, h1, m1, h2, m2, over]) => planOf(id, 'run', at(h1, m1), at(h2, m2), over))));
  return data;
}
const rowsOf = (data) => dayModel(data, DATE, NOW).rows;

test('overlapping entries form one run, and ones that only meet do not (MaruneTodayTimelineTests.overlappingEntriesFormOneRun)', () => {
  const data = day([['e1', 9, 0, 10, 0], ['e3', 10, 30, 11, 0], ['e4', 13, 0, 14, 0]], [['p2', 9, 30, 10, 30]]);
  const rows = rowsOf(data);
  assert.deepEqual(rows.map((r) => r.id), ['e1', '2026-12-07:p2', 'e3', 'e4']);
  assert.deepEqual(overlapRuns(rows), [{ start: 0, end: 2 }]);
});

test('a run shares the time two or more of it are on (MaruneTodayTimelineTests.sharedMinutesCountTimeTwoOrMoreAreOn)', () => {
  // 9-12, 10-11, 10:30-11:30: two or more run from 10:00 to 11:30.
  const data = day([['e1', 9, 0, 12, 0], ['e3', 10, 30, 11, 30]], [['p2', 10, 0, 11, 0]]);
  const rows = rowsOf(data);
  assert.deepEqual(overlapRuns(rows), [{ start: 0, end: 3 }]);
  assert.equal(sharedMinutes(rows, { start: 0, end: 3 }), 90);
});

test('only a plan not yet begun offers 옮길 계획 보기 (MaruneTodayTimelineTests.onlyAPlanNotYetBegunOffersTheMove)', () => {
  const ahead = day([['e1', 12, 0, 13, 0]], [['p2', 12, 30, 13, 30]]);
  assert.equal(offersMove(ahead, rowsOf(ahead), { start: 0, end: 2 }, NOW), true);
  // At 11:15 the routine has begun, so Plan keeps it where it is.
  const begun = day([['e1', 11, 0, 12, 0]], [['p2', 11, 0, 12, 0]]);
  assert.equal(offersMove(begun, rowsOf(begun), { start: 0, end: 2 }, NOW), false);
  const noPlan = day([['e1', 14, 0, 15, 0], ['e2', 14, 30, 15, 30]]);
  assert.equal(offersMove(noPlan, rowsOf(noPlan), { start: 0, end: 2 }, NOW), false);
});

test('a plan the user put or pinned is user-locked and offers no move (MaruneTodayFlowEntry.isMovablePlan)', () => {
  const put = day([['e1', 12, 0, 13, 0]], [['p2', 12, 30, 13, 30, { source: 'user', pinned: true }]]);
  assert.equal(offersMove(put, rowsOf(put), { start: 0, end: 2 }, NOW), false);
  const pinned = day([['e1', 12, 0, 13, 0]], [['p2', 12, 30, 13, 30, { pinned: true }]]);
  assert.equal(offersMove(pinned, rowsOf(pinned), { start: 0, end: 2 }, NOW), false);
});

test('a 보호 일정 blocks planning, so a plan over it offers the move (MaruneTodayFlowEntry.blocksPlanning)', () => {
  const data = day([], [['p2', 12, 30, 13, 30]]);
  data.life.push(life('점심', [2], 12 * 60, 13 * 60));
  const rows = rowsOf(data);
  assert.deepEqual(rows.map((r) => r.type), ['life', 'plan']);
  assert.deepEqual(overlapRuns(rows), [{ start: 0, end: 2 }]);
  assert.equal(sharedMinutes(rows, { start: 0, end: 2 }), 30);
  assert.equal(offersMove(data, rows, { start: 0, end: 2 }, NOW), true);
});

test('two plans that overlap offer the move, each blocking the other (MaruneTodayFlowEntry.offersMove)', () => {
  const data = day([], [['p1', 15, 0, 16, 0], ['p2', 15, 30, 16, 30]]);
  const rows = rowsOf(data);
  assert.equal(offersMove(data, rows, { start: 0, end: 2 }, NOW), true);
  assert.deepEqual(overlapRuns(rowsOf(day([], [['p1', 15, 0, 16, 0], ['p2', 16, 0, 17, 0]]))), []);
});
