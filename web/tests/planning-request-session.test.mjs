// 시간 잡기's session and words (P10, P12, P77, P78, W53, A52, D38, D39): iOS's PlanningInteractionSession,
// PlanningInteractionRequestEditorContent, and MarunePlanView's cards, on the fixture's clock (Wed 2026-12-09 10:00).
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  IDLE, targetOf, repairTarget, begin, beginRepair, setMinutes, setMode, selectPreset, setDates, generating, ask, settle,
  prefer, keep, split, pick, approve, approval, applied, failApply, resume, cancel, leave, editorOf, cardOf, iruLine,
} from '../app/plan/logic/request-session.js';
import { findTime } from '../core/planning/request.js';
import { NOW, MONDAY, emptyData, later, task, routine, project, life, event, planOf, weekDoc } from './planning-fixture.mjs';

function withTask(over = {}, extra = (d) => d) {
  const data = emptyData();
  data.tasks.push(task('t1', { title: '보고서', ...over }));
  return extra(data);
}

const opened = (data, over = {}) => begin(IDLE, targetOf(data, 't1', over), NOW);
const run = (state, data) => ask(generating(state, NOW), data);
const everyDay = [0, 1, 2, 3, 4, 5, 6];

test('시간 잡기 opens on 오늘 with the stored estimate (begin)', () => {
  const data = withTask({ estimate: 90 });
  const e = editorOf(opened(data), data, NOW);
  assert.equal(e.area, '일');
  assert.equal(e.title, '보고서');
  assert.deepEqual(e.modes.map((m) => [m.title, m.selected]), [['완수형', true], ['할당형', false], ['여유형', false]]);
  assert.equal(e.amountLabel, '필요 시간');
  assert.equal(e.amountText, '1시간 30분');
  assert.deepEqual(e.presets.map((p) => [p.label, p.selected]), [['30분', false], ['1시간', false], ['1시간 30분', true], ['2시간', false]]);
  assert.equal(e.note, '저장된 예상 시간을 가져왔어요. 남은 시간과 다를 수 있어요.');
  assert.deepEqual(e.periods.map((p) => [p.label, p.selected]), [['오늘', true], ['3일', false], ['7일', false], ['직접', false]]);
  assert.deepEqual(e.points, [{ day: '12월 9일', weekday: '수요일' }, { day: '12월 9일', weekday: '수요일' }]);
  assert.equal(e.periodNote, '오늘은 지금부터 오늘이 끝날 때까지예요.');
  assert.equal(e.existing, null);
  assert.equal(e.status, null);
  assert.deepEqual(e.submit, { shown: true, enabled: true });
});

test('without an estimate nothing is chosen until a length is (hasSelectedAmount)', () => {
  const data = withTask();
  let s = opened(data);
  let e = editorOf(s, data, NOW);
  assert.equal(e.amountText, '미선택');
  assert.equal(e.note, '필요한 시간을 모두 잡아요.');
  assert.ok(e.presets.every((p) => !p.selected));
  assert.equal(e.submit.enabled, false);

  s = setMinutes(s, 30);
  e = editorOf(s, data, NOW);
  assert.equal(e.amountText, '30분');
  assert.equal(e.presets[0].selected, true);
  assert.equal(e.submit.enabled, true);

  s = setMode(s, 'allocation');
  e = editorOf(s, data, NOW);
  assert.equal(e.amountLabel, '할당 시간');
  assert.equal(e.note, '이미 잡힌 같은 할 일의 시간을 포함한 총 시간이에요.');
  s = setMode(s, 'buffer');
  e = editorOf(s, data, NOW);
  assert.equal(e.amountLabel, '최대 시간');
  assert.equal(e.note, '정한 시간 안에서 가능한 만큼만 잡아요. 0분일 수도 있어요.');
});

test('a chosen length replaces the stored estimate and its note (amountSource)', () => {
  const data = withTask({ estimate: 45 });
  const e = editorOf(setMinutes(opened(data), 120), data, NOW);
  assert.equal(e.amountText, '2시간');
  assert.equal(e.note, '필요한 시간을 모두 잡아요.');
  assert.equal(e.presets[3].selected, true);
});

