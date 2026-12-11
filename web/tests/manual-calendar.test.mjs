import test from 'node:test';
import assert from 'node:assert/strict';
import { memoLayout, monthWeeks, shiftMemo } from '../core/calendar.js';
import { addPlan, movePlan, scheduleChoices } from '../core/manual-plan.js';
import { emptyData } from '../core/model.js';
import { applyPatch, undoEntry, undoProblem } from '../core/patch.js';
import { dayItems, findPlan, lifeUnder, makeRecord, readWeek, refillWeek, stampWeek } from '../core/week.js';

const week = '2026-12-07';
const date = '2026-12-08';
const now = `${week}T08:00`;
const task = { id: 't', title: '초안', project: null, status: 'todo', category: null, estimate: 120, due: date };
const routine = { key: 'r', title: '독서', project: null, level: 'maintain', minutes: 45 };
const life = { id: 'l', title: '수업', days: [1], start: 660, end: 720, from: null, to: null };
const seed = () => ({ ...emptyData(), tasks: [task], routines: [routine], life: [life] });

test('a 할 일 put in by hand works without a usual week, is occupied for replan, and links an execution record to the task', () => {
  const data = seed();
  const result = addPlan(data, { item: task.id, start: `${date}T13:00`, end: `${date}T14:00` }, now);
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

test('+ 기존 항목 offers resting routines, as iOS, and no completed task', () => {
  const data = seed();
  data.tasks.push({ ...task, id: 'done', status: 'done' });
  data.routines.push({ ...routine, key: 'resting', level: 'rest' });
  assert.deepEqual(scheduleChoices(data).map(({ key }) => key), [task.id, routine.key, 'resting']);
});

test('moving a baseline plan across weeks retains cancellation, records prevent moves, and undo restores both weeks', () => {
  // No 마감, which a move past it would meet first.
  const data = { ...seed(), tasks: [{ ...task, due: null }] };
  data.slots.push({ id: 'task-slot', item: task.id, days: [1], start: 780, end: 840, shortenable: false });
  data.weeks.push(stampWeek(data, week));
  const original = dayItems(data, date)[0].plan;
  const result = movePlan(data, original.id, { start: '2026-12-15T14:30', end: '2026-12-15T15:30' }, now);
  const moved = applyPatch(data, result.patch);
  assert.equal(findPlan(moved, original.id).plan.state, 'cancelled');
  assert.equal(dayItems(moved, '2026-12-15').length, 2);
  assert.equal(refillWeek(moved, moved.weeks.find((w) => w.week === week), 480).plans.length, 1);
  const recorded = { ...data, records: [makeRecord(data, { kind: 'block', id: original.id }, 'done')] };
  assert.match(movePlan(recorded, original.id, { start: `${date}T15:00`, end: `${date}T16:00` }, now).refusal, /바꿀 수 없어요/);
  assert.deepEqual(applyPatch(moved, undoEntry(data, result.patch, '옮기기').before).weeks, data.weeks);
});

test('an event crossing multiple weeks checks protection in the intervening weeks', () => {
  const data = { ...emptyData(), life: [{ ...life, from: '2026-12-15', to: '2026-12-15' }] };
  assert.deepEqual(lifeUnder(data, { start: '2026-12-07T12:00', end: '2026-12-28T00:00' }), ['수업 11:00–12:00']);
});

test('a month is drawn as the Mondays of the weeks it touches', () => {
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

test('a memo dragged on 월 moves by whole days and keeps its length and the rest of it', () => {
  const memo = { id: 'trip', title: '여행', start: '2026-12-30', end: '2027-01-01', category: 'c' };
  assert.deepEqual(shiftMemo(memo, 3), { ...memo, start: '2027-01-02', end: '2027-01-04' });
  assert.deepEqual(shiftMemo(memo, -30), { ...memo, start: '2026-11-30', end: '2026-12-02' });
  assert.deepEqual(shiftMemo(memo, 0), memo);
  assert.equal(memo.start, '2026-12-30');
});
