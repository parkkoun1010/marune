// 관리 › 프로젝트 and 할 일 as iOS shows them (2026-12-10 parity port): the six 분류 words and how they are stored, the
// words of each row, what 복원 and the 할 일 편집 sheet write, and the plans a task already has.
import test from 'node:test';
import assert from 'node:assert/strict';
import { PROJECT_LEVELS, emptyData, parseBackup, makeBackup } from '../core/model.js';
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
const data = (parts) => ({ ...emptyData(), ...parts });

test('a project reads as one of six 분류; 반드시 is stored as 집중 and 여유 as 유지, so planning reads the same status', () => {
  assert.deepEqual(Object.values(PROJECT_LEVELS), ['반드시', '집중', '유지', '여유', '보류', '완료']);
  assert.equal(L.projectLevel(project('a')), 'maintain', 'an old project with no level reads as its status');
  assert.equal(L.projectLevel(project('a', { status: 'focus', level: 'required' })), 'required');
  assert.equal(L.projectLevel(project('a', { status: 'maintain', level: 'optional' })), 'optional');
  assert.equal(L.projectLevel(project('a', { status: 'hold', level: 'required' })), 'hold', 'a level left on a resting project is not read');
  const required = L.withLevel(project('a'), 'required');
  assert.equal(required.status, 'focus');
  assert.equal(required.level, 'required');
  const optional = L.withLevel(required, 'optional');
  assert.deepEqual([optional.status, optional.level], ['maintain', 'optional']);
  assert.deepEqual([L.withLevel(optional, 'done').status, L.withLevel(optional, 'done').level], ['done', null]);
  assert.equal(L.withLevel(optional, 'optional'), null, 'the level it has writes nothing');
  assert.equal(L.newProject(data({}), { title: 'x' }, AT).status, 'maintain', 'a new project starts at 유지');
});

test('a stored level must be one of the two the status cannot say, and old backups still open', () => {
  const d = data({ categories: [cat('study')], projects: [project('a', { status: 'focus', level: 'required' }), project('b')] });
  const read = parseBackup(JSON.stringify(makeBackup(d, AT)));
  assert.equal(read.ok, true);
  assert.equal(read.data.projects[0].level, 'required');
  const bad = parseBackup(JSON.stringify(makeBackup(data({ categories: [cat('study')], projects: [project('a', { level: 'focus' })] }), AT)));
  assert.equal(bad.ok, false);
});

test('the list reads a deadline as one line, and its rows count 할 일 with only 시작 전 and 진행 중 as 핵심 할 일 남음', () => {
  assert.equal(L.deadlineLine('2026-12-30', TODAY), '12월 30일까지 · 24일 남음');
  assert.equal(L.deadlineLine('2026-12-06', TODAY), '오늘까지');
  assert.equal(L.deadlineLine('2026-12-01', TODAY), '12월 1일까지 · 5일 지남');
  assert.equal(L.deadlineLine('2026-12-30', TODAY, false), '12월 30일까지');
  const d = data({ tasks: [task('a', { project: 'p', critical: true, status: 'hold' }), task('b', { project: 'p', status: 'done', critical: true })] });
  assert.deepEqual([L.projectTasks(d, 'p').done, L.projectTasks(d, 'p').total, L.projectTasks(d, 'p').criticalLeft], [1, 2, false]);
  d.tasks.push(task('c', { project: 'p', critical: true, status: 'doing' }));
  assert.equal(L.projectTasks(d, 'p').criticalLeft, true);
  assert.deepEqual(L.projectTasks(d, 'none'), { list: [], done: 0, total: 0, criticalLeft: false });
});

test('a picker names a project plainly, or with · 완료 or · 보관됨 when the item keeps one it could not pick', () => {
  assert.equal(L.pickerTitle(project('발표', { status: 'hold' })), '발표');
  assert.equal(L.pickerTitle(project('발표', { status: 'done' })), '발표 · 완료');
  assert.equal(L.pickerTitle(project('발표', { status: 'done', archived: true })), '발표 · 보관됨');
});

test('복원 puts a project last among the unarchived ones of its status, and is refused while its category is archived', () => {
  const d = data({ categories: [cat('study'), cat('old', { archived: true })], projects: [
    project('a', { status: 'focus', order: 4 }), project('b', { status: 'focus', order: 9, archived: true }),
    project('c', { status: 'maintain', order: 7 }), project('back', { status: 'focus', order: 0, archived: true }),
  ] });
  const back = L.restoredProject(d, d.projects[3]);
  assert.equal(back.archived, false);
  assert.equal(back.order, 5);
  assert.equal(L.restoredProject(data({ projects: [project('x', { archived: true, order: 3 })] }), project('x', { archived: true, order: 3 })).order, 0);
  assert.equal(L.restoreProjectRefusal(d, project('z', { category: 'old' })), '프로젝트의 카테고리가 보관돼 있어요. 카테고리를 먼저 복원해 주세요.');
  assert.equal(L.restoreProjectRefusal(d, project('z')), null);
});

