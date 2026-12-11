// 관리's rules: list order and words, what a change writes, and what it refuses (web/app/manage/logic.js), checked by
// applying each patch the way the store does.
import test from 'node:test';
import assert from 'node:assert/strict';
import { emptyData, recordId } from '../core/model.js';
import { applyPatch } from '../core/patch.js';
import * as L from '../app/manage/logic.js';

const AT = '2026-12-06T01:00:00.000Z';
const TODAY = '2026-12-06';

function cat(key, extra = {}) {
  return { key, name: key, color: null, parent: null, archived: false, order: 0, createdAt: AT, ...extra };
}
function project(key, extra = {}) {
  return { key, title: key, notes: '', category: 'study', status: 'maintain', due: null, availability: { kind: 'usualSlots' }, archived: false, order: 0, createdAt: AT, ...extra };
}
function task(id, extra = {}) {
  return { id, title: id, notes: '', project: null, category: 'study', status: 'todo', critical: false, estimate: null, due: null, doneAt: null, order: 0, createdAt: AT, ...extra };
}
function routine(key, extra = {}) {
  return { key, title: key, notes: '', category: 'study', project: null, level: 'maintain', minutes: 30, weeklyTarget: 3, minimumCount: null, availability: { kind: 'usualSlots' }, archived: false, order: 0, createdAt: AT, ...extra };
}
function life(id, extra = {}) {
  return { id, title: id, days: [0, 1, 2, 3, 4], start: 540, end: 600, need: null, from: null, to: null, travelBefore: 0, travelAfter: 0, category: null, project: null, ...extra };
}
function data(parts) {
  return { ...emptyData(), ...parts };
}

test('projects open on 집중 and 유지 by nearest deadline, then the rest 집중 first; 보류, 완료, and archived apart', () => {
  const d = data({ projects: [
    project('late', { status: 'focus', due: '2026-12-20', order: 0 }),
    project('soon', { status: 'maintain', due: '2026-12-10', order: 1 }),
    project('keep', { status: 'maintain', order: 0 }),
    project('push', { status: 'focus', order: 5 }),
    project('rest', { status: 'hold' }),
    project('over', { status: 'done' }),
    project('boxed', { status: 'focus', archived: true }),
  ] });
  const list = L.projectList(d);
  assert.deepEqual(list.active.map((p) => p.key), ['soon', 'late', 'push', 'keep']);
  assert.deepEqual(list.hold.map((p) => p.key), ['rest']);
  assert.deepEqual(list.done.map((p) => p.key), ['over']);
});

test('a deadline counts whole days, says 오늘까지 on the day, and is not counted for a project on hold', () => {
  assert.deepEqual(L.deadlineText('2026-12-06', TODAY), { date: '오늘까지', left: null });
  assert.deepEqual(L.deadlineText('2026-12-30', TODAY), { date: '12월 30일까지', left: '24일 남음' });
  assert.deepEqual(L.deadlineText('2026-12-01', TODAY), { date: '12월 1일까지', left: '5일 지남' });
  assert.deepEqual(L.deadlineText('2027-02-26', TODAY).date, '2027년 2월 26일까지');
  assert.deepEqual(L.deadlineText('2026-12-30', TODAY, false), { date: '12월 30일까지', left: null });
  assert.equal(L.dueText('2026-12-15T14:00', TODAY), '12월 15일 14:00');
});

// C30, C31 (2026-12-10): iOS's counts and words, 0개 included; a finished project not archived still holds a 카테고리.
test('a category in use cannot be archived; archived items and a task on hold do not hold it', () => {
  const busy = data({ categories: [cat('study')], projects: [project('p')], routines: [routine('r')] });
  assert.match(L.archiveRefusal(busy, 'study'), /세부 카테고리 0개, 프로젝트 1개, 루틴 1개, 할 일 0개가 남아 있어요/);
  const quiet = data({ categories: [cat('study')], projects: [project('p', { status: 'done', archived: true })], tasks: [task('t', { status: 'hold' })], routines: [routine('r', { archived: true })] });
  assert.equal(L.archiveRefusal(quiet, 'study'), null);
  const withSub = data({ categories: [cat('study'), cat('exam', { parent: 'study' })] });
  assert.match(L.archiveRefusal(withSub, 'study'), /세부 카테고리 1개/);
  const subInUse = data({ categories: [cat('study'), cat('exam', { parent: 'study' })], tasks: [task('t', { category: 'exam' })] });
  assert.match(L.archiveRefusal(subInUse, 'exam'), /이 세부 카테고리를 쓰는 프로젝트 0개, 할 일 1개, 루틴 0개가 있어요/);
});

