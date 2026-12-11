// What Reflect counts (RF-01, RF-02) on the example week: 카테고리별 시간 of the counted blocks, 한 것 by record, how
// blocks ended, the 루틴, 프로젝트, and 할 일 cards, 항목별, the records no block holds, and the older 돌아보기.
// Expected numbers come from the preset's slots by hand. Run from web/: node --test tests/reflect-sums.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { saveEvent, deleteEvent } from '../core/week.js';
import { periodOf } from '../app/reflect/logic/period.js';
import { edgeColor, lookBack, review, shares } from '../app/reflect/logic/review.js';
import { at, event, example, plan, recordOf, withPlan } from './reflect-fixture.mjs';

const AFTER = '2026-12-14T08:00'; // the week is over
const DURING = '2026-12-09T16:00'; // Wednesday, during 과제 15:00–17:00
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
const eventRecord = (id, title, start, end, status, extra = {}) => ({
  id: `rec:event:${id}`, ref: { kind: 'event', id }, date: start.slice(0, 10), status, minutes: null, task: null,
  title, category: null, item: null, start, end, at: '2026-12-08T03:00:00.000Z', ...extra,
});

test('R13: a whole week with no change plans each 카테고리 its slots, against 계획 and 한 것 only', () => {
  const r = review(example(), week, AFTER);
  // 학업: 과제 2h Mon, Wed, Sun + 팀 2h Tue, Thu, Sat. 건강: 운동 1h × 3. 취미: 기타 1h × 3, 독서 1h × 2. 성장: 영어 30m × 5, 포폴 2h.
  const expected = { study: 720, health: 180, hobby: 300, growth: 270 };
  for (const [key, m] of Object.entries(expected)) {
    assert.equal(minutes(r, key, 'plan'), m, key);
    assert.equal(minutes(r, key, 'done'), 0, key);
  }
  assert.deepEqual(Object.keys(r.categories.totals), ['plan', 'done']);
  assert.deepEqual(r.records, { done: 0, partial: 0, missed: 0, unknown: 20, ongoing: 0 });
  assert.equal(r.categories.totals.plan, 1470);
});

test('R16: 한 것 counts 완료 at its plan whatever minutes it holds, 일부 at its minutes, 못 함 at nothing', () => {
  let data = example();
  data = {
    ...data,
    records: [
      recordOf(data, plan(data, 'exercise', 0, '19:00'), 'done'),
      recordOf(data, plan(data, 'exercise', 2, '19:00'), 'partial', 20),
      recordOf(data, plan(data, 'exercise', 4, '19:00'), 'missed'),
      recordOf(data, plan(data, 'english', 0, '08:00'), 'done', 25), // an old 완료 with minutes entered
    ],
  };
  const r = review(data, week, AFTER);
  assert.equal(minutes(r, 'health', 'done'), 60 + 20);
  assert.equal(minutes(r, 'growth', 'done'), 30);
  assert.deepEqual(r.records, { done: 2, partial: 1, missed: 1, unknown: 16, ongoing: 0 });
});

test('the week that runs is read up to now, and the block that runs counts as 진행 중', () => {
  const r = review(example(), week, DURING);
  // Started by then: Mon 영어 과제 운동, Tue 영어 팀 기타, Wed 영어 과제.
  const expected = { study: 360, health: 60, hobby: 60, growth: 90 };
  for (const [key, m] of Object.entries(expected)) assert.equal(minutes(r, key, 'plan'), m, key);
  assert.deepEqual(r.records, { done: 0, partial: 0, missed: 0, unknown: 7, ongoing: 1 });
  assert.equal(r.span.current, true);
});

test('an 일정 with a 카테고리 counts in it, and the plan it pushes out does not', () => {
  let data = example();
  const saved = saveEvent(data, event('e1', '병원', at(2, '19:00'), at(2, '20:30'), { category: 'health' }), at(0, '07:00'));
  data = write(data, saved.patch);
  assert.deepEqual(saved.pushed.length, 1);
  assert.equal(minutes(review(data, week, AFTER), 'health', 'plan'), 120 + 90);
});