test('보관함 reads 카테고리 · 분류 · 할 일 N개, with 미지정 for a project with no category', () => {
  const d = data({ categories: [cat('study', { name: '공부' }), cat('exam', { name: '시험', parent: 'study' })],
    projects: [project('p', { category: 'exam', status: 'maintain', level: 'optional', archived: true })],
    tasks: [task('a', { project: 'p' }), task('b', { project: 'p', status: 'done' })] });
  assert.equal(L.archiveLine(d, d.projects[0]), '공부 · 여유 · 할 일 2개');
  assert.equal(L.archiveLine(data({}), project('q', { category: null, status: 'done' })), '미지정 · 완료 · 할 일 0개');
});

test('a project\'s 할 일 read 할 일, the 상태 or the day it was done, and 예상 N분; its 일정 read 일정 and their time', () => {
  assert.deepEqual(L.stepLine(task('a', { estimate: 30 }), TODAY), ['할 일', '시작 전', '예상 30분']);
  assert.deepEqual(L.stepLine(task('a', { status: 'hold', estimate: 90 }), TODAY), ['할 일', '보류', '예상 90분']);
  assert.deepEqual(L.stepLine(task('a', { status: 'done', doneAt: '2026-11-21T03:00:00.000Z' }), TODAY), ['할 일', '11월 21일 완료']);
  const e = (start, end) => ({ id: 'e', title: '회의', start, end, category: null, project: 'p', location: '', notes: '' });
  assert.equal(L.eventTimeText(e('2026-11-25T14:00', '2026-11-25T15:00'), TODAY), '11월 25일 14:00–15:00');
  assert.equal(L.eventTimeText(e('2026-11-25T23:00', '2026-11-26T01:00'), TODAY), '11월 25일 23:00–11월 26일 01:00');
  assert.equal(L.eventTimeText(e('2027-01-05T09:00', '2027-01-05T10:00'), TODAY), '2027년 1월 5일 09:00–10:00');
  const d = data({ events: [e('2026-12-09T10:00', '2026-12-09T11:00'), { ...e('2026-12-08T10:00', '2026-12-08T11:00'), id: 'f' }, { ...e('2026-12-01T10:00', '2026-12-01T11:00'), id: 'g', project: 'q' }] });
  assert.deepEqual(L.projectEvents(d, 'p').map((x) => x.id), ['f', 'e']);
});

test('관리 › 할 일 rows read the category, or 미지정, and the 상태 word', () => {
  const d = data({ categories: [cat('study', { name: '공부' }), cat('exam', { name: '시험', parent: 'study' })] });
  assert.deepEqual(L.taskLine(d, task('a', { category: 'exam' })), ['공부', '시작 전']);
  assert.deepEqual(L.taskLine(d, task('a', { category: null, status: 'done' })), ['미지정', '완료']);
});

test('할 일 편집 trims the title, reads 0 or less minutes as none, and writes nothing when nothing changed', () => {
  const t = task('a', { title: '보고서', notes: '', estimate: 30 });
  assert.equal(L.editedTask(t, { title: ' 보고서 ', notes: '', estimate: 30, critical: false }), null);
  const next = L.editedTask(t, { title: ' 보고서 초안 ', notes: '표 먼저', estimate: 0, critical: true });
  assert.deepEqual([next.title, next.notes, next.estimate, next.critical], ['보고서 초안', '표 먼저', null, true]);
  assert.equal(L.editedTask(t, { title: '  ', notes: '', estimate: 30, critical: false }), null, 'an empty title is not saved');
  assert.deepEqual(L.estimateChoices(50), [15, 30, 45, 50, 60, 75, 90, 105, 120, 135, 150, 165, 180, 195, 210, 225, 240]);
  assert.equal(L.estimateChoices(null).length, 16);
});