test('다시 잡기 fixes the unused minutes and hides the modes and lengths (beginRepair)', () => {
  const data = withTask({ estimate: 30 }, (d) => {
    d.weeks.push(weekDoc([planOf('b1', 't1', later(-120), later(-45), { task: 't1' })]));
    return d;
  });
  const found = repairTarget(data, `${MONDAY}:b1`);
  let s = beginRepair(IDLE, found.target, found.plan, 75, NOW);
  let e = editorOf(s, data, NOW);
  assert.equal(e.modes, null);
  assert.equal(e.presets, null);
  assert.equal(e.amountLabel, '필요 시간');
  assert.equal(e.amountText, '1시간 15분');
  assert.equal(e.note, '쓰지 않은 예정 시간만 다시 잡아요.');
  assert.deepEqual(e.submit, { shown: true, enabled: true });
  s = setMode(setMinutes(s, 30), 'buffer');
  e = editorOf(s, data, NOW);
  assert.equal(e.amountText, '1시간 15분');
  assert.equal(e.amountLabel, '필요 시간');
});

test('the period presets follow iOS: 3일 without a deadline, 마감 전 with one (selectPeriodPreset)', () => {
  const plain = withTask();
  let s = selectPreset(opened(plain), 'threeDays', NOW);
  let e = editorOf(s, plain, NOW);
  assert.deepEqual(e.periods.map((p) => [p.label, p.selected]), [['오늘', false], ['3일', true], ['7일', false], ['직접', false]]);
  assert.deepEqual(e.points[1], { day: '12월 11일', weekday: '금요일' });
  assert.equal(e.periodNote, '오늘을 포함한 3일 안에서 살펴봐요.');
  s = selectPreset(s, 'sevenDays', NOW);
  e = editorOf(s, plain, NOW);
  assert.deepEqual(e.points, [{ day: '12월 9일', weekday: '수요일' }, { day: '12월 15일', weekday: '화요일' }]);
  assert.equal(e.periodNote, '오늘을 포함한 7일 안에서 살펴봐요.');

  const due = withTask({ due: '2026-12-12' });
  s = opened(due);
  assert.deepEqual(editorOf(s, due, NOW).periods.map((p) => p.label), ['오늘', '마감 전', '7일', '직접']);
  s = selectPreset(s, 'beforeDeadline', NOW);
  e = editorOf(s, due, NOW);
  assert.deepEqual(e.points[1], { day: '12월 12일', weekday: '토요일' });
  assert.equal(e.periodNote, '날짜 마감은 그날 끝까지, 정확한 마감은 해당 시각까지 살펴봐요.');
  assert.equal(e.periods[1].selected, true);

  const projectDue = withTask({ project: 'p1', category: null }, (d) => { d.projects.push(project('p1', { due: '2026-12-11' })); return d; });
  s = selectPreset(opened(projectDue), 'beforeDeadline', NOW);
  assert.deepEqual(editorOf(s, projectDue, NOW).points[1], { day: '12월 11일', weekday: '금요일' });
});

test('a timed deadline ends the period at its minute, and a passed one leaves no period', () => {
  const timed = withTask({ due: '2026-12-09T13:00' });
  let s = run(setMinutes(selectPreset(opened(timed), 'beforeDeadline', NOW), 60), timed);
  assert.equal(s.phase, 'proposal');
  assert.ok(s.proposal.adds.every((a) => a.date === '2026-12-09' && a.end <= 13 * 60));

  const passed = withTask({ due: '2026-12-08' });
  s = selectPreset(setMinutes(opened(passed), 60), 'beforeDeadline', NOW);
  let e = editorOf(s, passed, NOW);
  assert.deepEqual(e.points, [{ day: '미선택', weekday: '' }, { day: '미선택', weekday: '' }]);
  assert.equal(e.submit.enabled, false);
  s = run(s, passed);
  e = editorOf(s, passed, NOW);
  assert.deepEqual(e.status, { kind: 'failed', title: '지금 조건으로 제안을 만들지 못했어요', message: '시작 날짜와 마지막 날짜를 선택해 주세요.', change: true });
  assert.deepEqual(e.submit, { shown: true, enabled: false });
});