test('R15 R17: an 일정 with no 카테고리 counts nowhere: no 카테고리 없음 row, no record, no row in 항목별 or 일정별', () => {
  let data = example();
  data = write(data, saveEvent(data, event('e2', '면접', at(1, '10:00'), at(1, '11:00')), at(0, '07:00')).patch);
  data = { ...data, records: [eventRecord('e2', '면접', at(1, '10:00'), at(1, '11:00'), 'done')] };
  const r = review(data, week, AFTER);
  assert.deepEqual(r.categories.rows.map((x) => x.key), ['study', 'health', 'hobby', 'growth']);
  assert.equal(r.categories.totals.plan, 1470);
  assert.equal(r.records.done, 0);
  assert.equal(r.blocks.some((b) => b.ref.id === 'e2'), false);
  assert.equal(r.items.some((i) => i.id === 'e2'), false);
  assert.equal(r.unlinked, 0); // its record has its 일정: it is not unlinked, only not counted
});

test('R39: a record whose 일정 was deleted is no longer counted, and is unlinked in its period only', () => {
  let data = example();
  data = write(data, saveEvent(data, event('e3', '병원', at(1, '10:00'), at(1, '11:00'), { category: 'health' }), at(0, '07:00')).patch);
  data = { ...data, records: [eventRecord('e3', '병원', at(1, '10:00'), at(1, '11:00'), 'done', { category: 'health' })] };
  assert.equal(minutes(review(data, week, AFTER), 'health', 'done'), 60);
  data = write(data, deleteEvent(data, 'e3', at(2, '07:00')).patch);
  const r = review(data, week, AFTER);
  assert.equal(minutes(r, 'health', 'plan'), 180);
  assert.equal(minutes(r, 'health', 'done'), 0);
  assert.equal(r.unlinked, 1);
  assert.equal(review(data, periodOf('week', '2026-11-30'), AFTER).unlinked, 0);
});

test('R17: a cancelled plan does not count, even with a record', () => {
  let data = example();
  const p = plan(data, 'portfolio', 5, '14:00');
  data = withPlan(data, p.id, { state: 'cancelled' });
  assert.equal(minutes(review(data, week, AFTER), 'growth', 'plan'), 150);
  data = { ...data, records: [recordOf(data, p, 'done')] };
  const r = review(data, week, AFTER);
  assert.equal(minutes(r, 'growth', 'plan'), 150);
  assert.equal(r.records.done, 0);
});

test('shares sum to 100 by the largest remainder, larger minutes first on a tie', () => {
  assert.deepEqual(shares([1, 1, 1]), [34, 33, 33]);
  assert.deepEqual(shares([10, 20, 10]), [25, 50, 25]);
  assert.deepEqual(shares([1, 2]), [33, 67]);
  assert.deepEqual(shares([0, 0]), [0, 0]);
  const r = review(example(), week, AFTER);
  assert.equal(r.categories.rows.reduce((a, x) => a + x.percent.plan, 0), 100);
});

test('R14: an archived 카테고리 shows only with time, after the active ones, without its color', () => {
  let data = example();
  data = { ...data, categories: data.categories.concat([{ key: 'old', name: '예전', color: '#194F5D', parent: null, archived: true, order: 0, createdAt: '2026-01-01T00:00:00.000Z' }]) };
  assert.deepEqual(review(data, week, AFTER).categories.rows.map((x) => x.key), ['study', 'health', 'hobby', 'growth']);
  data = write(data, saveEvent(data, event('e4', '정리', at(1, '20:00'), at(1, '21:00'), { category: 'old' }), at(0, '07:00')).patch);
  const r = review(data, week, AFTER);
  assert.deepEqual(r.categories.rows.map((x) => x.key), ['study', 'health', 'hobby', 'growth', 'old']);
  assert.equal(row(r, 'old').color, null);
  assert.equal(row(r, 'study').color, '#1B76E7');
});

test('R18: a period with no planned time has no rows, and both bars are empty tracks', () => {
  const r = review(example(), periodOf('week', '2026-11-30'), AFTER);
  assert.equal(r.categories.totals.plan, 0);
  assert.deepEqual(r.categories.bars, { plan: [], done: [] });
});

