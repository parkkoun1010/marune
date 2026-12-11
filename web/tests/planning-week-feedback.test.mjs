// 실행 확인 (P14) and 겹치는 계획 (P11, A40, T12): iOS u1's Phase7CReplanNeedTests, Phase7DAdaptiveReplannerTests,
// Phase7EExecutionFeedbackTests (its presentation, coordinator, and trigger reason suites), and
// Phase7EExecutionConfirmationTests, on the web's stored model. Each test names the Swift test it ports.
import test from 'node:test';
import assert from 'node:assert/strict';
import { executionFeedback, planAdjustmentNeed, outcomePatch, ANSWERS } from '../app/plan/logic/weekly-feedback.js';
import { NOW, MONDAY, emptyData, task, routine, project, life, event, planOf, weekDoc, record } from './planning-fixture.mjs';

// NOW is Wednesday 2026-12-09 10:00; days of December.
const at = (day, hour, minute = 0) => new Date(2026, 11, day, hour, minute);
const TUE = 8, WED = 9, THU = 10, FRI = 11;
const id = (plan) => `${MONDAY}:${plan}`;
const feedback = (data, over = {}) => executionFeedback({ data, now: NOW, ...over });
const asked = (data, over = {}) => feedback(data, { ...over, userInitiated: true });
const texts = (reasons) => reasons.map((r) => r.text);
const REQUIRED = { tasks: { rep: { level: 'required' } } };

function week(data, ...plans) {
  data.weeks.push(weekDoc(plans));
  return data;
}

/** 헬스, at least 2 of 3 this week: a block this morning without a record, and one tomorrow. */
function gymMorning(over = {}) {
  const data = emptyData();
  data.routines.push(routine('gym', { title: '헬스', weeklyTarget: 3, minimumCount: 2, ...over }));
  return week(data, planOf('g1', 'gym', at(WED, 8), at(WED, 9)), planOf('g2', 'gym', at(THU, 14), at(THU, 15)));
}

/** 보고서, two hours due Friday, with a block this morning. */
function reportMorning() {
  const data = emptyData();
  data.tasks.push(task('rep', { title: '보고서', estimate: 120, due: '2026-12-11' }));
  return week(data, planOf('r1', 'rep', at(WED, 8), at(WED, 9), { task: 'rep' }));
}

/** 보고서, an hour due Sunday, placed Thursday 14:00–15:00, where 급한 미팅 now stands. */
function reportUnderMeeting(planOver = {}, meeting = [at(THU, 14), at(THU, 15)]) {
  const data = emptyData();
  data.tasks.push(task('rep', { title: '보고서', estimate: 60, due: '2026-12-13' }));
  data.events.push(event('m1', ...meeting, { title: '급한 미팅' }));
  return week(data, planOf('b1', 'rep', at(THU, 14), at(THU, 15), { task: 'rep', ...planOver }));
}

/** 캡스톤 (집중) and its 보고서, an hour due Sunday. */
function capstone() {
  const data = emptyData();
  data.projects.push(project('cap', { title: '캡스톤' }));
  data.tasks.push(task('rep', { title: '보고서', project: 'cap', estimate: 60, due: '2026-12-13' }));
  return data;
}

test('nothing to look at, or only a completed block, keeps the card quiet even when asked (Phase7CReplanNeedTests.noneAndDeterminism, .completedDeviationOnlyRefreshes; Phase7EFeedbackPresentationTests.routing)', () => {
  assert.deepEqual(feedback(emptyData()), { kind: 'quiet' });
  assert.deepEqual(asked(emptyData()), { kind: 'quiet' });
  const data = emptyData();
  data.routines.push(routine('read', { title: '독서', weeklyTarget: 1 }));
  const done = planOf('r1', 'read', at(WED, 8), at(WED, 9));
  week(data, done);
  data.records.push(record(done, 'done', 75));
  assert.deepEqual(asked(data), { kind: 'quiet' });
  assert.deepEqual(feedback(gymMorning()), feedback(gymMorning()), 'the same data reads the same');
});