test('a 할 일 is not added to an archived project, as iOS\'s store refuses one', () => {
  const d = data({ categories: [cat('study')], projects: [project('kept', { archived: true }), project('open')] });
  assert.equal(L.taskProblem(d, task('a', { project: 'kept', category: null })), '보관된 프로젝트의 할 일은 바꿀 수 없어요. 프로젝트를 먼저 복원해 주세요.');
  assert.equal(L.taskProblem(d, task('a', { project: 'open', category: null })), null);
  assert.equal(L.taskProblem(d, task('a', { project: null, category: 'study' })), null);
});

test('+ 할 일\'s 마감 is none, a date, or a date and time', () => {
  assert.equal(L.taskDue('none', '2026-12-09', 600), null);
  assert.equal(L.taskDue('date', '2026-12-09', 600), '2026-12-09');
  assert.equal(L.taskDue('exact', '2026-12-09', 615), '2026-12-09T10:15');
});

test('이미 잡힌 시간 lists the planned blocks of a task that have not ended, by start', () => {
  const plan = (id, day, start, end, extra = {}) => ({ id, item: 'pr', day, start, end, source: 'usual', slot: null, task: 'a', state: 'planned', by: null, pinned: false, ...extra });
  const d = data({ weeks: [
    { week: '2026-12-07', usual: { slots: [] }, stampedAt: AT, plans: [
      plan('w1', 2, 600, 660), plan('w2', 1, 840, 900), plan('w3', 0, 540, 600), plan('w4', 2, 700, 760, { state: 'pushed' }),
      plan('w5', 3, 600, 660, { task: null, item: 'a' }), plan('w6', 3, 700, 760, { task: 'b' }),
    ] },
  ] });
  assert.deepEqual(L.futureBlocks(d, 'a', '2026-12-08T14:30').map((b) => b.id), ['w2', 'w1', 'w5']);
  assert.equal(L.futureBlocks(d, 'a', '2026-12-08T14:30')[0].start, '2026-12-08T14:00');
  assert.equal(L.blockStartText('2026-12-08T14:00'), '2026년 12월 8일 오후 2:00');
  assert.equal(L.blockStartText('2026-12-08T00:30'), '2026년 12월 8일 오전 12:30');
  assert.equal(L.blockStartText('2026-12-08T12:00'), '2026년 12월 8일 오후 12:00');
});

test('a project\'s routine row says its week and length in iOS\'s words', () => {
  const routine = (extra) => ({ key: 'r', title: '운동', weeklyTarget: 3, minutes: 30, ...extra });
  assert.equal(L.routineLine(routine({})), '주 3회 · 한 회 30분');
  assert.equal(L.routineLine(routine({ minutes: 90 })), '주 3회 · 한 회 90분', 'minutes, as iOS writes them');
  assert.equal(L.routineLine(routine({ weeklyTarget: 0, minutes: null })), '주간 목표 없음 · 시간 미정');
});

test('the 세부 카테고리 menu lists the active ones of the category, then a kept archived one, and shows when either exists', () => {
  const d = data({ categories: [cat('study'), cat('read', { parent: 'study', order: 1 }), cat('math', { parent: 'study', order: 0 }),
    cat('old', { parent: 'study', archived: true }), cat('gym'), cat('lift', { parent: 'gym', archived: true })] });
  const plain = L.subMenu(d, 'study');
  assert.deepEqual(plain, { top: 'study', choices: [['math', 'math'], ['read', 'read']], value: '없음', current: null, shown: true });
  assert.deepEqual(L.subMenu(d, 'read').value, 'read');
  const kept = L.subMenu(d, 'old');
  assert.deepEqual(kept.choices.at(-1), ['old', 'old · 보관됨']);
  assert.equal(kept.value, 'old · 보관됨');
  assert.equal(kept.current, 'old');
  assert.equal(L.subMenu(d, 'gym').shown, false, 'a category whose only 세부 카테고리 is archived shows no row');
  assert.equal(L.subMenu(d, 'lift').shown, true, 'unless the item keeps it');
  assert.equal(L.subMenu(d, null).shown, false);
});

test('a restored routine goes to the end of the routines of its level, as iOS restores it', () => {
  const routine = (key, extra = {}) => ({ key, title: key, notes: '', category: 'study', project: null, level: 'maintain', minutes: 30,
    weeklyTarget: 3, minimumCount: null, availability: { kind: 'usualSlots' }, archived: false, order: 0, createdAt: AT, ...extra });
  const d = data({ routines: [routine('a', { order: 2 }), routine('b', { level: 'focus', order: 9 }), routine('c', { order: 4, archived: true }),
    routine('back', { order: 0, archived: true })] });
  const back = L.restoredRoutine(d, d.routines[3]);
  assert.deepEqual([back.archived, back.order], [false, 3]);
});
