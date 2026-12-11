// The Plan tab's 이번 주 list (P18–P22), ported from iOS u1's WeeklyPlanListBuilderTests, WeeklyPlanListChangesTests,
// WeeklyPlanListLevelGroupTests, WeeklyPlanListStoreTests, PlanningCommandWeeklyListTests, RemainingTimeJourneyTests,
// and the words of WeeklyPlanListView. iOS's fixture is Thursday 2026-11-05 09:00 in the week of 2 to 9 November; here
// it is Thursday 2026-12-10 09:00 in the week of Monday 2026-12-07, so iOS's day n is day n + 5: Saturday the 12th is
// within 7 days, the 31st is not, and Monday the 7th has passed.

import test from 'node:test';
import assert from 'node:assert/strict';
import { emptyData, task, routine, project, planOf, weekDoc, record, MONDAY } from './planning-fixture.mjs';
import { buildContext, axisOf } from '../core/planning/context.js';
import { DAY, dateKey } from '../core/time.js';
import {
  LEVELS, LEVEL_WORDS, levelWord, weekValues, weeklyList, applyEdit, fillFromIru, durationText, weekSoFar,
  partlyPlacedText, begunText, deadlineText, dateTimeText, captionLines, trailingAmount,
} from '../app/plan/logic/weekly-list.js';

const NOW = new Date(2026, 11, 10, 9, 0);
const day = (n) => `2026-12-${String(n).padStart(2, '0')}`;
const at = (n, hour, minute = 0) => new Date(2026, 11, n, hour, minute);
const plus = (d, minutes) => new Date(d.getTime() + minutes * 60000);

// ---- the fixture (WeeklyPlanListFixture)

/** A routine: 유지, 주 3회. Its `level` 'focus' is iOS's frontline, 'rest' its dormant. */
const r = (title, over = {}) => routine(title, over);
/** A project: 유지. */
const p = (title, over = {}) => project(title, { status: 'maintain', ...over });

let serial = 0;
/**
 * A task with what the list reads of it: 예상 60분 unless `minutes` says otherwise; `begun` is 진행 중; `recorded`
 * minutes are an 일부 of Monday this week, which also makes it begun; `placedAt` is a plan later this week of
 * `placedMinutes`, its 예상 when not given.
 */
function w(title, { of = null, minutes = 60, due = null, begun = false, recorded = 0, order = 0, placedAt = null,
  placedMinutes = null, status = null } = {}) {
  const t = task(title, { project: of, category: of ? null : 'c1', estimate: minutes, due, order,
    status: status ?? (begun && !recorded ? 'doing' : 'todo') });
  const plans = [], records = [];
  if (recorded) records.push(record(planOf(`r${++serial}`, of ?? title, at(7, 10), plus(at(7, 10), recorded), { task: title }), 'partial', recorded));
  if (placedAt) plans.push(planOf(`p${++serial}`, of ?? title, placedAt, plus(placedAt, placedMinutes ?? minutes), { task: title }));
  return { task: t, plans, records };
}

/** A record made by hand, of any day: `id` is its plan's. */
const entry = (id, { item, taskId = null, date, from, to, status, minutes = null, made = '2026-12-01T00:00:00.000Z' }) => ({
  id: `rec:block:${id}`, ref: { kind: 'block', id }, date, status, minutes, task: taskId, title: taskId ?? item, category: 'c1',
  item, start: `${date}T${from}`, end: `${date}T${to}`, at: made,
});

function world({ routines = [], projects = [], tasks = [], values = null, plans = [], records = [], weeks = [] } = {}) {
  const d = emptyData();
  d.routines = routines;
  d.projects = projects;
  d.tasks = tasks.map((x) => x.task);
  const doc = weekDoc([...plans, ...tasks.flatMap((x) => x.plans)]);
  if (values) doc.values = values;
  d.weeks = [doc, ...weeks];
  d.records = [...records, ...tasks.flatMap((x) => x.records)];
  return d;
}

const list = (d, draft) => weeklyList(d, NOW, draft);
const row = (l, title) => l.rows.find((x) => x.title === title);
const titles = (rows) => rows.map((x) => x.title);
const entries = (group) => group.entries.map((e) => e.row.title);
const edit = (l, draft, kind, title, more = {}) => applyEdit(l, draft, { kind, row: row(l, title), ...more });

/** Planning's levels (context.js), which every row the week reads must show. A placed task planning asks nothing of. */
function agree(l, d, values) {
  const ctx = buildContext({ data: d, now: NOW, horizon: { start: axisOf(NOW).ofKey(dateKey(NOW)), end: 7 * DAY }, values });
  const planned = [['routine', ctx.levels.routines], ['project', ctx.levels.projects], ['task', ctx.levels.tasks]];
  for (const [kind, levels] of planned) {
    for (const [ref, value] of levels) {
      const x = l.rows.find((y) => y.id === `${kind}:${ref}`);
      assert.ok(x, `${kind}:${ref}`);
      if (x.placedStart) continue;
      assert.equal(x.level, value.level, x.title);
    }
  }
  return ctx;
}

// ---- WeeklyPlanListBuilderTests

test('WeeklyPlanListBuilderTests.restingRoutinesAreAtRest: a 쉬는 중 routine and one resting with its project are at 쉼, apart from the others', () => {
  const l = list(world({
    routines: [r('운동'), r('독서', { level: 'rest', weeklyTarget: 2 }),
      r('밴드 연습', { level: 'focus', weeklyTarget: 1, order: 1, project: '동아리' })],
    projects: [p('동아리', { status: 'hold' })],
  }));

  assert.deepEqual(titles(l.routines), ['운동']);
  const exercise = row(l, '운동');
  assert.equal(exercise.level, 'maintain');
  assert.equal(exercise.amount, 3);
  assert.equal(exercise.canChange, true);
  assert.deepEqual(new Set(titles(l.restingRoutines)), new Set(['독서', '밴드 연습']));
  for (const x of l.restingRoutines) {
    assert.equal(x.level, 'rest', x.title);
    assert.equal(x.defaultLevel, 'rest', x.title);
    assert.equal(x.canChange, true, x.title);
    assert.equal(x.amount, 0, x.title);
    assert.equal(x.isThisWeekOnly, false, x.title);
  }
  assert.equal(row(l, '밴드 연습').caption, 'projectRests');
});

test('WeeklyPlanListBuilderTests.anOnHoldProjectIsAtRest: a 보류 project is at 쉼, after the projects of the week, and its tasks rest with it', () => {
  const l = list(world({
    projects: [p('동아리', { status: 'hold' }), p('캡스톤')],
    tasks: [w('발표 준비', { of: '동아리', due: day(12) })],
  }));

  assert.deepEqual(l.projects.map((s) => s.project.title), ['캡스톤', '동아리']);
  const section = l.projects.at(-1);
  assert.equal(section.project.level, 'rest');
  assert.equal(section.project.defaultLevel, 'rest');
  assert.equal(section.project.canChange, true);
  assert.deepEqual(titles(section.tasks), ['발표 준비']);
  const talk = section.tasks[0];
  assert.equal(talk.level, 'rest');
  assert.equal(talk.caption, 'projectRests');
  assert.equal(talk.canChange, false);
});

