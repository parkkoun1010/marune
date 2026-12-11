// 시간 잡기 (P77, P12, P78, W53, A52, D38, D39): the iOS WorkItemPlanningRequestDomainTests cases on the web's
// stored model. Each test names the Swift test it ports.
import test from 'node:test';
import assert from 'node:assert/strict';
import { findTime, applyFoundTime, requestPeriod, existingCoverage } from '../core/planning/request.js';
import { NOW, MONDAY, emptyData, later, task, routine, life, event, planOf, weekDoc, record } from './planning-fixture.mjs';

const keyDate = (key) => { const [y, m, d] = key.split('-').map(Number); return new Date(y, m - 1, d); };
const startOf = (add) => later(add.start, keyDate(add.date));
const endOf = (add) => later(add.end, keyDate(add.date));
const length = (add) => add.end - add.start;

function withTask(over = {}, extra = (d) => d) {
  const data = emptyData();
  data.tasks.push(task('t1', { title: '보고서', ...over }));
  return extra(data);
}

const ask = (data, minutes, start, end, more = {}) =>
  findTime({ data, now: NOW, task: 't1', minutes, period: { start, end }, ...more });

test('nil-effort task gets one exact requested block (nilEffortStandaloneRequestProducesExactProposal)', () => {
  const data = withTask();
  const before = JSON.stringify(data);
  const out = ask(data, 120, later(120), later(480));
  assert.equal(out.kind, 'proposal');
  assert.equal(out.proposal.adds.length, 1);
  const [add] = out.proposal.adds;
  assert.equal(length(add), 120);
  assert.ok(startOf(add) >= later(120) && endOf(add) <= later(480));
  assert.equal(JSON.stringify(data), before, 'planning writes nothing');
});

test('an estimate is neither rewritten nor deducted (nonNilEstimateIsNotRewrittenOrDeducted)', () => {
  const data = withTask({ estimate: 45 });
  const out = ask(data, 120, later(60), later(360));
  assert.equal(out.kind, 'proposal');
  assert.equal(length(out.proposal.adds[0]), 120);
  assert.equal(data.tasks[0].estimate, 45);
});

test('today period starts after now on a quarter hour (todayPeriodProducesStrictlyFutureCandidate)', () => {
  const now = new Date(2026, 11, 9, 10, 7, 30);
  const data = withTask();
  const out = findTime({ data, now, task: 't1', minutes: 60, period: { start: later(-60, now), end: later(360, now) } });
  assert.equal(out.kind, 'proposal');
  const start = startOf(out.proposal.adds[0]);
  assert.ok(start > now);
  assert.equal(start.getMinutes() % 15, 0);
});

test('a future period keeps its own bounds (futurePeriodDoesNotFakeNow)', () => {
  const data = withTask();
  const out = ask(data, 90, later(2 * 1440), later(3 * 1440));
  assert.equal(out.kind, 'proposal');
  const [add] = out.proposal.adds;
  assert.ok(startOf(add) >= later(2 * 1440) && endOf(add) <= later(3 * 1440));
  assert.equal(length(add), 90);
});

test('a request that fits beside required work proposes only the request (mixedAllocationUsesNonTargetOnlyAsFeasibilityEvidence)', () => {
  const data = withTask({}, (d) => { d.tasks.push(task('t2', { title: '필수 제출', estimate: 60 })); return d; });
  const out = ask(data, 120, later(60), later(240), { values: { tasks: { t2: { level: 'required' } } } });
  assert.equal(out.kind, 'proposal');
  assert.equal(out.proposal.adds.length, 1);
  assert.equal(length(out.proposal.adds[0]), 120);
  assert.equal(out.proposal.adds[0].task, 't1');
});

test('required work is kept when the request does not fit beside it (mixedRequiredShortageIsConcreteAndNotAChoice)', () => {
  const data = withTask({}, (d) => { d.tasks.push(task('t2', { title: '필수 제출', estimate: 60 })); return d; });
  const out = ask(data, 120, NOW, later(120), { values: { tasks: { t2: { level: 'required' } } } });
  assert.equal(out.kind, 'shortage');
  assert.equal(out.title, '함께 지킬 시간이 부족해요');
  assert.equal(out.message, '2시간이 필요하지만 1시간만 사용할 수 있어요.');
  assert.equal(out.split, '나눠서 가능한 안 보기');
});

test('a request and a 유지 goal that both fit need no choice (neutralDesiredJointFitNeedsNoChoice)', () => {
  const data = withTask({}, (d) => { d.tasks.push(task('t2', { title: '독서 목표', estimate: 60 })); return d; });
  const out = ask(data, 120, later(60), later(240), { values: { tasks: { t2: { level: 'maintain' } } } });
  assert.equal(out.kind, 'proposal');
  assert.equal(out.proposal.adds.length, 1);
});

