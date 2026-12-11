// Iru에게 말하기 (P29): iOS u1's DeterministicIruIntentInterpreter, the interpreter RootView gives PlanningCommandView,
// and the catalog of PlanningCommandPresentationMapper.intentCatalog, on the web's stored model. Each test names the
// Swift test it ports, or the Swift function whose rule it pins where iOS has no test of that rule.
import test from 'node:test';
import assert from 'node:assert/strict';
import { iruCatalog, interpretIru } from '../app/plan/logic/weekly-iru.js';
import { NOW, emptyData, task, routine, project, life, event, later } from './planning-fixture.mjs';

const ASK = {
  empty: '이번 주에 어떤 목표를 조정할지 알려 주세요.',
  which: '어떤 프로젝트나 루틴인지 하나만 골라 주세요.',
  same: '같은 이름의 항목이 여러 개예요. 어느 항목인지 하나만 골라 주세요.',
  amount: '이번 주에는 어느 정도를 원하세요?',
  desired: '최소량과 함께 목표량도 알려 주세요.',
  vague: '목표를 조금 더 구체적으로 알려 주세요.',
};

const times = (desired, minimum = null) => ({ unit: 'occurrences', desired, minimum });
const minutes = (desired, minimum = null) => ({ unit: 'minutes', desired, minimum });
const policy = (target, strength = 'intended', role = 'maintain') => ({ strength, role, target });
const item = (kind, key, title, target = null, strength = 'intended', role = 'maintain') =>
  ({ source: { kind, key }, title, policy: policy(target, strength, role) });

/** Phase6GStoreFixture: Fixture Project, 집중 and due at the week's end, carrying Fixture Step of 60 minutes. */
function fixture() {
  const data = emptyData();
  data.projects.push(project('fixture', { title: 'Fixture Project', status: 'focus', due: '2026-12-13' }));
  data.tasks.push(task('step', { title: 'Fixture Step', project: 'fixture', category: null, estimate: 60 }));
  return data;
}

const exercise = item('routine', 'exercise', '운동', times(3));
const reading = item('routine', 'reading', '독서', times(2));
const thesis = item('project', 'thesis', '논문', minutes(300), 'intended', 'focus');
const CATALOG = [exercise, reading, thesis];

/** What Iru makes of `text`: each item's policy by key, the question it asks, or 'planningRequest'. */
function heard(text, catalog = CATALOG) {
  const out = interpretIru(text, catalog);
  if (out.kind === 'clarification') return out.question;
  if (out.kind === 'planningRequest') return out.kind;
  return Object.fromEntries(out.items.map((i) => [i.source.key, i.policy]));
}

test('Desired-only language never fabricates a minimum (Phase6HIntentAndPlanningCommandTests.desiredOnlyHasNoMinimum)', () => {
  const catalog = iruCatalog(fixture(), NOW);
  assert.deepEqual(catalog, [item('project', 'fixture', 'Fixture Project', minutes(60), 'intended', 'focus')]);
  const out = interpretIru('Fixture Project 이번 주 8시간 집중', catalog);
  assert.deepEqual(out, { kind: 'weeklyDirection', originalText: 'Fixture Project 이번 주 8시간 집중',
    items: [{ source: { kind: 'project', key: 'fixture' }, policy: policy(minutes(480), 'intended', 'focus') }] });
});

test('An active Project can create its first confirmed weekly direction (Phase6HIntentAndPlanningCommandTests.unresolvedActiveProjectRemainsInIntentCatalog)', () => {
  const data = fixture();
  data.projects[0] = { ...data.projects[0], due: null };
  const catalog = iruCatalog(data, NOW);
  assert.deepEqual(catalog, [item('project', 'fixture', 'Fixture Project', null, 'intended', 'focus')]);
  assert.deepEqual(heard('Fixture Project 이번 주 1시간', catalog), { fixture: policy(minutes(60)) });
});