test("WeeklyPlanListBuilderTests.projectTasksAreGrouped: a project's tasks in the week come first, then the ones already placed, then its others with a deadline at 쉼, and the rest are counted in 다른 할 일", () => {
  const l = list(world({
    projects: [p('캡스톤')],
    tasks: [
      w('발표', { of: '캡스톤', due: day(31), order: 0 }),
      w('참고 문헌', { of: '캡스톤', order: 1 }),
      w('자료 정리', { of: '캡스톤', begun: true, order: 2 }),
      w('보고서', { of: '캡스톤', minutes: 120, due: day(12), order: 3 }),
      w('설문', { of: '캡스톤', due: day(11), order: 4, placedAt: at(11, 14) }),
    ],
  }));

  const section = l.projects[0];
  assert.deepEqual(titles(section.tasks), ['보고서', '자료 정리', '설문', '발표']);
  assert.deepEqual(section.tasks.map((x) => x.level), ['maintain', 'maintain', 'rest', 'rest']);
  assert.deepEqual(titles(section.otherTasks), ['참고 문헌']);
  assert.equal(section.otherTasks[0].level, 'rest');
  assert.equal(row(l, '발표').caption, 'due');
  assert.equal(row(l, '발표').canChange, true);
  assert.equal(row(l, '자료 정리').caption, 'begun');
  // A task with its block later this week already has its time: the list says when, and offers no level.
  assert.equal(row(l, '설문').caption, 'placed');
  assert.equal(row(l, '설문').canChange, false);
  // The project has no amount of its own: it shows the minutes of its tasks in the week.
  assert.equal(section.project.amount, 120);
});

test('WeeklyPlanListBuilderTests.aPlacedTaskSaysWhen: a task placed later this week says when, has no level control, and is not in its project\'s sum', () => {
  const l = list(world({
    projects: [p('캡스톤')],
    tasks: [
      w('보고서', { of: '캡스톤', minutes: 120, due: day(12), order: 0 }),
      w('설문', { of: '캡스톤', minutes: 60, order: 1, placedAt: at(11, 14) }),
      w('발표', { of: '캡스톤', minutes: 60, due: day(31), order: 2 }),
      w('장보기', { minutes: 30, placedAt: at(12, 10) }),
      w('서류', { minutes: 30, due: day(11) }),
    ],
  }));

  const section = l.projects[0];
  assert.deepEqual(titles(section.tasks), ['보고서', '설문', '발표']);
  assert.deepEqual(section.otherTasks, []);
  const survey = row(l, '설문');
  assert.equal(survey.caption, 'placed');
  assert.equal(survey.placedStart, '2026-12-11T14:00');
  assert.equal(survey.level, 'rest');
  assert.equal(survey.canChange, false);
  assert.equal(section.project.amount, 120);
  assert.deepEqual(titles(l.tasks), ['서류', '장보기']);
  assert.equal(row(l, '장보기').placedStart, '2026-12-12T10:00');
  assert.equal(row(l, '장보기').canChange, false);
  assert.deepEqual(l.otherTasks, []);

  // The list cannot give a placed task a level: it is changed in the calendar.
  assert.deepEqual(edit(l, {}, 'level', '설문', { level: 'focus' }), {});
});

test('WeeklyPlanListBuilderTests.aRoutineCarriesItsWeekSoFar, WeeklyPlanListStoreTests.theReadGivesWhatIsPlaced: a routine\'s occurrences done and placed this week as planning counts them, and a placed task its first piece', () => {
  const tuesday = planOf('ex-tue', '운동', at(8, 9), at(8, 10));
  const wednesday = planOf('ex-wed', '운동', at(9, 9), at(9, 10));
  const saturday = planOf('ex-sat', '운동', at(12, 9), at(12, 10));
  const pieces = [
    planOf('rep-sat', '캡스톤', at(12, 9), at(12, 10), { task: '보고서' }),
    planOf('rep-fri', '캡스톤', at(11, 14), at(11, 15), { task: '보고서' }),
  ];
  const l = list(world({
    routines: [r('운동'), r('독서', { weeklyTarget: 2, order: 1 })],
    projects: [p('캡스톤')],
    tasks: [w('보고서', { of: '캡스톤', minutes: 120, due: day(12) })],
    // 운동: done on Tuesday, placed on Saturday; Wednesday's block has no record, so it is neither. Last Thursday's done
    // one is another week's.
    plans: [tuesday, wednesday, saturday, ...pieces],
    records: [record(tuesday, 'done', null),
      entry('2026-11-30:ex-thu', { item: '운동', date: '2026-12-03', from: '09:00', to: '10:00', status: 'done' })],
  }));

  const exercise = row(l, '운동');
  assert.equal(exercise.doneThisWeek, 1);
  assert.equal(exercise.placedThisWeek, 1);
  assert.equal(exercise.amount, 3);
  assert.equal(row(l, '독서').doneThisWeek, 0);
  assert.equal(row(l, '독서').placedThisWeek, 0);
  assert.equal(row(l, '보고서').placedStart, '2026-12-11T14:00');
});

test('WeeklyPlanListBuilderTests.remainingTimeStartsFromTheRecords: a begun task\'s 남은 시간 starts as 예상 less 기록, and is empty with no 기록 or 기록 at or above 예상', () => {
  const l = list(world({ tasks: [
    w('보고서', { minutes: 180, begun: true, recorded: 60 }),
    w('발표 자료', { minutes: 180, begun: true }),
    w('설문 정리', { minutes: 60, begun: true, recorded: 90 }),
    w('코드 정리', { minutes: 60, begun: true, recorded: 60 }),
  ] }));

  const report = row(l, '보고서');
  assert.equal(report.level, 'maintain');
  assert.equal(report.amount, 120);
  assert.equal(report.estimate, 180);
  assert.equal(report.recorded, 60);
  assert.equal(row(l, '발표 자료').amount, null);
  assert.equal(row(l, '설문 정리').amount, null);
  assert.equal(row(l, '코드 정리').amount, null);
});

test('WeeklyPlanListBuilderTests.aPastDeadlineIsShown: a task past its deadline is at 쉼 with 마감 지남, and cannot be picked', () => {
  const l = list(world({ tasks: [w('신청서', { minutes: 30, due: day(7) })] }));

  assert.deepEqual(titles(l.tasks), ['신청서']);
  const x = row(l, '신청서');
  assert.equal(x.level, 'rest');
  assert.equal(x.caption, 'pastDeadline');
  assert.equal(x.canChange, false);
});

test('WeeklyPlanListBuilderTests.aWeekValueIsThisWeekOnly: a value for this week reads 이번 주만, and a row with none does not', () => {
  const l = list(world({
    routines: [r('운동'), r('독서', { weeklyTarget: 2, order: 1 })],
    values: { routines: { 운동: { level: 'focus', count: 2 } } },
  }));

  const changed = row(l, '운동');
  assert.equal(changed.level, 'focus');
  assert.equal(changed.defaultLevel, 'maintain');
  assert.equal(changed.amount, 2);
  assert.equal(changed.isThisWeekOnly, true);
  assert.equal(row(l, '독서').isThisWeekOnly, false);
});

test('WeeklyPlanListBuilderTests.theDraftShowsAtOnce: a change in the draft shows at once, and a project at 쉼 rests its tasks', () => {
  const d = world({ projects: [p('캡스톤')], tasks: [w('보고서', { of: '캡스톤', minutes: 120, due: day(12) })] });
  const l = list(d, edit(list(d), {}, 'level', '캡스톤', { level: 'rest' }));

  const capstone = row(l, '캡스톤');
  assert.equal(capstone.level, 'rest');
  assert.equal(capstone.isThisWeekOnly, true);
  const report = row(l, '보고서');
  assert.equal(report.level, 'rest');
  assert.equal(report.caption, 'projectRests');
  assert.equal(report.canChange, false);
});