test('a 유지 goal that competes asks once, then each answer recalculates (neutralDesiredCompetitionUsesRequestScopedChoice)', () => {
  const data = withTask({}, (d) => { d.tasks.push(task('t2', { title: '독서 목표', estimate: 60 })); return d; });
  const values = { tasks: { t2: { level: 'maintain' } } };
  const out = ask(data, 120, later(15), later(135), { values });
  assert.equal(out.kind, 'choice');
  assert.equal(out.title, '희망 목표가 겹쳐요');
  assert.equal(out.message, '보고서을 잡으면 독서 목표 1시간을 확보하기 어려워요.');
  assert.equal(out.prefer.label, '보고서 먼저');
  assert.equal(out.keep.label, '독서 목표 유지');
  assert.equal(out.note, '고른 뒤에도 일정은 바뀌지 않아요. 새 제안이 나오면 따로 적용해 주세요.');
  assert.deepEqual(out.conflicts.map((c) => [c.title, c.minutes]), [['독서 목표', 60]]);

  const preferred = ask(data, 120, later(15), later(135), { values, choice: out.prefer.choice });
  assert.equal(preferred.kind, 'proposal');
  assert.equal(preferred.proposal.adds.length, 1);
  assert.equal(length(preferred.proposal.adds[0]), 120);

  const kept = ask(data, 120, later(15), later(135), { values, choice: out.keep.choice });
  assert.equal(kept.kind, 'preserved');
  assert.equal(kept.title, '기존 목표를 유지했어요');
});

test('a live plan of the same task in the period asks for 할당형, a cancelled one does not (targetScheduleOverlapUsesOnlyLiveAppliedRows)', () => {
  const live = withTask({}, (d) => { d.weeks.push(weekDoc([planOf('b1', 't1', later(60), later(120), { task: 't1' })])); return d; });
  const out = ask(live, 60, later(60), later(480));
  assert.equal(out.kind, 'failed');
  assert.equal(out.title, '지금 조건으로 제안을 만들지 못했어요');
  assert.equal(out.message, '같은 할 일의 기존 일정이 있어요. 그 시간을 포함한 총량이라면 할당형을 선택해 주세요.');

  const cancelled = withTask({}, (d) => {
    d.weeks.push(weekDoc([planOf('b1', 't1', later(60), later(120), { task: 't1', state: 'cancelled' })]));
    return d;
  });
  assert.equal(ask(cancelled, 60, later(60), later(480)).kind, 'proposal');
});

test('a movable plan in the way is not moved for 시간 잡기 (createOnlyTreatsMovableCapacityAsOccupied)', () => {
  const data = withTask({}, (d) => {
    d.routines.push(routine('r1', { title: '운동' }));
    d.weeks.push(weekDoc([planOf('b1', 'r1', later(61), later(121))]));
    return d;
  });
  const out = ask(data, 120, later(1), later(181));
  assert.equal(out.kind, 'shortage');
  assert.equal(out.message, '요청한 시간을 한 번에 넣을 연속 구간이 없어요.');
});

test('보호 일정, 일정, and a plan the user placed are never crossed (occupiedCapacityKindsAllFailClosed)', () => {
  const cases = [
    (d) => { d.life.push(life('수면', [2], 661, 721)); return d; },
    (d) => { d.events.push(event('e1', later(61), later(121))); return d; },
    (d) => { d.routines.push(routine('r1')); d.weeks.push(weekDoc([planOf('b1', 'r1', later(61), later(121), { source: 'user' })])); return d; },
  ];
  for (const make of cases) assert.equal(ask(withTask({}, make), 120, later(1), later(181)).kind, 'shortage');
  const protectedOut = ask(withTask({}, cases[0]), 120, later(1), later(181));
  assert.equal(protectedOut.message, '보호 일정 2시간을 유지하면 요청한 시간을 넣을 수 없어요.');
});

test('earlier records never lower the requested amount (historicalExecutionDoesNotDeductRequest)', () => {
  const data = withTask({ estimate: 45 }, (d) => {
    const old = planOf('b0', 't1', later(-2 * 1440), later(-2 * 1440 + 90), { task: 't1' });
    d.weeks.push(weekDoc([old]));
    d.records.push(record(old, 'done', 90, { task: 't1' }));
    return d;
  });
  const out = ask(data, 120, later(60), later(480));
  assert.equal(out.kind, 'proposal');
  assert.equal(length(out.proposal.adds[0]), 120);
});

test('다시 잡기 (repair) sits beside a later plan of the same task (repairRequestCoexistsWithFutureSameItemSchedule)', () => {
  const data = withTask({ estimate: 45 }, (d) => {
    d.weeks.push(weekDoc([planOf('b1', 't1', later(60), later(120), { task: 't1' })]));
    return d;
  });
  const out = ask(data, 75, later(60), later(480), { purpose: { kind: 'repair', plan: `${MONDAY}:gone` } });
  assert.equal(out.kind, 'proposal');
  assert.equal(length(out.proposal.adds[0]), 75);
});