test('deleting a category moves what names it to the kept one, and its 세부 카테고리 stay as categories with what they hold', () => {
  const d = data({
    categories: [cat('study', { archived: true, color: '#FF9F0A', icon: 'book' }), cat('exam', { parent: 'study', archived: true, order: 1 }),
      cat('quiz', { parent: 'study', archived: true }), cat('work', { order: 3 })],
    projects: [project('p', { category: 'exam', status: 'done' })],
    tasks: [task('in-p', { project: 'p', category: null }), task('alone', { category: 'study', status: 'done' })],
    routines: [routine('r', { category: 'study', archived: true })],
    life: [life('l', { category: 'study' })],
    events: [{ id: 'e', title: 'e', start: '2026-12-07T10:00', end: '2026-12-07T11:00', category: 'exam', project: null, location: '', notes: '' }],
    memos: [{ id: 'm', title: 'm', start: TODAY, end: TODAY, category: 'study' }],
    records: [{ id: 'rec:block:x', category: 'exam' }, { id: 'rec:block:z', category: 'study' }],
  });
  const impact = L.deleteImpact(d, 'study');
  assert.equal(impact.movable, 2, 'only the projects, routines, and tasks that name the category itself move (C38)');
  assert.deepEqual(impact.subs.map((c) => c.key), ['quiz', 'exam']);
  assert.deepEqual(impact.targets.map((c) => c.key), ['work']);
  assert.throws(() => L.deletePatch(d, 'study', null));
  const after = applyPatch(d, L.deletePatch(d, 'study', 'work'));
  // Decided 2026-12-09: a 세부 카테고리 is not deleted with its category; it stays in 보관함 as a category of its own,
  // in the deleted one's color and icon, after the others in its own order.
  assert.deepEqual(L.topCategories(after, true).map((c) => [c.key, c.color, c.icon]), [['quiz', '#FF9F0A', 'book'], ['exam', '#FF9F0A', 'book']]);
  const allOpen = { ...after, categories: after.categories.map((c) => ({ ...c, archived: false })) };
  assert.deepEqual(L.topCategories(allOpen).map((c) => c.key), ['work', 'quiz', 'exam']);
  assert.equal(after.projects[0].category, 'exam', 'what a 세부 카테고리 held stays with it');
  assert.equal(after.events[0].category, 'exam');
  assert.deepEqual(after.records.map((r) => r.category).sort(), ['exam', 'work']);
  for (const list of [after.routines, after.life]) assert.equal(list[0].category, 'work');
  assert.equal(after.memos[0].category, null, 'a 메모 lets the category go, as iOS lets an all-day 일정 go (C38)');
  assert.equal(after.tasks.find((t) => t.id === 'alone').category, 'work');
  assert.equal(after.tasks.find((t) => t.id === 'in-p').category, null, "a project's task follows its project");
  const historyOnly = data({ categories: [cat('old', { archived: true })], records: [{ id: 'rec:block:y', category: 'old' }] });
  assert.equal(L.deleteImpact(historyOnly, 'old').movable, 0, 'a record alone asks for no kept category');
  assert.equal(applyPatch(historyOnly, L.deletePatch(historyOnly, 'old', null)).records[0].category, null);
});

test('deleting a 세부 카테고리 leaves what used it in the parent category', () => {
  const d = data({ categories: [cat('study'), cat('exam', { parent: 'study', archived: true })], routines: [routine('r', { category: 'exam' })] });
  const after = applyPatch(d, L.deleteSubPatch(d, 'exam'));
  assert.deepEqual(after.categories.map((c) => c.key), ['study']);
  assert.equal(after.routines[0].category, 'study');
});