test('WeeklyPlanListBuilderTests.aRestingRoutineWakes: a routine at 쉼 by default takes a level and its count in the draft at once, stays under 쉼 until a reload, and then sits with the routines by its level this week', () => {
  const routines = [r('영어 공부', { level: 'focus', weeklyTarget: 4, order: 0 }), r('운동', { order: 1 }),
    r('독서', { level: 'rest', weeklyTarget: 2, order: 3 }),
    r('밴드 연습', { level: 'focus', weeklyTarget: 1, order: 4, project: '동아리' })];
  const projects = [p('동아리', { status: 'hold' })];
  const read = list(world({ routines, projects }));
  let draft = edit(read, {}, 'level', '독서', { level: 'focus' });
  draft = edit(read, draft, 'level', '밴드 연습', { level: 'maintain' });

  const drafted = list(world({ routines, projects }), draft);

  const woken = row(drafted, '독서');
  assert.equal(woken.level, 'focus');
  assert.equal(woken.amount, 2);
  assert.equal(woken.isThisWeekOnly, true);
  assert.equal(woken.defaultLevel, 'rest');
  // Nothing moves under a tap.
  assert.deepEqual(titles(drafted.routines), ['영어 공부', '운동']);
  assert.deepEqual(new Set(titles(drafted.restingRoutines)), new Set(['독서', '밴드 연습']));
  // While woken, a routine resting with its project still says why it rests by default.
  assert.equal(row(drafted, '밴드 연습').caption, 'projectRests');
  assert.equal(row(drafted, '밴드 연습').level, 'maintain');

  const reloaded = list(world({ routines, projects, values: drafted.changes.values }));

  assert.deepEqual(titles(reloaded.routines), ['영어 공부', '독서', '운동', '밴드 연습']);
  assert.deepEqual(reloaded.restingRoutines, []);
  assert.equal(row(reloaded, '독서').level, 'focus');
  assert.equal(row(reloaded, '독서').isThisWeekOnly, true);
  assert.equal(row(reloaded, '밴드 연습').caption, 'projectRests');
  assert.equal(reloaded.changes, null);
});

test('WeeklyPlanListBuilderTests.anOnHoldProjectWakes: a 보류 project set to a level in the draft rests no longer: its tasks can be picked and its due ones join at once, and after a reload it sits with this week\'s projects by its deadline', () => {
  const projects = [p('캡스톤'), p('동아리', { status: 'hold', due: day(25) })];
  const tasks = [w('발표 준비', { of: '동아리', minutes: 60, due: day(12), order: 0 }),
    w('회의록', { of: '동아리', minutes: 30, order: 1 }), w('보고서', { of: '캡스톤', minutes: 60, order: 0 })];
  const before = list(world({ projects, tasks }));
  assert.deepEqual(before.projects.map((s) => s.project.title), ['캡스톤', '동아리']);

  const drafted = list(world({ projects, tasks }), edit(before, {}, 'level', '동아리', { level: 'maintain' }));

  assert.equal(row(drafted, '동아리').level, 'maintain');
  assert.equal(row(drafted, '동아리').isThisWeekOnly, true);
  assert.equal(row(drafted, '동아리').amount, 60);
  const talk = row(drafted, '발표 준비');
  assert.equal(talk.level, 'maintain');
  assert.equal(talk.canChange, true);
  assert.equal(talk.caption, 'due');
  const notes = row(drafted, '회의록');
  assert.equal(notes.level, 'rest');
  assert.equal(notes.canChange, true);
  assert.deepEqual(drafted.projects.map((s) => s.project.title), ['캡스톤', '동아리']);

  const reloaded = list(world({ projects, tasks, values: drafted.changes.values }));

  assert.deepEqual(reloaded.projects.map((s) => s.project.title), ['동아리', '캡스톤']);
  assert.equal(row(reloaded, '동아리').level, 'maintain');
  assert.deepEqual(titles(reloaded.projects[0].tasks), ['발표 준비', '회의록']);
  assert.equal(row(reloaded, '발표 준비').level, 'maintain');
});

test('WeeklyPlanListBuilderTests.aRestingItemsOwnDefaultDoesNotApply: a stored default of an item at 쉼 by default does not apply: it reads 쉼 whatever is left on it', () => {
  const l = list(world({
    routines: [r('밴드 연습', { level: 'focus', strength: 'required', weeklyTarget: 2, project: '동아리' }),
      r('독서', { level: 'rest', weeklyTarget: 2, minimumCount: 1, order: 1 })],
    projects: [p('동아리', { status: 'hold', level: 'required' })],
    tasks: [w('발표 준비', { of: '동아리', due: day(12) })],
  }));

  for (const title of ['동아리', '밴드 연습', '독서', '발표 준비']) {
    assert.equal(row(l, title).level, 'rest', title);
    assert.equal(row(l, title).defaultLevel, 'rest', title);
  }
  assert.equal(row(l, '독서').minimum, null);
  assert.deepEqual(new Set(titles(l.restingRoutines)), new Set(['밴드 연습', '독서']));
  assert.equal(l.changes, null);
});

// ---- WeeklyPlanListChangesTests

test('WeeklyPlanListChangesTests.nothingTouched: nothing touched changes nothing, and a value stored for another week does not apply', () => {
  const lastWeek = { ...weekDoc([], '2026-11-30'), values: { routines: { 운동: { level: 'focus', count: 4 } } } };
  const d = world({
    routines: [r('운동')],
    projects: [p('캡스톤')],
    tasks: [w('보고서', { of: '캡스톤', due: day(12) }), w('자료 정리', { of: '캡스톤', begun: true })],
    weeks: [lastWeek],
  });
  const l = list(d);

  assert.equal(l.changes, null);
  assert.equal(row(l, '운동').level, 'maintain');
  assert.deepEqual(weekValues(d, MONDAY), {});
  assert.deepEqual(weekValues(d, '2026-11-30'), lastWeek.values);
  assert.deepEqual(weekValues(d, '2026-12-14'), {});
  assert.equal(l.week, MONDAY);
  assert.equal(l.readAt, NOW);
});

test('WeeklyPlanListChangesTests.aLevelIsOneWeekValue: a level picked in the list is one value for this week', () => {
  const d = world({ routines: [r('운동')] });

  assert.deepEqual(list(d, edit(list(d), {}, 'level', '운동', { level: 'focus' })).changes,
    { values: { routines: { 운동: { level: 'focus', count: 3 } } }, count: 1 });
});

test("WeeklyPlanListChangesTests.backToTheDefaultClears: back to the default clears this week's value", () => {
  const d = world({
    routines: [r('운동'), r('독서', { weeklyTarget: 2, order: 1 })],
    values: { routines: { 운동: { level: 'focus', count: 2 }, 독서: { count: 1 } } },
  });
  const l = list(d);
  let draft = edit(l, {}, 'reset', '운동');
  // The same by hand: the count back to the routine's own weekly target.
  draft = edit(l, draft, 'count', '독서', { count: 2 });

  const changed = list(d, draft);

  assert.deepEqual(changed.changes, { values: {}, count: 2 });
  assert.equal(row(changed, '운동').level, 'maintain');
  assert.equal(row(changed, '운동').amount, 3);
  assert.equal(row(changed, '운동').isThisWeekOnly, false);
});

test("WeeklyPlanListChangesTests.anUntouchedPrefillIsStored: a begun task's 남은 시간 left as it was filled in is stored with no level of its own", () => {
  const l = list(world({ projects: [p('캡스톤')], tasks: [w('보고서', { of: '캡스톤', minutes: 180, begun: true, recorded: 60 })] }));

  assert.deepEqual(l.changes, { values: { tasks: { 보고서: { remaining: 120, setAt: NOW.toISOString() } } }, count: 1 });
  // The 남은 시간 is this week's alone; it is no change of level.
  assert.equal(row(l, '보고서').isThisWeekOnly, false);
});