test('Explicit minimum language creates a typed band (Phase6HIntentAndPlanningCommandTests.explicitMinimumCreatesBand)', () => {
  assert.deepEqual(heard('Fixture Project 최소 2시간, 목표 5시간', iruCatalog(fixture(), NOW)),
    { fixture: policy(minutes(300, 120)) });
});

test('Explicit Korean occurrence words preserve minimum and desired band (Phase6HIntentAndPlanningCommandTests.explicitKoreanOccurrenceBand, Phase6IFinalE2EValidationTests.explicitBandCrossLayer)', () => {
  const routineItem = item('routine', 'r61', 'Fixture Routine');
  assert.deepEqual(interpretIru('Fixture Routine은 최소 두 번, 가능하면 세 번', [routineItem]), {
    kind: 'weeklyDirection', originalText: 'Fixture Routine은 최소 두 번, 가능하면 세 번',
    items: [{ source: { kind: 'routine', key: 'r61' }, policy: policy(times(3, 2)) }],
  });
});

test('I6 desired-only intent keeps minimum absent (Phase6IFinalE2EValidationTests.desiredOnlyCrossLayer)', () => {
  const projectItem = item('project', 'p', 'Fixture Project');
  assert.deepEqual(heard('Fixture Project 이번 주 8시간 정도', [projectItem]), { p: policy(minutes(480)) });
});

test('Unknown and ambiguous entities ask for clarification (Phase6HIntentAndPlanningCommandTests.ambiguousEntityClarifies)', () => {
  assert.deepEqual(interpretIru('존재하지 않는 프로젝트에 집중', iruCatalog(fixture(), NOW)),
    { kind: 'clarification', question: ASK.which, originalText: '존재하지 않는 프로젝트에 집중' });
});

test('Fixture Project 이번 주 반드시 names 반드시 and keeps the amount (Phase6HIntentAndPlanningCommandTests.unconfirmedIntentIsolation)', () => {
  // The list takes 반드시 from (required, _); no word names 유지, so the role reads maintain.
  assert.deepEqual(heard('Fixture Project 이번 주 반드시', iruCatalog(fixture(), NOW)),
    { fixture: policy(minutes(60), 'required', 'maintain') });
});

test('Standalone work items keep their own titles in the catalog (Phase6HIntentAndPlanningCommandTests.standaloneWorkItemTitles)', () => {
  const data = fixture();
  data.tasks.push(task('hw', { title: '과제 제출', estimate: 120 }));
  assert.ok(!iruCatalog(data, NOW).some((i) => i.source.key === 'hw'), 'not picked, not due, not begun');
  const catalog = iruCatalog(data, NOW, { tasks: { hw: { level: 'required' } } });
  assert.deepEqual(catalog.find((i) => i.source.key === 'hw'),
    item('task', 'hw', '과제 제출', minutes(120), 'required', 'focus'));
  assert.ok(!catalog.some((i) => i.title === '할 일'));
});

test('운동 이번 주 4번 gives 운동 4 and names no level (PlanningCommandWeeklyListTests.iruFillsTheList)', () => {
  const data = emptyData();
  data.routines.push(routine('exercise', { title: '운동', minutes: 60, weeklyTarget: 3 }));
  const catalog = iruCatalog(data, NOW);
  assert.deepEqual(catalog, [item('routine', 'exercise', '운동', times(3))]);
  assert.deepEqual(interpretIru('운동 이번 주 4번', catalog), { kind: 'weeklyDirection', originalText: '운동 이번 주 4번',
    items: [{ source: { kind: 'routine', key: 'exercise' }, policy: policy(times(4)) }] });
});

test('A passed 일정 is no goal to edit, and the 할 일 due this week is (PersonalMVPJourneyTests.aPassedScheduleEntryIsNoTaskDemand)', () => {
  const data = emptyData();
  data.events.push(event('visit', later(-24 * 60), later(-23 * 60), { title: '병원 진료' }));
  data.tasks.push(task('report', { title: '보고서', estimate: 60, due: '2026-12-12' }));
  const catalog = iruCatalog(data, NOW);
  // A web 카테고리 has no goal, so 보고서 joins by its deadline at 유지 where iOS's joins at its 카테고리's 집중.
  assert.deepEqual(catalog, [item('task', 'report', '보고서', minutes(60))]);
  assert.equal(heard('병원 진료 2시간', catalog), ASK.which);
});