test('직접 keeps the chosen days, the last one included (setSelectedStartDate, setSelectedEndDate)', () => {
  const data = withTask();
  let s = setDates(opened(data), '2026-12-10', '2026-12-11');
  let e = editorOf(s, data, NOW);
  assert.deepEqual(e.periods.map((p) => p.selected), [false, false, false, true]);
  assert.deepEqual(e.points, [{ day: '12월 10일', weekday: '목요일' }, { day: '12월 11일', weekday: '금요일' }]);
  assert.equal(e.periodNote, '선택한 마지막 날짜를 포함해 살펴봐요.');
  s = setDates(s, '2026-12-12', '2026-12-11');
  assert.deepEqual(editorOf(s, data, NOW).points[1], { day: '12월 12일', weekday: '토요일' });
  s = run(setMinutes(setDates(s, '2026-12-10', '2026-12-10'), 60), data);
  assert.ok(s.proposal.adds.every((a) => a.date === '2026-12-10'));
});

test('시간 제안 보기 reaches the card; 이대로 적용 writes once and says so (P12, P78)', () => {
  const data = withTask({ estimate: 90 });
  let s = generating(opened(data), NOW);
  let e = editorOf(s, data, NOW);
  assert.deepEqual(e.status, { kind: 'generating', title: '시간을 잡는 중…' });
  assert.equal(e.submit.shown, false);
  s = ask(s, data);
  assert.equal(s.phase, 'proposal');
  assert.equal(editorOf(s, data, NOW).submit.shown, false);
  const card = cardOf(s);
  assert.equal(card.kind, 'proposal');
  assert.equal(card.label, '제안 · 적용 전');
  assert.equal(card.title, '보고서');
  assert.equal(card.area, '일');
  assert.deepEqual(card.amount, ['필요 시간 · 1시간 30분', '제안된 시간 · 1시간 30분']);
  assert.deepEqual(card.options, []);
  assert.equal(card.heading, '제안 시간');
  assert.equal(card.rows.length, 1);
  assert.equal(card.rows[0].length, '1시간 30분');
  assert.match(card.rows[0].interval, /2026/);
  assert.match(card.rows[0].interval, /:/);
  assert.equal(card.busy, false);
  assert.equal(iruLine(s), null);

  s = approve(s);
  assert.equal(s.phase, 'applying');
  assert.equal(cardOf(s).busy, true);
  const out = approval(s, data, NOW);
  assert.equal(out.summary, '새 일정 1개, 이동 0개');
  const plans = out.patch.put.weeks.flatMap((w) => w.plans);
  assert.equal(plans.length, 1);
  assert.equal(plans[0].task, 't1');
  assert.equal(plans[0].state, 'planned');
  assert.equal(plans[0].end - plans[0].start, 90);
  s = applied(out.state);
  assert.deepEqual(cardOf(s), { kind: 'applied', title: '요청한 시간을 일정에 넣었어요' });
  assert.equal(leave(s), s, 'the request view closing keeps the result on Plan');
  assert.equal(cardOf(cancel(s)), null);
});

test('a proposal made on other data is refused with the card’s words (stale, approvalRejected)', () => {
  const data = withTask({ estimate: 90 });
  const s = approve(run(opened(data), data));
  const changed = { ...data, events: [event('e1', later(600), later(660))] };
  const stale = approval(s, changed, NOW);
  assert.equal(stale.patch, undefined);
  assert.deepEqual(cardOf(stale.state), { kind: 'failed', title: '제안을 적용하지 못했어요', message: '일정이나 보호 일정이 바뀌었어요. 같은 조건으로 다시 검토해 주세요.' });
  assert.deepEqual(cardOf(failApply(s, 'stale')), cardOf(stale.state));

  const late = approval(s, data, later(24 * 60));
  assert.equal(late.patch, undefined);
  assert.equal(cardOf(late.state).message, '현재 일정에 적용할 수 없었어요. 같은 조건으로 다시 검토해 주세요.');
  assert.equal(cardOf(failApply(s, 'operationFailed')).message, '같은 조건으로 다시 검토하거나 시간과 기간을 바꿔 주세요.');

  // 같은 조건 다시 검토 goes back to the request as it was.
  const again = resume(stale.state);
  assert.equal(again.phase, 'editing');
  assert.equal(editorOf(again, data, NOW).amountText, '1시간 30분');
  assert.equal(cardOf(again), null);
});