test("WeeklyPlanListChangesTests.aCountAloneHasNoLevel: a routine's count alone is a count with no level", () => {
  const d = world({ routines: [r('운동', { level: 'focus' })] });

  const l = list(d, edit(list(d), {}, 'count', '운동', { count: 2 }));

  assert.deepEqual(l.changes, { values: { routines: { 운동: { count: 2 } } }, count: 1 });
  assert.equal(row(l, '운동').level, 'focus');
  assert.equal(row(l, '운동').amount, 2);
});

test('WeeklyPlanListChangesTests.aMinimumThisWeek: another 최소 this week is a band with no level, and taking the 최소 off needs the level', () => {
  const d = world({ routines: [r('운동', { minimumCount: 1 })] });
  const l = list(d);
  assert.equal(row(l, '운동').minimum, 1);

  const withTwo = list(d, edit(l, {}, 'minimum', '운동', { minimum: 2 }));
  const withNone = list(d, edit(l, {}, 'minimum', '운동', { minimum: null }));

  assert.deepEqual(withTwo.changes, { values: { routines: { 운동: { count: 3, minimum: 2 } } }, count: 1 });
  assert.equal(row(withTwo, '운동').minimum, 2);
  assert.deepEqual(withNone.changes, { values: { routines: { 운동: { level: 'maintain', count: 3 } } }, count: 1 });
  assert.equal(row(withNone, '운동').minimum, null);
  assert.equal(row(withNone, '운동').level, 'maintain');
});

test('WeeklyPlanListChangesTests.restAndPick: 쉼 for a project or a task stores 0 for the week, and picking a task stores its level', () => {
  const d = world({
    projects: [p('캡스톤'), p('동아리', { status: 'focus', order: 1 })],
    tasks: [w('보고서', { of: '캡스톤', due: day(12) }), w('발표', { of: '캡스톤', due: day(31), order: 1 })],
  });
  const l = list(d);
  let draft = edit(l, {}, 'level', '보고서', { level: 'rest' });
  draft = edit(l, draft, 'level', '발표', { level: 'maintain' });
  draft = edit(l, draft, 'level', '동아리', { level: 'rest' });

  const changed = list(d, draft);

  assert.deepEqual(changed.changes, { values: {
    tasks: { 보고서: { level: 'rest' }, 발표: { level: 'maintain' } },
    projects: { 동아리: { level: 'rest' } },
  }, count: 3 });
  assert.equal(row(changed, '발표').level, 'maintain');
  assert.equal(row(changed, '보고서').level, 'rest');
});

test('WeeklyPlanListChangesTests.wakingARestingRoutine: waking a routine at 쉼 by default stores its level with its count, or its band; at 쉼 it stores nothing, and back to 쉼 clears', () => {
  const d = world({ routines: [r('독서', { level: 'rest', weeklyTarget: 3 })] });
  const read = list(d);
  const woken = edit(read, {}, 'level', '독서', { level: 'maintain' });
  const banded = edit(read, woken, 'minimum', '독서', { minimum: 1 });

  assert.deepEqual(list(d, woken).changes.values, { routines: { 독서: { level: 'maintain', count: 3 } } });
  assert.deepEqual(list(d, banded).changes.values, { routines: { 독서: { level: 'maintain', count: 3, minimum: 1 } } });
  // A count at 쉼 plans nothing, so it is no change (WeeklyPlanListDraft.setCount alone).
  const atRest = list(d, { 'routine:독서': { level: 'rest', count: 5, minimum: null } });
  assert.equal(atRest.changes, null);
  assert.equal(row(atRest, '독서').isThisWeekOnly, false);
  // The list's count wakes it at 유지 (PlanningCommandCoordinator.setCount).
  assert.deepEqual(list(d, edit(read, {}, 'count', '독서', { count: 5 })).changes.values,
    { routines: { 독서: { level: 'maintain', count: 5 } } });

  // With its value stored, 기본으로, 쉼, or a count of 0 clears it.
  const stored = world({ routines: [r('독서', { level: 'rest', weeklyTarget: 3 })],
    values: { routines: { 독서: { level: 'maintain', count: 2 } } } });
  const storedList = list(stored);
  assert.equal(row(storedList, '독서').level, 'maintain');
  assert.equal(row(storedList, '독서').amount, 2);
  const drafts = [
    edit(storedList, {}, 'reset', '독서'),
    edit(storedList, {}, 'level', '독서', { level: 'rest' }),
    edit(storedList, {}, 'count', '독서', { count: 0 }),
  ];
  for (const draft of drafts) {
    const back = list(stored, draft);
    assert.deepEqual(back.changes, { values: {}, count: 1 });
    assert.equal(row(back, '독서').level, 'rest');
  }
});

test("WeeklyPlanListChangesTests.wakingAnOnHoldProject: waking a 보류 project stores its level, a task picked under it stores the same level, and 기본으로 clears the project's value", () => {
  const tasks = [w('발표 준비', { of: '동아리', due: day(12) }), w('회의록', { of: '동아리', order: 1 })];
  const d = world({ projects: [p('동아리', { status: 'hold' })], tasks });
  let draft = edit(list(d), {}, 'level', '동아리', { level: 'maintain' });

  // The due task joins with the project and stores nothing of its own.
  assert.deepEqual(list(d, draft).changes.values, { projects: { 동아리: { level: 'maintain' } } });

  draft = edit(list(d, draft), draft, 'level', '회의록', { level: 'maintain' });
  const picked = list(d, draft);

  assert.deepEqual(picked.changes.values, { projects: { 동아리: { level: 'maintain' } }, tasks: { 회의록: { level: 'maintain' } } });
  assert.equal(row(picked, '회의록').level, 'maintain');

  const stored = world({ projects: [p('동아리', { status: 'hold' })], tasks, values: { projects: { 동아리: { level: 'maintain' } } } });
  const back = list(stored, edit(list(stored), {}, 'reset', '동아리'));

  assert.deepEqual(back.changes, { values: {}, count: 1 });
  // Its tasks rest with it at once.
  assert.equal(row(back, '발표 준비').level, 'rest');
  assert.equal(row(back, '회의록').canChange, false);
});

test('A draft value for a row no longer in the list changes nothing', () => {
  const d = world({ routines: [r('운동')], tasks: [w('보고서', { status: 'done' })] });

  const l = list(d, { 'routine:없는 루틴': { level: 'focus', count: 2, minimum: null }, 'task:보고서': { level: 'focus', remaining: null } });

  assert.equal(l.changes, null);
  assert.equal(row(l, '보고서'), undefined);
});

// ---- WeeklyPlanListLevelGroupTests

test('WeeklyPlanListLevelGroupTests.groupsRunInLevelOrder: the groups run 반드시, 집중, 유지, 여유, then 쉼, and a level with nothing in it has no group', () => {
  const d = world({
    routines: [r('영어 공부', { level: 'focus', weeklyTarget: 4, order: 0 }), r('운동', { order: 1 }),
      r('독서', { weeklyTarget: 2, order: 2 }), r('명상', { level: 'rest', order: 3 })],
    tasks: [w('보고서', { minutes: 120, due: day(12) })],
  });
  const read = list(d);

  assert.deepEqual(read.levelGroups.map((g) => g.level), ['focus', 'maintain', 'rest']);

  let draft = edit(read, {}, 'level', '보고서', { level: 'required' });
  draft = edit(read, draft, 'level', '독서', { level: 'optional' });
  const groups = list(d, draft).levelGroups;

  assert.deepEqual(groups.map((g) => g.level), ['required', 'focus', 'maintain', 'optional', 'rest']);
  assert.deepEqual(groups.map(entries), [['보고서'], ['영어 공부'], ['운동'], ['독서'], ['명상']]);
});