test('a category groups current items and excludes completed or archived items', () => {
  const d = data({
    categories: [cat('study'), cat('exam', { parent: 'study' }), cat('old', { parent: 'study', archived: true })],
    projects: [project('thesis'), project('done', { status: 'done' }), project('archived', { archived: true })],
    tasks: [task('read', { category: 'exam' }), task('wait', { status: 'hold' }), task('in-p', { project: 'thesis', category: null }), task('submitted', { category: 'exam', status: 'done' })],
    routines: [routine('run', { category: 'old' }), routine('old-run', { archived: true })],
  });
  const listing = L.categoryListing(d, 'study');
  assert.deepEqual(listing.items.map((r) => r.id), ['thesis', 'wait', 'run']);
  assert.equal(listing.items.find((r) => r.id === 'wait').badge, '보류');
  assert.deepEqual(listing.groups.map((g) => [g.sub.key, g.items.map((r) => r.id)]), [['exam', ['read']]]);
  // C12–C14 (2026-12-10): iOS says why nothing is listed, and offers the finished ones.
  const finishedOnly = data({ categories: [cat('study')], projects: [project('done', { status: 'done' })] });
  assert.deepEqual(L.categoryListing(finishedOnly, 'study').empty, { kind: 'allFinished', count: 1 });
  assert.deepEqual(L.categoryListing(data({ categories: [cat('study')] }), 'study').empty, { kind: 'noItems' });
});

test('a new category takes the first preset no active category uses; a restored one with none takes a free one', () => {
  const d = data({ categories: [cat('a', { color: '#1B76E7' }), cat('b', { color: '#C74007', archived: true })] });
  assert.equal(L.nextColor(d), '#C74007');
  const full = data({ categories: ['#1B76E7', '#C74007', '#067D4D', '#AD51A7', '#194F5D', '#9B852B', '#581E83', '#6B1D2A'].map((color, i) => cat(`c${i}`, { color })) });
  assert.equal(L.nextColor(full), null);
  assert.equal(L.restoredCategory(d, cat('x', { color: null, archived: true })).color, '#C74007');
  assert.match(L.restoreRefusal(data({ categories: [cat('study', { archived: true }), cat('exam', { parent: 'study', archived: true })] }), 'exam'), /먼저 복원/);
});

test('a task notes when it was done, forgets it when reopened, and moves in and out of a project', () => {
  const t = task('t');
  const done = L.withStatus(t, 'done', AT);
  assert.equal(done.doneAt, AT);
  assert.equal(L.withStatus(done, 'doing', AT).doneAt, null);
  assert.equal(L.withStatus(t, 'todo', AT), null);
  const d = data({ categories: [cat('study'), cat('exam', { parent: 'study' })], projects: [project('p', { category: 'exam' })], tasks: [task('a', { project: 'p', category: null, order: 4 }), t] });
  const moved = L.movedTask(d, t, 'p');
  assert.equal(moved.project, 'p');
  assert.equal(moved.category, null);
  assert.equal(moved.order, 5);
  const out = L.movedTask(d, d.tasks[0], null);
  assert.equal(out.project, null);
  assert.equal(out.category, 'study', "out of a project into the project's top category");
  assert.equal(L.dueOn(task('x', { due: '2026-12-10T14:00' }), '2026-12-12'), '2026-12-12T14:00');
});

test('a routine steps a quarter hour at a time, keeps 최소 within its target, and rests while its project does', () => {
  assert.equal(L.stepLength(20, true), 30);
  assert.equal(L.stepLength(20, false), 15);
  assert.equal(L.stepLength(15, false), 0, "iOS's stepper goes down to 0분; saving then refuses it");
  assert.equal(L.stepLength(1440, true), 1440);
  assert.equal(L.clampMinimum(5, 3), 3);
  assert.equal(L.clampMinimum(0, 3), null);
  assert.equal(L.clampMinimum(2, 0), null);
  const d = data({ categories: [cat('study'), cat('music')], projects: [project('band', { category: 'music', status: 'hold' })], routines: [routine('sing', { project: 'band', level: 'focus' })] });
  assert.equal(L.levelOf(d, d.routines[0]), 'rest');
  assert.deepEqual(L.routineList(d).map((r) => r.key), ['sing']);
  const saved = L.savedRoutine(d, { ...d.routines[0], level: 'maintain', category: 'study', minimumCount: 2 });
  assert.equal(saved.level, 'focus', 'the level is locked while the project rests');
  assert.equal(saved.category, 'music', "a routine in a project takes the project's category");
  assert.equal(L.savedRoutine(d, routine('x', { level: 'rest', minimumCount: 2 })).minimumCount, null);
});

