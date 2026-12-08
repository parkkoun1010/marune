// What Reflect counts (RF-01) on the example week: 카테고리별 시간 against the 보통 주 and the plan, 한 것 by record, how
// blocks ended, the 루틴, 프로젝트, and 할 일 cards, and 항목별. Expected numbers come from the preset's slots by hand.
// Run from web/: node --test tests/reflect-sums.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { NONE, saveEvent, deleteEvent } from '../core/week.js';
import { periodOf } from '../app/reflect/logic/period.js';
import { review, shares } from '../app/reflect/logic/review.js';
import { at, event, example, plan, recordOf, withPlan } from './reflect-fixture.mjs';

const AFTER = '2026-12-14T08:00'; // the week is over
const week = periodOf('week', '2026-12-07');
const row = (r, key) => r.categories.rows.find((x) => x.key === key);
const minutes = (r, key, basis) => row(r, key)?.minutes[basis] ?? 0;
function write(data, patch) {
  const out = { ...data };
  for (const [c, docs] of Object.entries(patch.put ?? {})) {
    const key = c === 'weeks' ? 'week' : 'id';
    out[c] = out[c].filter((x) => !docs.some((d) => d[key] === x[key])).concat(docs);
  }
  for (const [c, ids] of Object.entries(patch.remove ?? {})) out[c] = out[c].filter((x) => !ids.includes(x.id));
  return out;
}

test('a whole week with no change plans each 카테고리 exactly its 보통 주, and nothing is done without a record', () => {
  const r = review(example(), week, AFTER);
  // 학업: 과제 2h Mon, Wed, Sun + 팀 2h Tue, Thu, Sat. 건강: 운동 1h × 3. 취미: 기타 1h × 3, 독서 1h × 2. 성장: 영어 30m × 5, 포폴 2h.
  const expected = { study: 720, health: 180, hobby: 300, growth: 270 };
  for (const [key, m] of Object.entries(expected)) {
    assert.equal(minutes(r, key, 'usual'), m, key);
    assert.equal(minutes(r, key, 'plan'), m, key);
    assert.equal(minutes(r, key, 'done'), 0, key);
  }
  assert.deepEqual(r.records, { done: 0, partial: 0, missed: 0, unknown: 20, ongoing: 0 });
  assert.equal(r.categories.totals.plan, 1470);
});

test('한 것 counts 완료 at its plan, or at the minutes entered; 일부 at its minutes; 못 함 at nothing', () => {
  let data = example();
  data = {
    ...data,
    records: [
      recordOf(data, plan(data, 'exercise', 0, '19:00'), 'done'),
      recordOf(data, plan(data, 'exercise', 2, '19:00'), 'partial', 20),
      recordOf(data, plan(data, 'exercise', 4, '19:00'), 'missed'),
      recordOf(data, plan(data, 'english', 0, '08:00'), 'done', 25),
    ],
  };
  const r = review(data, week, AFTER);
  assert.equal(minutes(r, 'health', 'done'), 60 + 20);
  assert.equal(minutes(r, 'growth', 'done'), 25);
  assert.deepEqual(r.records, { done: 2, partial: 1, missed: 1, unknown: 16, ongoing: 0 });
});

test('the week that runs is read up to now, its 보통 주 too, and the block that runs counts as 진행 중', () => {
  const r = review(example(), week, '2026-12-09T16:00'); // Wednesday, during 과제 15:00–17:00
  // Started by then: Mon 영어 과제 운동, Tue 영어 팀 기타, Wed 영어 과제.
  const expected = { study: 360, health: 60, hobby: 60, growth: 90 };
  for (const [key, m] of Object.entries(expected)) {
    assert.equal(minutes(r, key, 'usual'), m, key);
    assert.equal(minutes(r, key, 'plan'), m, key);
  }
  assert.deepEqual(r.records, { done: 0, partial: 0, missed: 0, unknown: 7, ongoing: 1 });
  assert.equal(r.span.current, true);
});

test('an 일정 that pushes a plan out counts in its 카테고리, the pushed plan does not, and the 보통 주 stays', () => {
  let data = example();
  const saved = saveEvent(data, event('e1', '병원', at(2, '19:00'), at(2, '20:30'), { category: 'health' }), at(0, '07:00'));
  data = write(data, saved.patch);
  assert.deepEqual(saved.pushed.length, 1);
  const r = review(data, week, AFTER);
  assert.equal(minutes(r, 'health', 'usual'), 180);
  assert.equal(minutes(r, 'health', 'plan'), 120 + 90);
});

test('an 일정 with no 카테고리 counts under 카테고리 없음; a record outlives its deleted 일정', () => {
  let data = example();
  data = write(data, saveEvent(data, event('e2', '면접', at(1, '10:00'), at(1, '11:00')), at(0, '07:00')).patch);
  assert.equal(minutes(review(data, week, AFTER), NONE, 'plan'), 60);
  data = {
    ...data,
    records: [{
      id: 'rec:event:e2', ref: { kind: 'event', id: 'e2' }, date: '2026-12-08', status: 'done', minutes: null, task: null,
      title: '면접', category: null, item: null, start: at(1, '10:00'), end: at(1, '11:00'), at: '2026-12-08T03:00:00.000Z',
    }],
  };
  data = write(data, deleteEvent(data, 'e2', at(2, '07:00')).patch);
  const r = review(data, week, AFTER);
  assert.equal(minutes(r, NONE, 'plan'), 60);
  assert.equal(minutes(r, NONE, 'done'), 60);
});