test('the catalog is the week\'s projects and commitments, in id order, and nothing at rest (PlanningCommandPresentationMapper.intentCatalog)', () => {
  const data = emptyData();
  data.projects.push(project('open', { title: '논문', status: 'maintain' }), project('held', { title: '보류 프로젝트', status: 'hold' }),
    project('done', { title: '끝난 프로젝트', status: 'done' }), project('old', { title: '보관 프로젝트', archived: true }));
  data.routines.push(routine('run', { title: '달리기' }), routine('nap', { title: '낮잠', level: 'rest' }),
    routine('gone', { title: '보관 루틴', archived: true }), routine('heldRun', { title: '보류 루틴', project: 'held' }));
  data.tasks.push(task('free', { title: '언젠가 할 일' }), task('due', { title: '제출', due: '2026-12-11', estimate: 30 }),
    task('carried', { title: '논문 초안', project: 'open', category: null, due: '2026-12-11', estimate: 90 }),
    task('own', { title: '논문 교정', project: 'open', category: null, estimate: 30 }));
  data.events.push(event('meet', later(60), later(120), { title: '회의' }));
  data.life.push(life('sleep', [0, 1, 2, 3, 4, 5, 6], 23 * 60, 31 * 60, { title: '수면' }));
  data.memos.push({ id: 'm', title: '메모', start: '2026-12-09', end: '2026-12-09', category: null });

  // A project carrying its tasks wants their demand (WeeklyTargetOverlay); its task at its level is no item of its own.
  assert.deepEqual(iruCatalog(data, NOW), [
    item('project', 'open', '논문', minutes(90)),
    item('routine', 'run', '달리기', times(3)),
    item('task', 'due', '제출', minutes(30)),
  ]);

  // This week's values wake a 보류 project and a resting routine, and give a project's task a level of its own.
  const values = { projects: { held: { level: 'focus' } }, routines: { nap: { level: 'maintain', count: 2 } },
    tasks: { own: { level: 'focus' } } };
  assert.deepEqual(iruCatalog(data, NOW, values), [
    item('project', 'held', '보류 프로젝트'),
    item('project', 'open', '논문', minutes(90)),
    item('routine', 'nap', '낮잠', times(2)),
    item('routine', 'run', '달리기', times(3)),
    item('task', 'due', '제출', minutes(30)),
    item('task', 'own', '논문 교정', minutes(30), 'intended', 'focus'),
  ]);
});

test('an empty text asks what to change, with the text as typed (DeterministicIruIntentInterpreter.interpret)', () => {
  assert.deepEqual(interpretIru('  \n ', CATALOG), { kind: 'clarification', question: ASK.empty, originalText: '  \n ' });
  assert.deepEqual(interpretIru('', CATALOG), { kind: 'clarification', question: ASK.empty, originalText: '' });
});

test('계획, 계획 맞춰, and 계획해 plan the week before any title is read (DeterministicIruIntentInterpreter.interpret)', () => {
  assert.equal(heard(' 계획 '), 'planningRequest');
  assert.equal(heard('이번 주 계획 맞춰 줘'), 'planningRequest');
  assert.equal(heard('운동 3번 넣어서 계획해 줘'), 'planningRequest');
  assert.equal(heard('계획', []), 'planningRequest');
  assert.equal(heard('계획 세우기'), ASK.which);
  assert.equal(heard('계획표'), ASK.which);
});

test('no title in the text, or one two items share, asks which; an empty title matches nothing (DeterministicIruIntentInterpreter.interpret)', () => {
  assert.deepEqual(interpretIru(' 수영 3번 ', CATALOG), { kind: 'clarification', question: ASK.which, originalText: ' 수영 3번 ' });
  assert.equal(heard('운동 2번', [exercise, item('routine', 'exercise2', '운동', times(1))]), ASK.same);
  assert.deepEqual(heard('운동 2번', [item('task', 'blank', ''), exercise]), { exercise: policy(times(2)) });
  assert.equal(heard('아무 말', [item('task', 'blank', '')]), ASK.which);
});