test("WeeklyPlanListLevelGroupTests.entriesKeepTheListsOrderInALevel: in a level, routines come first, then projects, then tasks of their own, each in the list's order", () => {
  const l = list(world({
    routines: [r('운동', { order: 0 }), r('영어 공부', { level: 'focus', weeklyTarget: 4, order: 1 }), r('독서', { weeklyTarget: 2, order: 2 })],
    projects: [p('졸업 논문', { order: 1 }), p('캡스톤', { order: 0 })],
    tasks: [w('보고서', { minutes: 120, due: day(12), order: 0 }), w('서류', { minutes: 30, due: day(11), order: 1 })],
  }));

  const maintain = l.levelGroups.find((g) => g.level === 'maintain');
  assert.deepEqual(entries(maintain), ['운동', '독서', '캡스톤', '졸업 논문', '서류', '보고서']);
  assert.deepEqual(maintain.entries.map((e) => e.kind), ['routine', 'routine', 'project', 'project', 'task', 'task']);
  assert.deepEqual(maintain.otherTasks, []);
});

test('WeeklyPlanListLevelGroupTests.restHoldsWhatPlanningLeavesOut: 쉼 holds the routines and tasks at 쉼 and the 보류 projects with their tasks, and folds the tasks of their own with no deadline', () => {
  const l = list(world({
    routines: [r('운동', { order: 0 }), r('명상', { level: 'rest', order: 1 }),
      r('밴드 연습', { level: 'focus', weeklyTarget: 1, order: 2, project: '동아리' })],
    projects: [p('캡스톤'), p('동아리', { status: 'hold' })],
    tasks: [
      w('발표', { of: '캡스톤', due: day(31) }),
      w('발표 준비', { of: '동아리', due: day(12) }),
      w('보고서', { minutes: 120, due: day(12), order: 0 }),
      w('서류', { minutes: 30, due: day(31), order: 1 }),
      w('신청서', { minutes: 30, due: day(7), order: 2 }),
      w('정리', { minutes: 45, order: 3 }),
    ],
  }));

  const groups = l.levelGroups;
  assert.deepEqual(groups.map((g) => g.level), ['maintain', 'rest']);
  const rest = groups.at(-1);
  assert.deepEqual(entries(rest), ['명상', '밴드 연습', '동아리', '신청서', '서류']);
  assert.deepEqual(titles(rest.otherTasks), ['정리']);
  assert.equal(rest.count, 6);
  // A 보류 project brings its tasks along; a task at 쉼 in a project of the week stays under it.
  const club = rest.entries.find((e) => e.row.title === '동아리');
  assert.equal(club.kind, 'project');
  assert.deepEqual(titles(club.section.tasks), ['발표 준비']);
  assert.deepEqual(entries(groups[0]), ['운동', '캡스톤', '보고서']);
});

test("WeeklyPlanListLevelGroupTests.aProjectKeepsItsTasks: a project sits in its level's group with every task under it, whatever each task's own level", () => {
  const l = list(world({
    projects: [p('캡스톤')],
    tasks: [
      w('보고서', { of: '캡스톤', minutes: 120, due: day(12), order: 0 }),
      w('설문', { of: '캡스톤', order: 1, placedAt: at(11, 14) }),
      w('발표', { of: '캡스톤', due: day(31), order: 2 }),
      w('참고 문헌', { of: '캡스톤', order: 3 }),
    ],
  }));

  assert.deepEqual(l.levelGroups.map((g) => g.level), ['maintain']);
  assert.equal(l.levelGroups[0].entries.length, 1);
  const { kind, section } = l.levelGroups[0].entries[0];
  assert.equal(kind, 'project');
  assert.equal(section.project.title, '캡스톤');
  assert.deepEqual(titles(section.tasks), ['보고서', '설문', '발표']);
  assert.deepEqual(section.tasks.map((x) => x.level), ['maintain', 'rest', 'rest']);
  assert.deepEqual(titles(section.otherTasks), ['참고 문헌']);
});

test('WeeklyPlanListLevelGroupTests.aRowMovesWithTheDraft: a row is in its new group as soon as the draft changes its level: into 쉼, out of 쉼, and out of 다른 할 일', () => {
  const d = world({
    routines: [r('영어 공부', { level: 'focus', weeklyTarget: 4, order: 0 }), r('운동', { order: 1 }), r('명상', { level: 'rest', order: 2 })],
    projects: [p('캡스톤')],
    tasks: [w('보고서', { of: '캡스톤', minutes: 120, due: day(12) }), w('정리', { minutes: 45 })],
  });
  const read = list(d);
  assert.deepEqual(read.levelGroups.map(entries), [['영어 공부'], ['운동', '캡스톤'], ['명상']]);
  assert.deepEqual(titles(read.levelGroups.at(-1).otherTasks), ['정리']);

  let draft = edit(read, {}, 'level', '운동', { level: 'focus' });
  draft = edit(read, draft, 'level', '캡스톤', { level: 'rest' });
  draft = edit(read, draft, 'level', '명상', { level: 'maintain' });
  draft = edit(read, draft, 'level', '정리', { level: 'optional' });
  const groups = list(d, draft).levelGroups;

  assert.deepEqual(groups.map((g) => g.level), ['focus', 'maintain', 'optional', 'rest']);
  assert.deepEqual(groups.map(entries), [['영어 공부', '운동'], ['명상'], ['정리'], ['캡스톤']]);
  assert.deepEqual(groups.at(-1).otherTasks, []);
  const capstone = groups.at(-1).entries[0];
  assert.equal(capstone.kind, 'project');
  assert.deepEqual(titles(capstone.section.tasks), ['보고서']);
  assert.equal(capstone.section.tasks[0].level, 'rest');
});

test("WeeklyPlanListLevelGroupTests.placedTasksOfTheirOwnAreApartFromRest: a task of its own already placed later this week is in 잡힌 할 일, not in 쉼 or its count; a project's stays under its project", () => {
  const l = list(world({
    routines: [r('명상', { level: 'rest' })],
    projects: [p('캡스톤')],
    tasks: [
      w('설문', { of: '캡스톤', placedAt: at(11, 14) }),
      w('장보기', { minutes: 30, order: 0, placedAt: at(12, 10) }),
      w('세탁', { minutes: 30, order: 1, placedAt: at(11, 14) }),
      w('서류', { minutes: 30, due: day(11), order: 2 }),
      // Its pieces hold an hour of two, so it stays in its level.
      w('보고서', { minutes: 120, due: day(12), order: 3, placedAt: at(11, 14), placedMinutes: 60 }),
      w('정리', { minutes: 45, order: 4 }),
    ],
  }));

  assert.deepEqual(titles(l.placedTasks), ['세탁', '장보기']);
  const groups = l.levelGroups;
  assert.deepEqual(groups.map((g) => g.level), ['maintain', 'rest']);
  const rest = groups.at(-1);
  assert.deepEqual(entries(rest), ['명상']);
  assert.deepEqual(titles(rest.otherTasks), ['정리']);
  assert.equal(rest.count, 2);
  assert.deepEqual(entries(groups[0]), ['캡스톤', '서류', '보고서']);
  assert.deepEqual(titles(groups[0].entries[0].section.tasks), ['설문']);
  // What planning still places of 보고서: the rest its pieces leave (TaskPiecesJourneyTests).
  assert.equal(row(l, '보고서').amount, 60);
  assert.equal(row(l, '보고서').placedStart, null);
  assert.equal(row(l, '보고서').placedMinutes, 60);
});