test('a project change of category takes its routines and 보호 일정 along; deleting it for good unlinks them', () => {
  const d = data({
    categories: [cat('study'), cat('music')], projects: [project('band', { category: 'study' })],
    tasks: [task('t', { project: 'band', category: null })], routines: [routine('sing', { project: 'band' })],
    life: [life('l', { project: 'band', category: 'study' })], slots: [{ id: 's1', item: 'band', days: [0], start: 600, end: 660, shortenable: false }, { id: 's2', item: 't', days: [1], start: 600, end: 660, shortenable: false }],
  });
  const moved = applyPatch(d, L.saveProjectPatch(d, { ...d.projects[0], category: 'music' }));
  assert.equal(moved.routines[0].category, 'music');
  assert.equal(moved.life[0].category, 'music');
  const gone = applyPatch(d, L.deleteProjectPatch(d, 'band'));
  assert.deepEqual([gone.projects.length, gone.tasks.length, gone.slots.length], [0, 0, 0]);
  assert.equal(gone.routines[0].project, null);
  assert.equal(gone.routines[0].category, 'study');
});

test('deleting a project, a routine, or a task for good cancels its plans that have not started and have no record', () => {
  const plan = (id, item, day, start, extra = {}) => ({ id, item, day, start, end: start + 60, source: 'usual', slot: null, task: null,
    state: 'planned', by: null, pinned: false, ...extra });
  const d = data({
    categories: [cat('study')], projects: [project('band')], tasks: [task('t', { project: 'band', category: null })], routines: [routine('sing')],
    weeks: [{ week: '2026-12-07', usual: { slots: [] }, plans: [
      plan('past', 'band', 0, 600), plan('later', 'band', 2, 600), plan('out', 'band', 3, 600, { state: 'pushed', by: 'e' }),
      plan('recorded', 'band', 4, 600), plan('task', 't', 2, 720, { task: 't' }), plan('song', 'sing', 2, 840),
    ] }],
    records: [{ id: recordId({ kind: 'block', id: 'recorded' }) }],
  });
  const NOW = '2026-12-08T15:00';
  const states = (out) => Object.fromEntries(out.weeks[0].plans.map((p) => [p.id, p.state]));
  assert.deepEqual(states(applyPatch(d, L.deleteProjectPatch(d, 'band', NOW))),
    { past: 'planned', later: 'cancelled', out: 'cancelled', recorded: 'planned', task: 'cancelled', song: 'planned' });
  assert.deepEqual(states(applyPatch(d, L.deleteRoutinePatch(d, 'sing', NOW))),
    { past: 'planned', later: 'planned', out: 'pushed', recorded: 'planned', task: 'planned', song: 'cancelled' });
  assert.deepEqual(states(applyPatch(d, L.deleteTaskPatch(d, 't', NOW))),
    { past: 'planned', later: 'planned', out: 'pushed', recorded: 'planned', task: 'cancelled', song: 'planned' });
});