test('titles and words match without case and in either Unicode form (String.localizedCaseInsensitiveContains)', () => {
  assert.deepEqual(heard('fixture PROJECT 2시간', [item('project', 'fx', 'Fixture Project')]), { fx: policy(minutes(120)) });
  assert.deepEqual(heard('운동 반드시'.normalize('NFD')), { exercise: policy(times(3), 'required') });
  const decomposed = item('routine', 'nfd', '운동'.normalize('NFD'), times(1));
  assert.deepEqual(heard('운동 반드시', [decomposed]), { nfd: policy(times(1), 'required') });
  assert.equal(heard('운동 2번', [exercise, decomposed]), ASK.same, 'one name in two Unicode forms');
});

test('strength and role come from their words alone, never from the item (DeterministicIruIntentInterpreter.policy)', () => {
  const said = (text) => { const p = heard(text).exercise; return `${p.strength} ${p.role}`; };
  for (const text of ['운동 반드시', '운동 무조건', '운동 꼭 지켜 줘', '운동 반드시, 여유 있게']) assert.equal(said(text), 'required maintain', text);
  for (const text of ['운동 여유 있을 때', '운동 시간 남으면', '운동 시간 되면']) assert.equal(said(text), 'optional maintain', text);
  for (const text of ['운동 집중', '운동 제일 많이', '운동 우선']) assert.equal(said(text), 'intended focus', text);
  assert.deepEqual(heard('논문 2시간'), { thesis: policy(minutes(120)) }, '논문 is 집중 and the text names no role');
});

test('an amount is a count before hours, the largest one, and Korean number words count (DeterministicIruIntentInterpreter.normalizedNumericUnits)', () => {
  assert.deepEqual(heard('운동 3번 아니 5번').exercise.target, times(5));
  assert.deepEqual(heard('운동 2회 1시간').exercise.target, times(2));
  assert.deepEqual(heard('논문 3시간').thesis.target, minutes(180));
  const words = [['하나', 1], ['둘', 2], ['셋', 3], ['넷', 4], ['다섯', 5], ['여섯', 6], ['일곱', 7], ['여덟', 8], ['아홉', 9],
    ['열', 10], ['한', 1], ['두', 2], ['세', 3], ['네', 4]];
  for (const [word, n] of words) {
    for (const unit of ['번', '회']) {
      assert.deepEqual(heard(`운동 ${word} ${unit}`).exercise.target, times(n), `${word} ${unit}`);
      assert.deepEqual(heard(`운동 ${word}${unit}`).exercise.target, times(n), `${word}${unit}`);
    }
    assert.deepEqual(heard(`논문 ${word} 시간`).thesis.target, minutes(n * 60), `${word} 시간`);
    assert.deepEqual(heard(`논문 ${word}시간`).thesis.target, minutes(n * 60), `${word}시간`);
  }
  // Only a word right before its unit counts, so 열두 번 reads as 열2 번.
  assert.deepEqual(heard('운동 열두 번').exercise.target, times(2));
});

test('최소 makes a band with the largest other amount, or else the item\'s own (DeterministicIruIntentInterpreter.makeTarget)', () => {
  assert.deepEqual(heard('운동 최소 2번 목표 4번').exercise.target, times(4, 2));
  assert.deepEqual(heard('운동 최소 2번').exercise.target, times(3, 2));
  assert.deepEqual(heard('논문 최소 2시간').thesis.target, minutes(300, 120));
  assert.equal(heard('명상 최소 2번', [item('routine', 'calm', '명상')]), ASK.desired);
  assert.equal(heard('발표 최소 1시간', [item('project', 'talk', '발표', minutes(90))]), ASK.desired, '90 minutes is no whole hour');
  assert.equal(heard('운동 최소 5번'), ASK.vague, 'its own 3 is below 최소 5');
  assert.equal(heard('운동 최소 4번, 2번'), ASK.vague);
  // As iOS: a stated amount equal to 최소 is passed over, and the item's own number is taken in the text's unit.
  assert.deepEqual(heard('운동 최소 2번 목표 2번').exercise.target, times(3, 2));
  assert.deepEqual(heard('운동 최소 2시간').exercise.target, minutes(180, 120));
});