test('R19: a color under 3:1 on the card gets the edge iOS computes; one that reaches 3:1 gets none', () => {
  assert.equal(edgeColor('#194F5D'), '#396C7B');
  assert.equal(edgeColor('#581E83'), '#824CB2');
  assert.equal(edgeColor('#6B1D2A'), '#9E4C54');
  for (const color of ['#1B76E7', '#C74007', '#067D4D', '#AD51A7', '#9B852B']) assert.equal(edgeColor(color), null, color);
  assert.equal(edgeColor('#000000') != null, true);
});

test('R20: the 루틴 card counts blocks, 완료 apart from 일부, and 완료 at their usual size: blocks first, then routines without, resting ones last', () => {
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
  assert.deepEqual({ planned: exercise.planned, done: exercise.done, partial: exercise.partial, normal: exercise.normal }, { planned: 3, done: 1, partial: 1, normal: 1 });
  // 영어 5 blocks, then 기타 and 운동 3 each by title, 독서 2; 기타 rests now but had blocks, so it keeps its count.
  assert.deepEqual(cards.map((c) => c.key), ['english', 'guitar', 'exercise', 'reading', 'meditation', 'piano']);
  assert.equal(cards.find((c) => c.key === 'guitar').resting, true);
});

test('R24: the 프로젝트 card counts its 할 일 now (보류 apart) and the 한 것 of its counted blocks', () => {
  let data = example();
  data = {
    ...data,
    records: [recordOf(data, plan(data, 'team', 1, '15:00'), 'partial', 45), recordOf(data, plan(data, 'team', 3, '15:00'), 'done', 100)],
    tasks: data.tasks.map((t) => (t.id === 'slides' ? { ...t, status: 'done', doneAt: '2026-12-09T09:00:00.000Z' } : t.id === 'report' ? { ...t, status: 'hold' } : t)),
  };
  const team = review(data, week, AFTER).projects.find((p) => p.key === 'team');
  assert.equal(team.minutes, 45 + 120);
  assert.deepEqual({ steps: team.steps, stepsDone: team.stepsDone, stepsOnHold: team.stepsOnHold }, { steps: 1, stepsDone: 1, stepsOnHold: 1 });
});

test('R26: the 할 일 card counts 할 일 outside projects with a 카테고리: done in the period, left now, and the nearest deadline', () => {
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
      task('f', '분류 없는 일', { category: null, status: 'done', doneAt: '2026-12-08T03:00:00.000Z' }),
      task('g', '분류 없는 마감', { category: null, due: '2026-12-10' }),
    ]),
  };
  const card = review(data, week, AFTER).tasks;
  assert.equal(card.done, 1);
  assert.equal(card.left, 3);
  assert.deepEqual(card.nearest, { titles: ['신청', '정리'], due: '2026-12-15T10:00' });
});

test('R33: 항목별 groups the counted blocks by item, the biggest plan first', () => {
  const items = review(example(), week, AFTER).items;
  assert.equal(items[0].planned, 360); // 과제 and 팀 프로젝트 are 6h each; titles break the tie
  assert.deepEqual(items.slice(0, 2).map((i) => i.key), ['project|assignment', 'project|team']);
  const exercise = items.find((i) => i.key === 'routine|exercise');
  assert.equal(exercise.routine, true);
  assert.deepEqual(exercise.kinds, ['unknown', 'unknown', 'unknown']);
});

test('R33: an 일정 of a project is under that project; one without a project is a row of its own', () => {
  let data = example();
  data = write(data, saveEvent(data, event('e5', '팀 회의', at(0, '21:00'), at(0, '22:00'), { category: 'study', project: 'team' }), at(0, '07:00')).patch);
  data = write(data, saveEvent(data, event('e6', '병원', at(1, '10:00'), at(1, '11:00'), { category: 'health' }), at(0, '07:00')).patch);
  const items = review(data, week, AFTER).items;
  assert.equal(items.find((i) => i.key === 'project|team').planned, 360 + 60);
  const own = items.find((i) => i.id === 'e6');
  assert.deepEqual({ title: own.title, routine: own.routine, planned: own.planned }, { title: '병원', routine: false, planned: 60 });
});