test('a block that ended without a record asks for its result only for a 반드시 or 최소 goal (Phase7CReplanNeedTests.unknownOutcomeSafetyBoundary)', () => {
  const minimum = feedback(gymMorning());
  assert.equal(typeof minimum.target?.revision, 'string');
  assert.deepEqual({ ...minimum, target: { ...minimum.target, revision: null } }, {
    kind: 'clarification', outcomeRequired: true, title: '헬스', detail: '남은 계획을 살펴보는 데 필요해요.',
    target: { plan: id('g1'), week: MONDAY, revision: null },
  });
  assert.deepEqual(feedback(gymMorning({ minimumCount: null })), { kind: 'quiet' }, 'a desired count alone');
  assert.deepEqual(feedback(gymMorning({ minimumCount: null, strength: 'optional' })), { kind: 'quiet' }, '여유');
  const required = feedback(reportMorning(), { values: REQUIRED });
  assert.equal(required.kind, 'clarification');
  assert.equal(required.title, '보고서');
  assert.equal(required.target.plan, id('r1'));
});

test('a 못 함 that leaves a goal short only suggests, and with no free time known the card stays quiet unless asked (Phase7CReplanNeedTests.desiredOnlyCoverage; Phase7DAdaptiveReplannerTests.suggestedZeroDelta; Phase7EFeedbackPresentationTests.noMaterialAndResolution)', () => {
  const reading = (target) => {
    const data = emptyData();
    data.routines.push(routine('read', { title: '독서', weeklyTarget: target }));
    const missed = planOf('r1', 'read', at(WED, 8), at(WED, 9));
    week(data, missed, planOf('r2', 'read', at(THU, 14), at(THU, 15)), planOf('r3', 'read', at(FRI, 14), at(FRI, 15)));
    data.records.push(record(missed, 'missed', null));
    return data;
  };
  assert.deepEqual(feedback(reading(3)), { kind: 'quiet' });
  assert.deepEqual(asked(reading(3)), { kind: 'noChange', title: '현재 계획을 유지해도 괜찮아요' });
  assert.deepEqual(asked(reading(2)), { kind: 'quiet' }, 'still covered, so only a refresh');
});

test('a missed 반드시 block asks to replan when the rest cannot fit, and a 여유 one only refreshes (Phase7CReplanNeedTests.requiredAndOptionalSeverity; Phase7EFeedbackPresentationTests.noMaterialAndResolution)', () => {
  const data = reportMorning();
  data.records.push(record(data.weeks[0].plans[0], 'missed', null));
  const card = feedback(data, { values: REQUIRED });
  assert.equal(card.kind, 'replan');
  assert.equal(card.title, '계획을 조정해야 해요');
  assert.equal(card.detail, '지금 조건으로는 계획을 만들지 못했어요.');
  assert.equal(card.action, '할 수 있는 일 보기');
  assert.equal(card.outcome.kind, 'resolutions');
  assert.ok(texts(card.reasons).includes('지금 일정으로는 보고서 시간을 다 넣기 어려워요.'), texts(card.reasons).join(' / '));

  const optional = emptyData();
  optional.tasks.push(task('memo', { title: '메모 정리', estimate: 60 }));
  const missed = planOf('m1', 'memo', at(WED, 8), at(WED, 9), { task: 'memo' });
  week(optional, missed, planOf('m2', 'memo', at(THU, 14), at(THU, 15), { task: 'memo' }));
  optional.records.push(record(missed, 'missed', null));
  assert.deepEqual(asked(optional, { values: { tasks: { memo: { level: 'optional' } } } }), { kind: 'quiet' });
});

test('a 최소 nothing can be added to stays quiet even when asked (Phase7EFeedbackPresentationTests.unplaceableMinimumIsQuiet; Phase7DAdaptiveReplannerTests.requiredMinimumZeroDeltaIsUnplaceable)', () => {
  const data = emptyData();
  data.routines.push(routine('gym', { title: '헬스', weeklyTarget: 3, minimumCount: 2 }));
  week(data, planOf('g2', 'gym', at(THU, 14), at(THU, 15)));
  assert.deepEqual(feedback(data), { kind: 'quiet' });
  assert.deepEqual(asked(data), { kind: 'quiet' });
});

test('a block before today is history that asks nothing (Phase7CReplanNeedTests.ancientHistoryIsInert)', () => {
  const data = emptyData();
  data.routines.push(routine('read', { title: '독서', weeklyTarget: 2 }));
  const old = planOf('r0', 'read', at(TUE, 20), at(TUE, 21));
  week(data, old, planOf('r1', 'read', at(THU, 14), at(THU, 15)));
  data.records.push(record(old, 'missed', null));
  assert.deepEqual(asked(data), { kind: 'quiet' });
});

test('a plan of the 보통 주 this week has not stored yet is no block to ask about (ReplanNeedEvaluator: replanNeedObservationMismatch)', () => {
  const data = emptyData();
  data.routines.push(routine('gym', { title: '헬스', weeklyTarget: 3, minimumCount: 2 }));
  data.slots.push({ id: 's1', item: 'gym', days: [2], start: 8 * 60, end: 9 * 60, shortenable: false });
  assert.deepEqual(feedback(data), { kind: 'quiet' });
});