test('shares sum to 100 by the largest remainder, larger minutes first on a tie', () => {
  assert.deepEqual(shares([1, 1, 1]), [34, 33, 33]);
  assert.deepEqual(shares([10, 20, 10]), [25, 50, 25]);
  assert.deepEqual(shares([1, 2]), [33, 67]);
  assert.deepEqual(shares([0, 0]), [0, 0]);
  const r = review(example(), week, AFTER);
  for (const basis of ['usual', 'plan']) assert.equal(r.categories.rows.reduce((a, x) => a + x.percent[basis], 0), 100);
});

test('an archived 카테고리 shows only with time, and every active one shows', () => {
  let data = example();
  data = { ...data, categories: data.categories.concat([{ key: 'old', name: '예전', color: '#194F5D', parent: null, archived: true, order: 9, createdAt: '2026-01-01T00:00:00.000Z' }]) };
  const r = review(data, week, AFTER);
  assert.deepEqual(r.categories.rows.map((x) => x.key), ['study', 'health', 'hobby', 'growth']);
});

test('the 루틴 card counts blocks and 완료 apart from 일부: blocks first, then routines without, resting ones last', () => {
  let data = example();
  const routine = (key, title, level) => ({ key, title, notes: '', category: 'hobby', project: null, level, minutes: 30, weeklyTarget: 1, minimumCount: null, availability: { kind: 'anytime' }, archived: false, order: 9, createdAt: '2026-12-01T00:00:00.000Z' });
  data = {
    ...data,
    records: [
      recordOf(data, plan(data, 'exercise', 0, '19:00'), 'done'),
      recordOf(data, plan(data, 'exercise', 2, '19:00'), 'partial', 30),
    ],
    routines: data.routines.map((r) => (r.key === 'guitar' ? { ...r, level: 'rest' } : r))
      .concat([routine('piano', '피아노', 'rest'), routine('meditation', '명상', 'maintain')]),
  };
  const cards = review(data, week, AFTER).routines;
  const exercise = cards.find((c) => c.key === 'exercise');
  assert.deepEqual({ planned: exercise.planned, done: exercise.done, partial: exercise.partial }, { planned: 3, done: 1, partial: 1 });
  // 영어 5 blocks, then 기타 and 운동 3 each by title, 독서 2; 기타 rests now but had blocks, so it keeps its count.
  assert.deepEqual(cards.map((c) => c.key), ['english', 'guitar', 'exercise', 'reading', 'meditation', 'piano']);
  assert.equal(cards.find((c) => c.key === 'guitar').resting, true);
});

test('the 프로젝트 card counts its 할 일 now (보류 apart) and the 한 것 of its blocks', () => {
  let data = example();
  data = {
    ...data,
    records: [recordOf(data, plan(data, 'team', 1, '15:00'), 'partial', 45), recordOf(data, plan(data, 'team', 3, '15:00'), 'done')],
    tasks: data.tasks.map((t) => (t.id === 'slides' ? { ...t, status: 'done', doneAt: '2026-12-09T09:00:00.000Z' } : t.id === 'report' ? { ...t, status: 'hold' } : t)),
  };
  const team = review(data, week, AFTER).projects.find((p) => p.key === 'team');
  assert.equal(team.minutes, 45 + 120);
  assert.deepEqual({ steps: team.steps, stepsDone: team.stepsDone, stepsOnHold: team.stepsOnHold }, { steps: 1, stepsDone: 1, stepsOnHold: 1 });
});

test('the 할 일 card counts 할 일 outside projects: done in the period, left now, and the nearest deadline', () => {
  let data = example();
  const task = (id, title, extra) => ({ id, title, notes: '', project: null, category: 'study', status: 'todo', critical: false, estimate: 60, due: null, doneAt: null, order: 9, createdAt: '2026-12-01T00:00:00.000Z', ...extra });
  data = {
    ...data,
    tasks: data.tasks.concat([
      task('a', '독후감', { status: 'done', doneAt: '2026-12-08T03:00:00.000Z' }), // done in the week (Tue 12:00 KST)
      task('b', '서류', { due: '2026-12-20' }),
      task('c', '신청', { due: '2026-12-15T10:00' }),
      task('d', '정리', { due: '2026-12-15T10:00', status: 'doing' }),
      task('e', '예전 일', { status: 'done', doneAt: '2026-11-20T03:00:00.000Z' }),
    ]),
  };
  const card = review(data, week, AFTER).tasks;
  assert.equal(card.done, 1);
  assert.equal(card.left, 3);
  assert.deepEqual(card.nearest, { titles: ['신청', '정리'], due: '2026-12-15T10:00' });
});

test('항목별 lists each item with blocks, the biggest plan first, with a routine target on a week', () => {
  const items = review(example(), week, AFTER).items;
  assert.equal(items[0].planned, 360); // 과제 and 팀 프로젝트 are 6h each; titles break the tie
  assert.deepEqual(items.slice(0, 2).map((i) => i.key).sort(), ['assignment', 'team']);
  assert.equal(items.find((i) => i.key === 'exercise').target, 3);
  assert.equal(review(example(), periodOf('month', '2026-12-07'), AFTER).items.find((i) => i.key === 'exercise').target, null);
});

test('a cancelled plan is not counted, unless it was recorded', () => {
  let data = example();
  const p = plan(data, 'portfolio', 5, '14:00');
  data = withPlan(data, p.id, { state: 'cancelled' });
  assert.equal(minutes(review(data, week, AFTER), 'growth', 'plan'), 150);
  data = { ...data, records: [recordOf(data, p, 'done')] };
  assert.equal(minutes(review(data, week, AFTER), 'growth', 'plan'), 270);
});