// ---- WeeklyPlanListStoreTests: the read

test('WeeklyPlanListStoreTests.finishedAndArchivedItemsAreOut: 완료 and archived items are not in the list, nor a task on hold', () => {
  const l = list(world({
    routines: [r('옛 루틴', { archived: true })],
    projects: [p('졸업', { status: 'done' }), p('옛 프로젝트', { archived: true }), p('캡스톤', { status: 'focus' })],
    tasks: [w('졸업 사진', { of: '졸업', minutes: 30 }), w('옛 할 일', { of: '옛 프로젝트', minutes: 30 }),
      w('끝난 일', { of: '캡스톤', minutes: 30, status: 'done' }), w('미룬 일', { of: '캡스톤', minutes: 30, status: 'hold' }),
      w('남은 일', { of: '캡스톤', minutes: 30 })],
  }));

  assert.deepEqual(new Set(titles(l.rows)), new Set(['캡스톤', '남은 일']));
});

test('WeeklyPlanListStoreTests.recordsAndBegun: 기록 counts every record, and begun is read as planning reads it', () => {
  const l = list(world({
    projects: [p('캡스톤')],
    tasks: [w('보고서', { of: '캡스톤', minutes: 180 }), w('설문', { of: '캡스톤', minutes: 120 }),
      w('발표', { of: '캡스톤', begun: true }), w('코드 정리', { of: '캡스톤', placedAt: at(12, 9) })],
    records: [
      // 보고서: last Thursday's hour was done, and this Wednesday 30 of an hour.
      entry('old-rep', { item: '캡스톤', taskId: '보고서', date: '2026-12-03', from: '10:00', to: '11:00', status: 'done' }),
      entry('wed-rep', { item: '캡스톤', taskId: '보고서', date: '2026-12-09', from: '10:00', to: '11:00', status: 'partial', minutes: 30 }),
      // 설문: 40 minutes last Thursday only, and a block of this week not done.
      entry('old-sur', { item: '캡스톤', taskId: '설문', date: '2026-12-03', from: '14:00', to: '15:00', status: 'partial', minutes: 40 }),
      entry('tue-sur', { item: '캡스톤', taskId: '설문', date: '2026-12-08', from: '14:00', to: '15:00', status: 'missed' }),
    ],
  }));

  assert.equal(row(l, '보고서').recorded, 90);
  assert.equal(row(l, '보고서').isBegun, true);
  assert.equal(row(l, '설문').recorded, 40);
  // An 일부 of last week alone makes a task begun, in planning as in the list.
  assert.equal(row(l, '설문').isBegun, true);
  assert.equal(row(l, '발표').isBegun, true);
  assert.equal(row(l, '발표').recorded, 0);
  assert.equal(row(l, '코드 정리').placedStart, '2026-12-12T09:00');
  assert.equal(row(l, '보고서').placedStart, null);
});

test("WeeklyPlanListStoreTests.theListAgreesWithPlanning: the list's levels are planning's, and the 남은 시간 it stores is what planning reads", () => {
  const items = {
    routines: [r('운동', { level: 'focus', weeklyTarget: 2 }), r('독서', { weeklyTarget: 1, minutes: 30, order: 1 }),
      r('그림', { level: 'rest', weeklyTarget: 1, order: 2 })],
    projects: [p('캡스톤'), p('동아리', { status: 'hold' })],
    tasks: [
      w('보고서', { of: '캡스톤', due: day(12) }),
      w('발표', { of: '캡스톤', due: day(31), order: 1 }),
      w('자료 정리', { of: '캡스톤', minutes: 120, recorded: 30, order: 2 }),
      w('발표 준비', { of: '동아리', due: day(12) }),
      w('신청서', { minutes: 30, due: day(7) }),
      w('장보기', { minutes: 30, due: day(11), order: 1 }),
    ],
  };
  const d = world(items);
  const l = list(d);

  agree(l, d, {});
  assert.deepEqual(new Set(titles(l.rows.filter((x) => x.level !== 'rest'))),
    new Set(['운동', '독서', '캡스톤', '보고서', '자료 정리', '장보기']));
  assert.equal(row(l, '자료 정리').amount, 90);

  const values = l.changes.values;
  const stored = world({ ...items, values });
  const ctx = agree(list(stored), stored, values);
  assert.equal(ctx.levels.tasks.get('자료 정리').remaining, 90);
});

test("WeeklyPlanListStoreTests.theListAgreesWithPlanningWhenWoken: the list's levels are planning's for items woken this week", () => {
  const routines = [r('운동', { weeklyTarget: 1 }), r('독서', { level: 'rest', minutes: 30, weeklyTarget: 3, order: 1 }),
    r('밴드 연습', { weeklyTarget: 1, project: '동아리', order: 2 })];
  const projects = [p('동아리', { status: 'hold' })];
  const tasks = [w('발표 준비', { of: '동아리', due: day(12) }), w('회의록', { of: '동아리', minutes: 30, order: 1 })];
  const d = world({ routines, projects, tasks });
  let draft = edit(list(d), {}, 'level', '독서', { level: 'focus' });
  draft = edit(list(d, draft), draft, 'count', '독서', { count: 2 });
  draft = edit(list(d, draft), draft, 'level', '동아리', { level: 'maintain' });
  draft = edit(list(d, draft), draft, 'level', '밴드 연습', { level: 'maintain' });
  const values = list(d, draft).changes.values;

  const stored = world({ routines, projects, tasks, values });
  const l = list(stored);

  const ctx = agree(l, stored, values);
  const planned = new Set();
  for (const [kind, levels] of [['routine', ctx.levels.routines], ['project', ctx.levels.projects], ['task', ctx.levels.tasks]]) {
    for (const [ref, v] of levels) if (v.level !== 'rest') planned.add(`${kind}:${ref}`);
  }
  assert.deepEqual(planned, new Set(l.rows.filter((x) => x.level !== 'rest').map((x) => x.id)));
  assert.equal(row(l, '독서').level, 'focus');
  assert.equal(row(l, '독서').amount, 2);
  assert.equal(row(l, '밴드 연습').level, 'maintain');
  assert.equal(row(l, '발표 준비').level, 'maintain');
  assert.equal(row(l, '회의록').level, 'rest');
});

// ---- PlanningCommandCoordinator's list setters (PlanningCommandWeeklyListTests)

test('PlanningCommandWeeklyListTests.aChangeMarksTheList: a level set in the list shows at once and reads 이번 주만', () => {
  const d = world({ routines: [r('운동')] });
  const read = list(d);
  assert.equal(row(read, '운동').level, 'maintain');

  const changed = list(d, edit(read, {}, 'level', '운동', { level: 'focus' }));

  assert.equal(row(changed, '운동').level, 'focus');
  assert.equal(row(changed, '운동').isThisWeekOnly, true);
});