test('a task on hold is not placed (W53)', () => {
  const out = ask(withTask({ status: 'hold' }), 60, later(60), later(480));
  assert.equal(out.kind, 'failed');
  assert.equal(out.message, '보류인 할 일이에요. 상태를 바꾼 뒤 시간을 잡아 주세요.');
});

test('할당형 counts the plans already in the period and asks only for the rest', () => {
  const data = withTask({}, (d) => { d.weeks.push(weekDoc([planOf('b1', 't1', later(60), later(120), { task: 't1' })])); return d; });
  const coverage = existingCoverage({ data, now: NOW, task: 't1', minutes: 120, period: { start: later(0), end: later(480) } });
  assert.deepEqual([coverage.minutes, coverage.additional], [60, 60]);
  assert.equal(coverage.text, '기존 1시간 포함 · 새로 필요한 시간 1시간');
  const out = ask(data, 120, later(0), later(480), { mode: 'allocation' });
  assert.equal(out.kind, 'proposal');
  assert.equal(out.proposal.adds.reduce((n, a) => n + length(a), 0), 60);

  const full = ask(data, 60, later(0), later(480), { mode: 'allocation' });
  assert.equal(full.kind, 'noAdditionalTime');
  assert.equal(full.title, '이미 필요한 만큼 잡혀 있어요');
  assert.equal(full.message, '선택한 기간에 이미 할당 시간만큼 일정이 있어요.');
});

test('나눠서 places a request in pieces only when the pieces differ from one block', () => {
  const data = withTask({}, (d) => { d.events.push(event('e1', later(90), later(150))); return d; });
  const single = ask(data, 120, later(0), later(240));
  assert.equal(single.kind, 'shortage');
  const split = ask(data, 120, later(0), later(240), { placement: 'split' });
  assert.equal(split.kind, 'proposal');
  assert.ok(split.proposal.adds.length > 1);
  assert.equal(split.proposal.adds.reduce((n, a) => n + length(a), 0), 120);
  assert.ok(split.proposal.adds.every((a) => length(a) >= 30));
});

test('여유형 takes as much as fits, and says so when nothing fits', () => {
  const data = withTask({}, (d) => { d.events.push(event('e1', later(75), later(240))); return d; });
  const some = ask(data, 120, later(0), later(240), { mode: 'buffer' });
  assert.equal(some.kind, 'proposal');
  assert.equal(some.proposal.adds.reduce((n, a) => n + length(a), 0), 60);
  const none = ask(data, 120, later(75), later(240), { mode: 'buffer' });
  assert.equal(none.kind, 'noAdditionalTime');
  assert.equal(none.title, '이번에는 추가할 수 있는 시간이 없어요');
  assert.equal(none.message, '최대 시간은 상한이라 0분일 수 있어요.');
});

test('the request period follows the iOS presets', () => {
  const today = requestPeriod('today', { now: NOW });
  assert.deepEqual([today.start, today.end], [NOW, new Date(2026, 11, 10)]);
  const three = requestPeriod('threeDays', { now: NOW });
  assert.deepEqual(three.end, new Date(2026, 11, 12));
  const seven = requestPeriod('sevenDays', { now: NOW });
  assert.deepEqual(seven.end, new Date(2026, 11, 16));
  assert.deepEqual(requestPeriod('beforeDeadline', { now: NOW, due: '2026-12-11' }).end, new Date(2026, 11, 12));
  assert.deepEqual(requestPeriod('custom', { now: NOW, from: '2026-12-08', to: '2026-12-10' }).start, NOW);
  assert.equal(requestPeriod('custom', { now: NOW, from: null, to: '2026-12-10' }).error, '시작 날짜와 마지막 날짜를 선택해 주세요.');
});

test('이대로 적용 writes the proposal as planned blocks in the week documents (P78)', () => {
  const data = withTask();
  const out = ask(data, 120, later(60), later(480));
  const applied = applyFoundTime(data, out.proposal, NOW);
  assert.equal(applied.toast, '요청한 시간을 일정에 넣었어요');
  const [doc] = applied.patch.put.weeks;
  assert.equal(doc.week, MONDAY);
  const plan = doc.plans.at(-1);
  assert.deepEqual([plan.item, plan.task, plan.state, plan.source, plan.end - plan.start], ['t1', 't1', 'planned', 'balance', 120]);
  assert.ok(plan.id.startsWith(`${MONDAY}:`));
  const stale = applyFoundTime({ ...data, events: [event('e9', later(0), later(600))] }, out.proposal, NOW);
  assert.equal(stale.error, '일정이나 보호 일정이 달라졌어요. 같은 조건으로 새 제안이 필요해요.');
});