test('R34: a routine has its weekly target on a week only; none for 0; a band with its 최소', () => {
  let data = example();
  const target = (r, key) => r.items.find((i) => i.key === `routine|${key}`).target;
  assert.deepEqual(target(review(data, week, AFTER), 'exercise'), { kind: 'desired', desired: 3, minimum: null });
  assert.equal(target(review(data, periodOf('month', '2026-12-07'), AFTER), 'exercise').kind, 'unknown');
  data = { ...data, routines: data.routines.map((r) => (r.key === 'exercise' ? { ...r, weeklyTarget: 0 } : r.key === 'guitar' ? { ...r, minimumCount: 5 } : r)) };
  const r = review(data, week, AFTER);
  assert.equal(target(r, 'exercise').kind, 'none');
  assert.deepEqual(target(r, 'guitar'), { kind: 'band', desired: 3, minimum: 3 });
});

test('R34: a past week keeps a target only for a routine made before it began; the week that runs has it', () => {
  let data = example();
  data = { ...data, routines: data.routines.map((r) => (r.key === 'exercise' ? { ...r, createdAt: '2026-12-08T00:00:00.000Z' } : r)) };
  const target = (r) => r.items.find((i) => i.key === 'routine|exercise').target;
  assert.equal(target(review(data, week, AFTER)).kind, 'unknown');
  assert.equal(target(review(data, week, DURING)).kind, 'desired');
});

test('R44: 돌아보기 lists every plan and 일정 of the period and how each ended without now, by item', () => {
  let data = example();
  const p = plan(data, 'portfolio', 5, '14:00');
  data = withPlan(data, p.id, { state: 'cancelled' });
  data = {
    ...data,
    records: [
      recordOf(data, plan(data, 'exercise', 0, '19:00'), 'done'),
      recordOf(data, plan(data, 'exercise', 2, '19:00'), 'partial', 20),
      recordOf(data, plan(data, 'exercise', 4, '19:00'), 'missed'),
    ],
  };
  const lb = lookBack(data, week, AFTER);
  assert.equal(lb.facts.length, 20); // the cancelled 포트폴리오 too
  assert.deepEqual(lb.commitments.map((c) => c.key), [
    'project|assignment', 'project|portfolio', 'project|team', 'routine|english', 'routine|exercise', 'routine|guitar', 'routine|reading']);
  const exercise = lb.commitments.find((c) => c.key === 'routine|exercise');
  assert.deepEqual(exercise.target, { kind: 'desired', desired: 3, minimum: null });
  assert.deepEqual(exercise.coverage, { by: 'occurrences', planned: 3, done: 1, partial: 1, missed: 1, unknown: 0, ongoing: 0 });
  assert.equal(exercise.complete, 'exact');
  const team = lb.commitments.find((c) => c.key === 'project|team');
  assert.equal(team.target.kind, 'unknown');
  assert.deepEqual(team.coverage, { by: 'duration', planned: 360, done: 0, partial: 0, missed: 0, unknown: 360, ongoing: 0 });
  assert.equal(team.complete, 'incomplete');
  assert.equal(lb.commitments.find((c) => c.key === 'project|portfolio').coverage.unknown, 120);
});

test('R44: in the week that runs, a block that runs without a record is 기록 없음, and an item with every block recorded is 진행 중', () => {
  let data = example();
  data = { ...data, records: [recordOf(data, plan(data, 'exercise', 0, '19:00'), 'done'), recordOf(data, plan(data, 'exercise', 2, '19:00'), 'done')] };
  const lb = lookBack(data, week, DURING);
  assert.equal(lb.facts.find((f) => f.start === at(2, '15:00')).kind, 'unknown');
  const exercise = lb.commitments.find((c) => c.key === 'routine|exercise');
  assert.equal(exercise.coverage.done, 1);
  assert.equal(exercise.complete, 'provisional');
});