test('a vague amount asks how much, and no amount keeps the item\'s (DeterministicIruIntentInterpreter.policy)', () => {
  assert.equal(heard('운동 몇 번 할까'), ASK.amount);
  assert.equal(heard('운동 어느 정도'), ASK.amount);
  assert.equal(heard('운동 좀 더'), ASK.amount);
  assert.deepEqual(heard('운동 3번 몇 번이든').exercise.target, times(3));
  // 좀 asks only with a space after it, as iOS's word list has it.
  assert.deepEqual(heard('운동 좀').exercise.target, times(3));
  assert.deepEqual(heard('운동 반드시').exercise.target, times(3));
});

test('each title reads its own clause of the text (DeterministicIruIntentInterpreter.clause)', () => {
  assert.deepEqual(heard('운동 반드시 4번, 독서 여유 있게 1번'),
    { exercise: policy(times(4), 'required'), reading: policy(times(1), 'optional') });
  assert.deepEqual(heard('운동 4번. 독서는 집중해서 2번'), { exercise: policy(times(4)), reading: policy(times(2), 'intended', 'focus') });
  assert.deepEqual(heard('운동 4번\n독서 2번'), { exercise: policy(times(4)), reading: policy(times(2)) });
  assert.deepEqual(heard('운동 4번。독서 2번'), { exercise: policy(times(4)), reading: policy(times(2)) });
  assert.deepEqual(heard('운동 4번, 반드시'), { exercise: policy(times(4), 'required') });
  // As iOS: a piece stops at the next title, a period splits 1.5, and a title inside another matches with it.
  assert.deepEqual(heard('운동, 독서 둘 다 5번'), { exercise: policy(times(3)), reading: policy(times(5)) });
  assert.deepEqual(heard('논문 1.5시간'), { thesis: policy(minutes(300)) });
  assert.deepEqual(heard('아침 산책 2번', [item('routine', 'walk', '산책'), item('routine', 'morning', '아침 산책')]),
    { walk: policy(times(2)), morning: policy(times(2)) });
});

test('items come in iOS\'s id order with the trimmed text, and the first item\'s question wins (IruIntentDraft.init)', () => {
  const report = item('task', 'aa', '보고서');
  const out = interpretIru('  독서 1번, 보고서 반드시, 논문 2시간, 운동 3번 ', [report, ...CATALOG]);
  assert.equal(out.originalText, '독서 1번, 보고서 반드시, 논문 2시간, 운동 3번');
  assert.deepEqual(out.items.map((i) => i.source.key), ['thesis', 'exercise', 'reading', 'aa']);
  assert.equal(heard('논문 몇 번, 명상 최소 2번', [item('routine', 'calm', '명상'), thesis]), ASK.amount);
});

test('white space is Unicode White_Space, as Swift trims it and ICU\'s \\s reads it (DeterministicIruIntentInterpreter.interpret)', () => {
  assert.equal(heard('\u0085계획　'), 'planningRequest');
  assert.equal(heard('﻿계획'), ASK.which, 'U+FEFF is no white space');
  assert.deepEqual(heard('운동 3\u0085번').exercise.target, times(3));
  assert.deepEqual(heard('운동 5﻿번').exercise.target, times(3), 'no count, so 운동 keeps its 3');
});

test('a number past Int64 is no number (Int.init in DeterministicIruIntentInterpreter.allNumbers)', () => {
  assert.deepEqual(heard('운동 99999999999999999999번').exercise.target, times(3));
  assert.deepEqual(heard('운동 최소 99999999999999999999번 4번').exercise.target, times(4));
});