test('반드시 work without an estimate asks for the missing information (Phase7CReplanNeedTests.incompletePlanningEvidence)', () => {
  const data = emptyData();
  data.tasks.push(task('rep', { title: '보고서', due: '2026-12-11' }));
  const card = feedback(data, { values: REQUIRED });
  assert.equal(card.kind, 'replan');
  assert.equal(card.action, '할 수 있는 일 보기');
  assert.ok(texts(card.reasons).includes('계획에 필요한 정보가 부족해요.'), texts(card.reasons).join(' / '));
  const row = card.outcome.options.find((o) => o.title === '필요한 정보 입력');
  assert.equal(row?.detail, '보고서 · 예상 시간이 없어요.\n예상 시간을 넣으면 계획을 다시 세울 수 있어요.');
});

test('a plan an 일정 now covers needs a replan, two blocks nobody may move need none, and touching is no overlap (Phase7CReplanNeedTests.futureConflictPolicies, .fixedWithoutConflict)', () => {
  const card = feedback(reportUnderMeeting());
  assert.equal(card.kind, 'replan');
  assert.equal(card.title, '계획을 조정해야 해요');
  assert.equal(card.action, '할 수 있는 일 보기', 'with no free time known, nothing can move');
  assert.deepEqual(card.reasons, [{ text: '보고서 일정과 급한 미팅 일정이 겹쳐요.', shownByRows: true }]);
  assert.deepEqual(asked(reportUnderMeeting({ pinned: true })), { kind: 'quiet' }, 'locked');
  assert.deepEqual(asked(reportUnderMeeting({ source: 'user', pinned: true })), { kind: 'quiet' }, 'put by hand');
  assert.deepEqual(asked(reportUnderMeeting({}, [at(THU, 15), at(THU, 16)])), { kind: 'quiet' }, 'touching');
});

test('with no free time known, a routine plan an 일정 covers is not put to rest (ProposalCancellationEligibilityValidator.validateSelection: candidateTimeRequired)', () => {
  const data = emptyData();
  data.routines.push(routine('read', { title: '독서', weeklyTarget: 1 }));
  data.events.push(event('m1', at(THU, 14), at(THU, 15), { title: '급한 미팅' }));
  week(data, planOf('b1', 'read', at(THU, 14), at(THU, 15)));
  const card = feedback(data);
  assert.equal(card.kind, 'replan');
  assert.equal(card.action, '할 수 있는 일 보기');
  const fresh = feedback(data, { candidateTime: true });
  assert.equal(fresh.action, '옮길 계획 보기');
  assert.deepEqual(fresh.outcome.review.changes.moves.map((m) => m.plan), [id('b1')]);
});

test('behind 옮길 계획 보기, free time moves only the plan Marune placed (Phase7DAdaptiveReplannerTests.persistedOverlapMovesOnlyEligiblePlanAfterApproval; Phase7EFeedbackCoordinatorTests.freshPlanAdjustmentReview)', () => {
  const data = reportUnderMeeting();
  data.routines.push(routine('read', { title: '독서', weeklyTarget: 1 }));
  data.weeks[0].plans.push(planOf('b2', 'read', at(THU, 14), at(THU, 15), { pinned: true }));
  assert.equal(planAdjustmentNeed(data, NOW).needed, true);
  const card = feedback(data, { candidateTime: true });
  assert.equal(card.kind, 'replan');
  assert.equal(card.title, '계획을 조정해야 해요');
  assert.equal(card.action, '옮길 계획 보기');
  assert.equal(card.detail, '새 일정 최대 0개와 이동 최대 1개를 검토할 수 있어요.');
  assert.equal(card.outcome.kind, 'review');
  assert.deepEqual(card.outcome.review.changes.moves.map((m) => m.plan), [id('b1')]);
  assert.deepEqual(card.reasons, [
    { text: '보고서 일정과 독서 일정이 겹쳐요.', shownByRows: true },
    { text: '보고서 일정과 급한 미팅 일정이 겹쳐요.', shownByRows: true },
  ]);
});