test('closing the request ends it unless a proposal or its result waits on Plan (requestViewDidDisappear)', () => {
  const data = withTask({ estimate: 90 });
  const editing = opened(data);
  assert.deepEqual(leave(editing), IDLE);
  const proposal = run(editing, data);
  assert.equal(leave(proposal), proposal);
  assert.equal(leave(approve(proposal)).phase, 'applying');
  const failed = run(selectPreset(opened(withTask({ due: '2026-12-08' })), 'beforeDeadline', NOW), data);
  assert.equal(failed.phase, 'failed');
  assert.deepEqual(leave(failed), IDLE);
  assert.equal(resume(proposal).phase, 'editing');
  assert.deepEqual(cancel(proposal), IDLE);
  assert.equal(begin(approve(proposal), targetOf(data, 't1'), NOW).phase, 'applying', 'nothing starts while applying');
});

test('a goal that cannot also be kept asks first, and Iru’s line says so on Plan (P10)', () => {
  const data = withTask({}, (d) => {
    d.routines.push(routine('r1', { title: '운동', level: 'maintain', minutes: 60, weeklyTarget: 3 }));
    d.life.push(life('아침', everyDay, 0, 600), life('잠', everyDay, 735, 1440));
    return d;
  });
  let s = run(setMinutes(opened(data), 120), data);
  assert.equal(s.phase, 'choice');
  assert.equal(iruLine(s), '함께 지킬 수 없는 목표가 있어요. 먼저 지킬 것을 골라 주세요.');
  assert.equal(cardOf(s), null);
  const e = editorOf(s, data, NOW);
  assert.deepEqual(e.status, {
    kind: 'choice', title: '희망 목표가 겹쳐요', message: '보고서을 잡으면 운동 1시간을 확보하기 어려워요.',
    prefer: '보고서 먼저', keep: '운동 유지', note: '고른 뒤에도 일정은 바뀌지 않아요. 새 제안이 나오면 따로 적용해 주세요.',
  });
  assert.equal(e.submit.shown, false);

  const preferred = ask(prefer(s), data);
  assert.equal(preferred.phase, 'proposal');
  assert.equal(preferred.proposal.minutes, 120);
  assert.equal(iruLine(preferred), null);
  const kept = ask(keep(s), data);
  assert.equal(kept.phase, 'preserved');
  assert.deepEqual(editorOf(kept, data, NOW).status, { kind: 'preserved', title: '기존 목표를 유지했어요' });
  assert.equal(prefer(kept), kept, 'only a waiting choice is answered');
});

test('a request that fits only in pieces offers 나눠서 가능한 안 보기 (requestSplitOptions)', () => {
  const data = withTask({}, (d) => {
    d.life.push(life('아침', everyDay, 0, 600), life('잠', everyDay, 840, 1440));
    d.events.push(event('e1', later(90), later(150)));
    return d;
  });
  let s = run(setMinutes(opened(data), 120), data);
  assert.equal(s.phase, 'shortage');
  const status = editorOf(s, data, NOW).status;
  assert.equal(status.title, '함께 지킬 시간이 부족해요');
  assert.equal(status.message, '보호 일정 2시간을 유지하면 요청한 시간을 넣을 수 없어요.');
  assert.equal(status.split, '나눠서 가능한 안 보기');
  assert.equal(status.change, true);
  s = split(s, NOW);
  assert.equal(s.phase, 'generating');
  s = ask(s, data);
  assert.equal(s.phase, 'proposal');
  const card = cardOf(s);
  assert.equal(card.heading, '나눠서 제안 · 2회');
  assert.deepEqual(card.rows.map((r) => r.length), ['30분', '1시간 30분']);
  assert.equal(card.amount[1], '제안된 시간 · 2시간');
  // 시간 바꾸기 keeps asking in pieces, as iOS keeps the placement.
  s = ask(generating(resume(s), NOW), data);
  assert.equal(s.proposal.adds.length, 2);
});

test('가능한 구성 lists two different proposals and one is picked (selectProposal)', () => {
  const data = withTask({ estimate: 60 });
  const one = findTime({ data, now: NOW, task: 't1', minutes: 60, period: { start: NOW, end: new Date(2026, 11, 10) } }).proposal;
  const two = findTime({ data, now: NOW, task: 't1', minutes: 60, period: { start: new Date(2026, 11, 10), end: new Date(2026, 11, 11) } }).proposal;
  let s = settle(generating(opened(data), NOW), { kind: 'proposal', proposal: one, choices: [one, { ...two, option: { name: '안 2', detail: '1회 · 1시간' } }] });
  assert.deepEqual(cardOf(s).options, [{ name: '안 1', detail: '1회 · 1시간', selected: true }, { name: '안 2', detail: '1회 · 1시간', selected: false }]);
  s = pick(s, 1);
  assert.deepEqual(cardOf(s).options.map((o) => o.selected), [false, true]);
  assert.match(cardOf(s).rows[0].interval, /12\.?\s?10|12\/10/);
  assert.equal(approval(approve(s), data, NOW).patch.put.weeks[0].plans.at(-1).day, 3);
});