test("PlanningCommandWeeklyListTests.aPickFollowsTheProject: picking a project's task gives it the project's level, and the pick follows the project", () => {
  const d = world({ projects: [p('캡스톤')], tasks: [w('발표', { of: '캡스톤', due: day(31) }), w('보고서', { of: '캡스톤', due: day(12) })] });
  let l = list(d);
  assert.equal(row(l, '발표').level, 'rest');

  let draft = edit(l, {}, 'picked', '발표', { picked: true });
  l = list(d, draft);
  assert.equal(row(l, '발표').level, 'maintain');

  draft = edit(l, draft, 'level', '캡스톤', { level: 'focus' });
  l = list(d, draft);
  assert.equal(row(l, '발표').level, 'focus');
  // 보고서 joined by itself (due Saturday) and follows the project without a value of its own.
  assert.equal(row(l, '보고서').level, 'focus');
  assert.deepEqual(l.changes.values, { projects: { 캡스톤: { level: 'focus' } }, tasks: { 발표: { level: 'focus' } } });

  draft = edit(l, draft, 'picked', '발표', { picked: false });
  l = list(d, draft);
  assert.equal(row(l, '발표').level, 'rest');
  assert.deepEqual(l.changes.values, { projects: { 캡스톤: { level: 'focus' } } });
});

test('PlanningCommandCoordinator.pickLevel: a task of its own is picked at its default, or 유지; one of a project at 쉼 at 유지', () => {
  const d = world({
    projects: [p('캡스톤', { status: 'focus' })],
    tasks: [w('정리', { minutes: 45 }), w('발표', { of: '캡스톤', due: day(31) })],
    values: { projects: { 캡스톤: { level: 'rest' } } },
  });
  const l = list(d);
  // Under a project at 쉼 nothing can be picked.
  assert.deepEqual(edit(l, {}, 'picked', '발표', { picked: true }), {});
  assert.deepEqual(edit(l, {}, 'picked', '정리', { picked: true }), { 'task:정리': { level: 'maintain', remaining: null } });
  // Woken again, a project's task is picked at its level.
  const woken = list(d, edit(l, {}, 'level', '캡스톤', { level: 'focus' }));
  assert.equal(edit(woken, {}, 'picked', '발표', { picked: true })['task:발표'].level, 'focus');
});

test("PlanningCommandCoordinator.setRemaining and resetToDefault: a begun task's 남은 시간 is this week's; 기본으로 keeps it", () => {
  const d = world({ projects: [p('캡스톤')], tasks: [w('보고서', { of: '캡스톤', minutes: 180, begun: true, recorded: 60 }), w('발표', { of: '캡스톤', due: day(31) })] });
  const l = list(d);
  assert.deepEqual(row(l, '보고서').week, { level: 'maintain', remaining: 120 });
  // A task not begun has no 남은 시간 to set.
  assert.deepEqual(edit(l, {}, 'remaining', '발표', { minutes: 30 }), {});

  let draft = edit(l, {}, 'remaining', '보고서', { minutes: 150 });
  draft = edit(l, draft, 'level', '보고서', { level: 'focus' });
  assert.deepEqual(list(d, draft).changes.values, { tasks: { 보고서: { level: 'focus', remaining: 150, setAt: NOW.toISOString() } } });

  draft = edit(list(d, draft), draft, 'reset', '보고서');
  assert.deepEqual(draft['task:보고서'], { level: 'maintain', remaining: 150 });
  assert.deepEqual(list(d, draft).changes.values, { tasks: { 보고서: { remaining: 150, setAt: NOW.toISOString() } } });

  // Empty, the field leaves the task out and names it: no value of its own.
  const emptied = list(d, edit(l, {}, 'remaining', '보고서', { minutes: null }));
  assert.equal(emptied.changes, null);
  assert.equal(row(emptied, '보고서').amount, null);
});

test('PlanningCommandCoordinator.setCount and setMinimum: 0 to 7, and a 최소 of 0 is none', () => {
  const d = world({ routines: [r('운동', { level: 'focus', minimumCount: 2 })] });
  const l = list(d);
  assert.deepEqual(edit(l, {}, 'count', '운동', { count: 8 }), {});
  assert.deepEqual(edit(l, {}, 'count', '운동', { count: -1 }), {});
  assert.deepEqual(edit(l, {}, 'minimum', '운동', { minimum: 0 }), { 'routine:운동': { level: 'focus', count: 3, minimum: null } });
  const zero = list(d, edit(l, {}, 'count', '운동', { count: 0 }));
  assert.equal(row(zero, '운동').level, 'rest');
  assert.equal(row(zero, '운동').amount, 0);
  assert.deepEqual(zero.changes.values, { routines: { 운동: { count: 0 } } });
});

// ---- Iru fills the list (PlanningCommandCoordinator.fillList)

const say = (kind, key, strength, role, target = null) => ({ source: { kind, key }, policy: { strength, role, target } });
const times = (desired, minimum = null) => ({ unit: 'occurrences', desired, minimum });

test('PlanningCommandWeeklyListTests.iruFillsTheList: Iru\'s "운동 이번 주 4번" sets the row to 4', () => {
  const d = world({ routines: [r('운동')] });

  const filled = fillFromIru(list(d), {}, [say('routine', '운동', 'intended', 'maintain', times(4))]);

  assert.equal(filled.changed, true);
  assert.equal(filled.first, 'routine:운동');
  const x = row(list(d, filled.draft), '운동');
  assert.equal(x.amount, 4);
  assert.equal(x.level, 'maintain');
  assert.equal(x.isThisWeekOnly, true);
});

test('PlanningCommandCoordinator.fillList: a level word sets the level; with none a row at 쉼 comes back at its pick level; a routine takes the count and 최소; hours are dropped', () => {
  const d = world({
    routines: [r('운동'), r('독서', { level: 'rest', weeklyTarget: 2, order: 1 })],
    projects: [p('캡스톤')],
    tasks: [w('발표', { of: '캡스톤', due: day(31) }), w('설문', { of: '캡스톤', placedAt: at(11, 14) })],
    values: { tasks: { 발표: { level: 'maintain' } } },
  });
  const l = list(d);

  const filled = fillFromIru(l, {}, [
    say('task', '설문', 'required', 'focus'),
    say('routine', '독서', 'intended', 'maintain', times(3, 1)),
    say('routine', '운동', 'required', 'focus', times(5, 2)),
    say('project', '캡스톤', 'intended', 'focus', { unit: 'minutes', desired: 300, minimum: null }),
  ]);

  // 설문 is placed, so it cannot change; 독서 is the first row the text changed.
  assert.equal(filled.first, 'routine:독서');
  assert.deepEqual(filled.draft, {
    'routine:독서': { level: 'maintain', count: 3, minimum: 1 },
    'routine:운동': { level: 'required', count: 5, minimum: 2 },
    'project:캡스톤': { level: 'focus' },
  });
  // Iru's text sets the project alone: a task picked under it keeps its own level.
  const after = list(d, filled.draft);
  assert.equal(row(after, '발표').level, 'maintain');
  assert.equal(row(after, '운동').minimum, null);

  // A text that changes nothing adds nothing.
  const same = fillFromIru(after, filled.draft, [say('routine', '운동', 'required', 'focus', times(5, 2)), say('routine', '없는 루틴', 'required', 'focus')]);
  assert.equal(same.changed, false);
  assert.equal(same.first, null);
  assert.equal(same.draft, filled.draft);
});

// ---- RemainingTimeJourneyTests

test('RemainingTimeJourneyTests.anEarlierPartialRecordIsBegun: a task whose only 일부 record is from last week is begun, and the list fills in its 남은 시간', () => {
  const l = list(world({
    projects: [p('캡스톤')],
    tasks: [w('보고서', { of: '캡스톤', minutes: 180, due: day(12) })],
    records: [entry('old', { item: '캡스톤', taskId: '보고서', date: '2026-12-03', from: '10:00', to: '11:00', status: 'partial', minutes: 60 })],
  }));

  const x = row(l, '보고서');
  assert.equal(x.isBegun, true);
  assert.equal(x.recorded, 60);
  assert.equal(x.week.remaining, 120);
  assert.equal(x.level, 'maintain');
});