test('a conflict with a result still to record opens the record card first (Phase7DAdaptiveReplannerTests.persistedConflictWithClarificationRoutesToPrerequisite; Phase7EFeedbackCoordinatorTests.mixedConflictClarificationRoutesToItsRealPrerequisite, .nonConflictClarificationIsNotAPlanAdjustmentDestination)', () => {
  const data = gymMorning();
  data.tasks.push(task('rep', { title: '보고서', estimate: 60, due: '2026-12-13' }));
  data.events.push(event('m1', at(FRI, 10), at(FRI, 11), { title: '급한 미팅' }));
  data.weeks[0].plans.push(planOf('b1', 'rep', at(FRI, 10), at(FRI, 11), { task: 'rep' }));
  assert.equal(planAdjustmentNeed(data, NOW).needed, true);
  const card = feedback(data, { candidateTime: true });
  assert.equal(card.kind, 'clarification');
  assert.equal(card.target.plan, id('g1'));
  assert.equal(planAdjustmentNeed(gymMorning(), NOW).needed, false, 'a result to record is no overlap');
});

test('one result is asked at a time: 반드시 work first, then a 최소, then the block that ended first (Phase7EFeedbackPresentationTests.semanticBoundaries)', () => {
  const both = gymMorning();
  both.tasks.push(task('rep', { title: '보고서', estimate: 120, due: '2026-12-11' }));
  both.weeks[0].plans.push(planOf('r1', 'rep', at(WED, 9), at(WED, 9, 45), { task: 'rep' }));
  assert.equal(feedback(both, { values: REQUIRED }).target.plan, id('r1'));
  const two = gymMorning();
  two.weeks[0].plans.push(planOf('g0', 'gym', at(WED, 6), at(WED, 7)));
  assert.equal(feedback(two).target.plan, id('g0'));
});

test('a plan of work already done or past its deadline needs a replan, and when the planner can change nothing the card cannot check (Phase7CReplanNeedTests.sourceAndWindowHealth; Phase7DAdaptiveReplannerTests.requiredZeroDeltaFails)', () => {
  const done = emptyData();
  done.tasks.push(task('rep', { title: '보고서', estimate: 60, status: 'done' }));
  week(done, planOf('b1', 'rep', at(THU, 14), at(THU, 15), { task: 'rep' }));
  assert.deepEqual(planAdjustmentNeed(done, NOW), { needed: false, reasons: [{ text: '보고서 일정을 더 할 수 없어요.', shownByRows: false }] });
  assert.deepEqual(feedback(done), { kind: 'failed', title: '진행 상황을 확인하지 못했어요', detail: '다시 확인해 주세요.' });

  const late = emptyData();
  late.tasks.push(task('rep', { title: '보고서', estimate: 60, due: '2026-12-10' }));
  week(late, planOf('b1', 'rep', at(FRI, 14), at(FRI, 15), { task: 'rep' }));
  assert.deepEqual(planAdjustmentNeed(late, NOW).reasons, [{ text: '보고서 일정이 할 수 있는 기간을 벗어났어요.', shownByRows: false }]);
});

test('a 못 함 names what fell short (AdaptiveTriggerReasonTests.aNotDoneNamesWhatFellShort)', () => {
  const data = capstone();
  const missed = planOf('b1', 'rep', at(WED, 8), at(WED, 9), { task: 'rep' });
  week(data, missed);
  data.records.push(record(missed, 'missed', null));
  const need = planAdjustmentNeed(data, NOW);
  assert.equal(need.needed, false);
  assert.ok(need.reasons.some((r) => r.text === '캡스톤 기록이 계획보다 적어요.' && !r.shownByRows), JSON.stringify(need.reasons));
});

test('an overlap with another schedule names both (AdaptiveTriggerReasonTests.anOverlapNamesBoth)', () => {
  const data = capstone();
  week(data, planOf('b1', 'rep', at(THU, 14), at(THU, 15), { task: 'rep' }));
  data.events.push(event('m1', at(THU, 14), at(THU, 15), { title: '급한 미팅' }));
  const need = planAdjustmentNeed(data, NOW);
  assert.equal(need.needed, true);
  const pair = ['급한 미팅 일정과 보고서 일정이 겹쳐요.', '보고서 일정과 급한 미팅 일정이 겹쳐요.'];
  assert.ok(need.reasons.some((r) => pair.includes(r.text) && r.shownByRows), JSON.stringify(need.reasons));
});

test('an overlap with a time of 생활의 틀 names that time (AdaptiveTriggerReasonTests.anOverlapWithARecurringTimeNamesIt)', () => {
  const data = capstone();
  week(data, planOf('b1', 'rep', at(THU, 14), at(THU, 15), { task: 'rep' }));
  data.life.push(life('dinner', [3], 14 * 60, 15 * 60, { title: '저녁' }));
  const need = planAdjustmentNeed(data, NOW);
  assert.equal(need.needed, true);
  assert.ok(need.reasons.some((r) => r.text === '보고서 일정이 저녁 시간과 겹쳐요.' && !r.shownByRows), JSON.stringify(need.reasons));
});