test('이미 잡힌 시간 lists the task’s plans that have not ended, with iOS’s line under them', () => {
  const data = withTask({}, (d) => {
    d.projects.push(project('p1'));
    d.weeks.push(weekDoc([
      planOf('old', 't1', later(-120), later(-60), { task: 't1' }),
      planOf('b2', 'p1', later(300), later(360), { task: 't1' }),
    ]));
    return d;
  });
  let s = setMinutes(opened(data), 90);
  let e = editorOf(s, data, NOW);
  assert.equal(e.existing.rows.length, 1);
  assert.equal(e.existing.rows[0].title, '보고서');
  assert.match(e.existing.rows[0].time, /:/);
  assert.equal(e.existing.line, '기존 일정은 그대로 두고 새 시간을 잡아요.');
  assert.equal(e.existing.strong, false);
  assert.equal(editorOf(run(s, data), data, NOW).status.message,
    '같은 할 일의 기존 일정이 있어요. 그 시간을 포함한 총량이라면 할당형을 선택해 주세요.');

  s = setMode(s, 'allocation');
  e = editorOf(s, data, NOW);
  assert.equal(e.existing.line, '기존 1시간 포함 · 새로 필요한 시간 30분');
  assert.equal(e.existing.strong, true);

  const repair = beginRepair(IDLE, targetOf(data, 't1'), { id: `${MONDAY}:old` }, 75, NOW);
  e = editorOf(repair, data, NOW);
  assert.equal(e.existing.line, '이미 잡힌 시간과 별개로 1시간 15분을 더 잡아요.');
  assert.equal(e.existing.strong, true);
  assert.equal(editorOf(selectPreset(s, 'sevenDays', NOW), data, NOW).existing.rows.length, 1);
});

test('다시 잡기 and 다시 계획하기 plan for the block’s 할 일 only (planningTargetForBlock)', () => {
  const data = withTask({ estimate: 50 }, (d) => {
    d.projects.push(project('p1', { title: '발표', due: '2026-12-20' }));
    d.routines.push(routine('r1'));
    d.tasks.push(task('t2', { title: '자료 조사', project: 'p1', category: null }));
    d.weeks.push(weekDoc([
      planOf('own', 't1', later(-120), later(-60)),
      planOf('step', 'p1', later(-60), later(-30), { task: 't2' }),
      planOf('slot', 'p1', later(-30), later(0)),
      planOf('run', 'r1', later(-200), later(-140)),
    ]));
    return d;
  });
  assert.equal(repairTarget(data, `${MONDAY}:own`).target.task, 't1');
  assert.equal(repairTarget(data, `${MONDAY}:own`).plan.id, `${MONDAY}:own`);
  const step = repairTarget(data, `${MONDAY}:step`).target;
  assert.deepEqual(step, { task: 't2', project: 'p1', title: '자료 조사', area: '일', estimate: null, due: null, projectDue: '2026-12-20' });
  assert.equal(repairTarget(data, `${MONDAY}:slot`), null);
  assert.equal(repairTarget(data, `${MONDAY}:run`), null);
  assert.equal(repairTarget(data, `${MONDAY}:none`), null);
});

test('+ 할 일 starts 시간 잡기 without the estimate or the deadline, as iOS’s createdPlanningTarget', () => {
  const data = withTask({ estimate: 45, due: '2026-12-12' });
  const target = targetOf(data, 't1', { bare: true });
  assert.deepEqual(target, { task: 't1', project: null, title: '보고서', area: '일', estimate: null, due: null, projectDue: null });
  const e = editorOf(begin(IDLE, target, NOW), data, NOW);
  assert.equal(e.amountText, '미선택');
  assert.deepEqual(e.periods.map((p) => p.label), ['오늘', '3일', '7일', '직접']);
  assert.equal(targetOf(data, 'missing'), null);
  const loose = withTask({ category: null });
  assert.equal(targetOf(loose, 't1').area, '미지정');
});
