import test from 'node:test';
import assert from 'node:assert/strict';
import { memoLayout, monthWeeks, stepDate } from '../core/calendar.js';
import { placePlan, scheduleChoices } from '../core/manual-plan.js';
import { emptyData } from '../core/model.js';
import { applyPatch, undoEntry, undoProblem } from '../core/patch.js';
import { dayItems, findPlan, lifeUnder, makeRecord, readWeek, refillWeek, stampWeek } from '../core/week.js';

const week = '2026-12-07';
const date = '2026-12-08';
const now = `${week}T08:00`;
const task = { id: 't', title: '초안', project: null, status: 'todo', category: null, estimate: 120, due: date };
const routine = { key: 'r', title: '독서', project: null, level: 'maintain', minutes: 45 };
const life = { id: 'l', title: '수업', days: [1], start: 660, end: 720, from: null, to: null };
const request = { item: task.id, date, start: 780, end: 840 };
const seed = () => ({ ...emptyData(), tasks: [task], routines: [routine], life: [life] });

test('direct placement works without a usual week, is occupied for replan, and links an execution record to the task', () => {
  const data = seed();
  const result = placePlan(data, request, now);
  const saved = applyPatch(data, result.patch);
  const doc = saved.weeks[0];
  const ref = { kind: 'block', id: result.plan.id };
  assert.equal(findPlan(saved, ref.id).plan.pinned, true);
  assert.equal(dayItems(saved, date)[0].title, '초안');
  const read = readWeek(saved, doc, 480);
  assert.ok(read.blocks.some((block) => block.kind === 'event' && block.day === 1 && block.start === 780 && block.end === 840));
  assert.equal(read.deadlines[0].ownPlannedMinutes, 60);
  const logged = makeRecord(saved, ref, 'done');
  assert.equal(logged.task, task.id);
  assert.equal(undoProblem({ ...saved, records: [logged] }, undoEntry(data, result.patch, '배치')), 'recorded');
});

test('plans cannot cross fixed events, other plans, protection, or the end of a day', () => {
  let data = seed();
  data.events.push({ id: 'e', title: '약속', start: `${date}T15:00`, end: `${date}T16:00` });
  data.slots.push({ id: 'rest', free: true, days: [1], start: 990, end: 1080, rest: 60 });
  for (const [start, end, message] of [[660, 700, /보호 일정/], [915, 960, /다른 계획이나 일정/],
    [1020, 1050, /꼭 쉬는 시간/], [1410, 1470, /같은 날/]]) {
    assert.match(placePlan(data, { ...request, start, end }, now).error, message);
  }
  data = applyPatch(data, placePlan(data, request, now).patch);
  assert.match(placePlan(data, { ...request, item: routine.key, end: request.start + 45 }, now).error, /다른 계획/);
});

test('routine placement preserves its length and excludes resting routines and completed tasks', () => {
  const data = seed();
  data.tasks.push({ ...task, id: 'done', status: 'done' });
  data.routines.push({ ...routine, key: 'resting', level: 'rest' });
  assert.deepEqual(scheduleChoices(data).map(({ key }) => key), [task.id, routine.key]);
  assert.match(placePlan(data, { ...request, item: routine.key }, now).error, /한 회 시간/);
  assert.ok(placePlan(data, { ...request, item: routine.key, end: 825 }, now).patch);
  assert.match(placePlan(data, { ...request, item: 'done' }, now).error, /고를|골라/);
  assert.match(placePlan(data, { ...request, date: '2026-12-06' }, now).error, /앞으로/);
});

test('moving a baseline plan across weeks retains cancellation, records prevent moves, and undo restores both weeks', () => {
  const data = seed();
  data.slots.push({ id: 'task-slot', item: task.id, days: [1], start: 780, end: 840, shortenable: false });
  data.weeks.push(stampWeek(data, week));
  const original = dayItems(data, date)[0].plan;
  const result = placePlan(data, { ...request, id: original.id, date: '2026-12-15', start: 870, end: 930 }, now);
  const moved = applyPatch(data, result.patch);
  assert.equal(findPlan(moved, original.id).plan.state, 'cancelled');
  assert.equal(dayItems(moved, '2026-12-15').length, 2);
  assert.equal(refillWeek(moved, moved.weeks.find((w) => w.week === week), 480).plans.length, 1);
  const recorded = { ...data, records: [makeRecord(data, { kind: 'block', id: original.id }, 'done')] };
  assert.match(placePlan(recorded, { ...request, id: original.id }, now).error, /바뀐 계획/);
  assert.deepEqual(applyPatch(moved, undoEntry(data, result.patch, '옮기기').before).weeks, data.weeks);
});

test('an event crossing multiple weeks checks protection in the intervening weeks', () => {
  const data = { ...emptyData(), life: [{ ...life, from: '2026-12-15', to: '2026-12-15' }] };
  assert.deepEqual(lifeUnder(data, { start: '2026-12-07T12:00', end: '2026-12-28T00:00' }), ['수업']);
});

test('calendar navigation keeps dates on day and week changes and clamps at month and leap-year ends', () => {
  assert.equal(stepDate('2026-12-31', 'day', 1), '2027-01-01');
  assert.equal(stepDate('2026-12-31', 'week', 1), '2027-01-07');
  assert.equal(stepDate('2028-01-31', 'month', 1), '2028-02-29');
  assert.equal(stepDate('2028-02-29', 'year', -1), '2027-02-28');
  assert.deepEqual(monthWeeks('2026-12'), ['2026-11-30', '2026-12-07', '2026-12-14', '2026-12-21', '2026-12-28']);
});

test('multi-day memos are clipped to one bar per week and drawn longest first with overflow counts', () => {
  const memos = [{ id: 'one', start: '2026-12-08', end: '2026-12-08' },
    { id: 'long', start: '2026-12-06', end: '2026-12-16' }, { id: 'mid', start: '2026-12-08', end: '2026-12-09' }];
  const layout = memoLayout(memos, week);
  assert.deepEqual(layout.bars.map(({ memo, start, end, lane }) => [memo.id, start, end, lane]), [['long', 0, 6, 0], ['mid', 1, 2, 1]]);
  assert.deepEqual(layout.hidden, [0, 1, 0, 0, 0, 0, 0]);
  assert.deepEqual(memoLayout(memos, '2026-12-14').bars.map(({ memo, start, end }) => [memo.id, start, end]), [['long', 0, 2]]);
});