test('RemainingTimeJourneyTests: 남은 시간 2시간 confirmed Monday less a 1-hour piece done Tuesday shows 1시간; a record made before it takes nothing off; setting the first figure again starts the count again', () => {
  const setAt = '2026-12-07T03:00:00.000Z';
  const values = { tasks: { 보고서: { remaining: 120, setAt } } };
  const tuesday = (made) => entry(`tue-${made}`, { item: '캡스톤', taskId: '보고서', date: '2026-12-08', from: '10:00', to: '11:00', status: 'done', made });
  const of = (records) => world({ projects: [p('캡스톤')], tasks: [w('보고서', { of: '캡스톤', minutes: 180, begun: true })], values, records });

  const after = list(of([tuesday('2026-12-08T02:00:00.000Z')]));
  assert.equal(row(after, '보고서').week.remaining, 60);
  assert.equal(row(after, '보고서').amount, 60);
  assert.equal(after.changes, null);

  const before = list(of([tuesday('2026-12-06T02:00:00.000Z')]));
  assert.equal(row(before, '보고서').week.remaining, 120);

  const again = list(of([tuesday('2026-12-08T02:00:00.000Z')]), edit(after, {}, 'remaining', '보고서', { minutes: 120 }));
  assert.deepEqual(again.changes, { values: { tasks: { 보고서: { remaining: 120, setAt: NOW.toISOString() } } }, count: 1 });
  assert.equal(row(again, '보고서').week.remaining, 120);
  // Set to the same figure with nothing recorded since, it stays as stored.
  const kept = list(of([]), edit(list(of([])), {}, 'remaining', '보고서', { minutes: 120 }));
  assert.equal(kept.changes, null);
});

// ---- WeeklyPlanListView's words

test('PlanningLevel and WeeklyPlanListView.word: five levels, 반드시 first; a project says 보류 where a routine and a task say 쉼', () => {
  assert.deepEqual(LEVELS, ['required', 'focus', 'maintain', 'optional', 'rest']);
  assert.deepEqual(LEVEL_WORDS, { required: '반드시', focus: '집중', maintain: '유지', optional: '여유', rest: '쉼' });
  assert.equal(levelWord('rest', 'project'), '보류');
  assert.equal(levelWord('rest', 'routine'), '쉼');
  assert.equal(levelWord('rest', 'task'), '쉼');
  assert.equal(levelWord('optional', 'project'), '여유');
});

test('WeeklyPlanListView.durationText, weekSoFar, partlyPlacedText, begunText', () => {
  assert.equal(durationText(45), '45분');
  assert.equal(durationText(120), '2시간');
  assert.equal(durationText(90), '1시간 30분');
  assert.equal(weekSoFar(0, 0), null);
  assert.equal(weekSoFar(1, 0), '1회 했어요');
  assert.equal(weekSoFar(0, 2), '2회 잡혀 있어요');
  assert.equal(weekSoFar(1, 1), '1회 했고 1회 잡혀 있어요');
  assert.equal(partlyPlacedText(90), '1시간 30분 잡혀 있어요');
  assert.equal(begunText({ recorded: 60 }), '1시간 했어요');
  assert.equal(begunText({ recorded: 0 }), '진행 중');
});

test("WeeklyPlanListView.deadlineText and ReflectDateText.dateTime: 오늘까지 on the day the list was read, else the day, with its year when it is not the week's", () => {
  const l = list(world({}));
  assert.equal(deadlineText(l, '2026-12-10'), '오늘까지');
  assert.equal(deadlineText(l, '2026-12-12'), '12월 12일까지');
  assert.equal(deadlineText(l, '2027-01-05'), '2027년 1월 5일까지');
  assert.equal(dateTimeText(l, '2026-12-11T14:00'), '12월 11일 14:00');
  assert.equal(dateTimeText(l, '2027-01-04T09:30'), '2027년 1월 4일 09:30');
});

test("WeeklyPlanListView.captionLines: one short fact per line, and a project's task does not repeat its project's deadline", () => {
  const l = list(world({
    routines: [r('운동'), r('밴드 연습', { project: '동아리', order: 1 })],
    projects: [p('캡스톤', { due: day(18) }), p('동아리', { status: 'hold' })],
    plans: [planOf('ex-sat', '운동', at(12, 9), at(12, 10))],
    records: [record(planOf('ex-tue', '운동', at(8, 9), at(8, 10)), 'done', null)],
    tasks: [
      w('보고서', { of: '캡스톤', minutes: 120, due: day(12), begun: true, recorded: 30 }),
      w('발표', { of: '캡스톤', due: day(18) }),
      w('참고 문헌', { of: '캡스톤' }),
      w('설문', { of: '캡스톤', placedAt: at(11, 14) }),
      w('신청서', { minutes: 30, due: day(7) }),
      w('장보기', { minutes: 30, due: day(10), placedAt: at(10, 18), placedMinutes: 15 }),
      w('정리', { minutes: 45, begun: true }),
    ],
  }));
  const capstone = row(l, '캡스톤');
  const lines = (title, project = null) => captionLines(l, row(l, title), project);

  assert.deepEqual(lines('운동'), ['1회 했고 1회 잡혀 있어요']);
  assert.deepEqual(lines('밴드 연습'), ['프로젝트 보류']);
  assert.deepEqual(lines('캡스톤'), ['12월 18일까지']);
  assert.deepEqual(lines('보고서', capstone), ['12월 12일까지', '30분 했어요']);
  assert.deepEqual(lines('발표', capstone), []);
  assert.deepEqual(lines('참고 문헌', capstone), []);
  assert.deepEqual(lines('설문', capstone), ['12월 11일 14:00']);
  assert.deepEqual(lines('신청서'), ['마감 지남']);
  assert.deepEqual(lines('장보기'), ['오늘까지', '15분 잡혀 있어요']);
  assert.deepEqual(lines('정리'), ['진행 중']);
});

test("WeeklyPlanListView's amounts: 주 N회, 고른 할 일, 예상, and 남은 시간, the word alone when it has no value", () => {
  const l = list(world({
    routines: [r('운동')],
    projects: [p('캡스톤'), p('동아리', { order: 1 })],
    tasks: [w('보고서', { of: '캡스톤', minutes: 120, due: day(12) }), w('정리', { minutes: null }),
      w('자료', { minutes: 180, begun: true, recorded: 60 }), w('발표 자료', { minutes: 180, begun: true })],
  }));

  assert.deepEqual(trailingAmount(row(l, '운동')), { label: '주', value: '3회' });
  assert.deepEqual(trailingAmount(row(l, '캡스톤')), { label: '고른 할 일', value: '2시간' });
  assert.equal(trailingAmount(row(l, '동아리')), null);
  assert.deepEqual(trailingAmount(row(l, '보고서')), { label: '예상', value: '2시간', minutes: 120 });
  assert.deepEqual(trailingAmount(row(l, '정리')), { label: '예상 없음', value: null, minutes: null });
  assert.deepEqual(trailingAmount(row(l, '자료')), { label: '남은 시간', value: '2시간', minutes: 120 });
  assert.deepEqual(trailingAmount(row(l, '발표 자료')), { label: '남은 시간 없음', value: null, minutes: null });
});