test('수면 is read by the night it starts, and a change may not leave a night without one', () => {
  const night = L.lifeOf({ ...L.lifeDraft(), title: '수면', days: [0, 1, 2, 3, 4, 5, 6], start: 23 * 60, end: 7 * 60 + 30 }, 'sleep');
  assert.deepEqual([night.start, night.end, night.days.length], [1380, 1890, 7]);
  const late = L.lifeOf({ ...L.lifeDraft(), title: '수면', days: [5], start: 60, end: 540 }, 'late');
  assert.deepEqual(late.days, [6], 'Saturday night after midnight is stored on Sunday');
  assert.deepEqual(L.lifeDraft(late).days, [5]);
  assert.equal(L.lifeText(late).days, '토');
  // iOS's words (C59): a change that leaves a night without 수면 is refused.
  assert.equal(L.sleepRefusal([night], [{ ...night, title: '낮잠' }]), '매일 잠드는 수면이 없어져요. 그 요일을 먼저 다른 수면에 넣어 주세요.');
  assert.match(L.sleepRefusal([night], [{ ...night, days: [1, 2, 3, 4, 5, 6] }]), /^월에 잠드는/);
  const monday = L.lifeOf({ ...L.lifeDraft(), title: '수면', days: [0], start: 22 * 60, end: 6 * 60 }, 'mon');
  assert.equal(L.sleepRefusal([night, monday], [{ ...night, days: [1, 2, 3, 4, 5, 6] }, monday]), null);
  const weekNights = L.lifeOf({ ...L.lifeDraft(), title: '수면', days: [6, 0, 1, 2, 3], start: 23 * 60, end: 7 * 60 }, 'week');
  const lunch = life('lunch', { title: '점심', start: 720, end: 780 });
  assert.deepEqual(L.lifeList(data({ life: [lunch, late, weekNights] })).fixed.map((f) => f.id), ['week', 'late', 'lunch'],
    '수면 first, then by the first night shown, Monday first (C46)');
});

test('a 수면 on 일–목 nights, saved and opened again, still reads as those nights', () => {
  const saved = L.lifeOf({ ...L.lifeDraft(), title: '수면', days: [6, 0, 1, 2, 3], start: 23 * 60, end: 7 * 60 }, 'week');
  assert.deepEqual(L.lifeDraft(saved).days.sort(), [0, 1, 2, 3, 6]);
});

test('a 보호 일정 row reads its days and time, a 유동 one with no 시간대 keeps its time anywhere in the day', () => {
  const meal = L.lifeOf({ ...L.lifeDraft(), title: '점심', days: [0, 1, 2, 3, 4, 5, 6], flexible: true, band: false, need: 60 }, 'meal');
  assert.deepEqual([meal.start, meal.end, meal.need], [0, 1440, 60]);
  // iOS's words (C44, C45): days joined with ·, 하루 중 어딘가 · 약, and a 기간 as start~end.
  assert.deepEqual(L.lifeText(meal), { days: '매일', time: '하루 중 어딘가 · 약 1시간', period: null });
  const cls = life('class', { days: [0, 2, 4], start: 540, end: 720, from: '2026-09-01', to: '2026-12-19', travelBefore: 30 });
  assert.deepEqual(L.lifeText(cls), { days: '월·수·금', time: '09:00–12:00', period: '9월 1일~12월 19일' });
});

test('할 수 있는 시간 windows read as rows of shared days, and none is a problem', () => {
  const availability = { kind: 'windows', byDay: { 0: [[540, 1080]], 1: [[540, 1080]], 5: [[600, 1200]] } };
  const rows = L.windowRows(availability);
  assert.deepEqual(rows, [{ days: [0, 1], start: 540, end: 1080 }, { days: [5], start: 600, end: 1200 }]);
  assert.equal(L.availabilityProblem({ kind: 'windows', byDay: {} }), '할 수 있는 시간을 하나 이상 선택하세요.');
});

test('reordering swaps one neighbor and renumbers only what moved; past either end nothing changes', () => {
  const list = [cat('a', { order: 0 }), cat('b', { order: 1 }), cat('c', { order: 2 })];
  const patch = L.reorder('categories', list, 'c', -1);
  assert.deepEqual(patch.put.categories.map((c) => [c.key, c.order]), [['c', 1], ['b', 2]]);
  assert.equal(L.reorder('categories', list, 'a', -1), null);
  assert.equal(L.daysText([0, 1, 2, 3, 4]), '평일');
  assert.equal(L.daysText([5, 6]), '주말');
  assert.equal(L.daysText([0, 2, 4]), '월·수·금');
});