test('reasons read the same whatever order the data lists them in (Phase7CReplanNeedTests.canonicalOrdering, .planHealthPermutation)', () => {
  const build = (reverse) => {
    const data = capstone();
    data.routines.push(routine('read', { title: '독서', weeklyTarget: 1 }));
    const plans = [planOf('b1', 'rep', at(THU, 14), at(THU, 15), { task: 'rep' }), planOf('b2', 'read', at(FRI, 9), at(FRI, 10))];
    const events = [event('m1', at(THU, 14, 30), at(THU, 15, 30), { title: '급한 미팅' }), event('m2', at(FRI, 9), at(FRI, 9, 30), { title: '병원' })];
    const times = [life('dinner', [3], 14 * 60, 14 * 60 + 30, { title: '저녁' }), life('walk', [4], 9 * 60, 10 * 60, { title: '산책' })];
    week(data, ...(reverse ? plans.reverse() : plans));
    data.events.push(...(reverse ? events.reverse() : events));
    data.life.push(...(reverse ? times.reverse() : times));
    return data;
  };
  const need = planAdjustmentNeed(build(false), NOW);
  assert.deepEqual(planAdjustmentNeed(build(true), NOW), need);
  // iOS's order keys join with '|', so a 보호 일정 ('05a') reads before an overlap of blocks ('05|').
  assert.deepEqual(texts(need.reasons), ['보고서 일정이 저녁 시간과 겹쳐요.', '독서 일정이 산책 시간과 겹쳐요.',
    '보고서 일정과 급한 미팅 일정이 겹쳐요.', '병원 일정과 독서 일정이 겹쳐요.']);
});

test('완료 and 일부 ask for the real minutes, 못 함 does not, and an answer writes one record of that block (Phase7EFeedbackCoordinatorTests.durationInput; Phase7EExecutionConfirmationTests.explicitNotDone, .explicitDurationRequired, .exactMutationSurface)', () => {
  assert.deepEqual(ANSWERS, {
    done: { label: '완료', asksMinutes: true, prompt: '완료한 실제 시간을 입력해 주세요.' },
    partial: { label: '일부', asksMinutes: true, prompt: '실제로 진행한 시간을 입력해 주세요.' },
    missed: { label: '못 함', asksMinutes: false, prompt: null },
  });
  const data = gymMorning();
  const { target } = feedback(data);
  const missed = outcomePatch(data, target, 'missed', null, NOW);
  assert.deepEqual(missed.patch, { put: { records: [{
    id: `rec:block:${id('g1')}`, ref: { kind: 'block', id: id('g1') }, date: '2026-12-09', status: 'missed', minutes: null,
    task: null, title: '헬스', category: 'c1', item: 'gym', start: '2026-12-09T08:00', end: '2026-12-09T09:00', at: NOW.toISOString(),
  }] } });
  assert.equal(missed.summary, '헬스 결과를 못 함으로 기록했어요.');
  const done = outcomePatch(data, target, 'done', 45, NOW);
  assert.equal(done.patch.put.records[0].minutes, 45);
  assert.equal(done.summary, '헬스 결과를 완료로 기록했어요.');
  assert.equal(outcomePatch(data, target, 'partial', 20, NOW).summary, '헬스 결과를 일부로 기록했어요.');
  for (const [outcome, minutes] of [['done', null], ['partial', 0], ['done', 12.5], ['missed', 30]]) {
    assert.throws(() => outcomePatch(data, target, outcome, minutes, NOW), RangeError, `${outcome} ${minutes}`);
  }
  assert.notEqual(feedback({ ...data, records: missed.patch.put.records }).kind, 'clarification');
});

test('an answer to a card the data has moved past writes nothing (Phase7EExecutionConfirmationTests.staleConfirmation)', () => {
  const data = gymMorning();
  const { target } = feedback(data);
  assert.deepEqual(outcomePatch({ ...data, events: [event('m1', at(FRI, 10), at(FRI, 11))] }, target, 'missed', null, NOW), { stale: true });
  const recorded = { ...data, records: [record(data.weeks[0].plans[0], 'done', 60)] };
  assert.deepEqual(outcomePatch(recorded, target, 'done', 60, NOW), { stale: true });
});
