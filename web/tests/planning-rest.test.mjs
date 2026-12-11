// 꼭 쉬는 시간 is protected time (AGENTS.md): neither 시간 잡기 nor 계획 세우기 puts a plan in it. A web departure from
// iOS u1, whose engine reads no 보통 주 slot (RecurringTimePatternDomain.swift:23-25). It is the end of its 자유 slot, as
// the 보통 주 shows it (core/week.js) and as a plan put in by hand may not go there (core/manual-plan.js).
import test from 'node:test';
import assert from 'node:assert/strict';
import { findTime } from '../core/planning/request.js';
import { planWeek } from '../core/planning/weekly.js';
import { NOW, emptyData, task, routine, life, event, planOf, weekDoc } from './planning-fixture.mjs';

const WED = 2, THU = 3, FRI = 4, SAT = 5, SUN = 6;
const H = 60;
const THU_START = new Date(2026, 11, 10, 0, 0);

/** Keeps only `windows` ([start, end] minutes) of each of `days` free; the rest is 보호 일정. */
function onlyFree(data, days, windows) {
  for (const day of days) {
    let cursor = 0;
    for (const [start, end] of [...windows, [1440, 1440]]) {
      if (start > cursor) data.life.push(life(`막힌 시간 ${day}:${cursor}`, [day], cursor, start));
      cursor = end;
    }
  }
  return data;
}

const freeSlot = (id, days, start, end, rest, over = {}) => ({ id, free: true, days, start, end, rest, ...over });

function withTask() {
  const data = emptyData();
  data.tasks.push(task('t1', { title: '보고서' }));
  return data;
}

/** 시간 잡기 for t1 from now to the end of Wednesday. */
const ask = (data, minutes) => findTime({ data, now: NOW, task: 't1', minutes, period: { start: NOW, end: THU_START } });
/** Every block of every 가능한 구성, as [date, start, end]. */
const spans = (out) => out.choices.flatMap((p) => p.adds.map((a) => [a.date, a.start, a.end]));

function reviewOf(out) {
  assert.equal(out.kind, 'review', JSON.stringify(out).slice(0, 400));
  return out.review;
}
const added = (review) => review.changes.adds.map((a) => [a.date, a.start, a.end]);

test('시간 잡기 never puts a plan in 꼭 쉬는 시간', () => {
  const data = onlyFree(withTask(), [WED], [[13 * H, 14 * H], [19 * H, 22 * H]]);
  data.slots.push(freeSlot('evening', [WED], 19 * H, 22 * H, 3 * H));
  const out = ask(data, H);
  assert.equal(out.kind, 'proposal');
  assert.deepEqual(spans(out), [['2026-12-09', 13 * H, 14 * H]]);
});

test('계획 세우기 never puts a plan in 꼭 쉬는 시간', () => {
  const data = onlyFree(emptyData(), [WED, THU, FRI, SAT, SUN], [[19 * H, 22 * H]]);
  data.slots.push(freeSlot('evening', [THU, FRI], 19 * H, 22 * H, 3 * H));
  data.routines.push(routine('walk', { title: '산책', minutes: H, weeklyTarget: 5 }));
  const review = reviewOf(planWeek({ data, now: NOW }));
  assert.deepEqual(added(review), [['2026-12-09', 19 * H, 20 * H], ['2026-12-12', 19 * H, 20 * H], ['2026-12-13', 19 * H, 20 * H]]);
});

test('계획 세우기 never moves a plan into 꼭 쉬는 시간', () => {
  // Saturday 19:00–22:00 and Sunday 19:00–20:00 are open; an 일정 covers the plan at Saturday 19:00.
  const data = onlyFree(emptyData(), [WED, THU, FRI], []);
  onlyFree(data, [SAT], [[19 * H, 22 * H]]);
  onlyFree(data, [SUN], [[19 * H, 20 * H]]);
  data.slots.push(freeSlot('evening', [SAT], 20 * H, 22 * H, 2 * H));
  data.routines.push(routine('walk', { title: '산책', minutes: H, weeklyTarget: 1 }));
  data.weeks.push(weekDoc([planOf('p1', 'walk', new Date(2026, 11, 12, 19), new Date(2026, 11, 12, 20))]));
  data.events.push(event('약속', new Date(2026, 11, 12, 19), new Date(2026, 11, 12, 20)));
  const review = reviewOf(planWeek({ data, now: NOW }));
  assert.deepEqual(review.changes.moves.map((m) => [m.to.date, m.to.start, m.to.end]), [['2026-12-13', 19 * H, 20 * H]]);
  assert.deepEqual(added(review), []);
});

test('a 자유 slot without 꼭 쉬는 시간 is still free time', () => {
  const data = onlyFree(withTask(), [WED], [[13 * H, 16 * H], [19 * H, 22 * H]]);
  data.slots.push(freeSlot('afternoon', [WED], 13 * H, 16 * H, 3 * H), freeSlot('evening', [WED], 19 * H, 22 * H, 0));
  const out = ask(data, 3 * H);
  assert.equal(out.kind, 'proposal');
  assert.deepEqual(spans(out), [['2026-12-09', 19 * H, 22 * H]]);
});

test('꼭 쉬는 시간 holds only on the dates its 자유 slot is in force', () => {
  const data = onlyFree(emptyData(), [WED, THU, FRI, SAT, SUN], [[19 * H, 22 * H]]);
  const all = [0, 1, 2, 3, 4, 5, 6];
  // In force through Thursday, and again from next Monday: Friday to Sunday are free.
  data.slots.push(freeSlot('until', all, 19 * H, 22 * H, 3 * H, { to: '2026-12-10' }),
    freeSlot('next', all, 19 * H, 22 * H, 3 * H, { from: '2026-12-14' }));
  data.routines.push(routine('walk', { title: '산책', minutes: H, weeklyTarget: 5 }));
  const review = reviewOf(planWeek({ data, now: NOW }));
  assert.deepEqual(added(review), [['2026-12-11', 19 * H, 20 * H], ['2026-12-12', 19 * H, 20 * H], ['2026-12-13', 19 * H, 20 * H]]);
});

test('part of a 자유 slot as 꼭 쉬는 시간 keeps just those minutes, at its end', () => {
  const data = onlyFree(withTask(), [WED], [[19 * H, 22 * H]]);
  data.slots.push(freeSlot('evening', [WED], 19 * H, 22 * H, H));
  const two = ask(data, 2 * H);
  assert.equal(two.kind, 'proposal');
  assert.deepEqual(spans(two), [['2026-12-09', 19 * H, 21 * H]]);
  assert.notEqual(ask(data, 3 * H).kind, 'proposal');
});
