// 관리 › 루틴 and + › 루틴 as iOS has them (RoutineListViewModel, RoutineEditorDraft, DirectAddFlowView): the five
// levels, the groups, the words of a row, what a save writes, and what it refuses (web/app/manage/logic.js).
import test from 'node:test';
import assert from 'node:assert/strict';
import { emptyData } from '../core/model.js';
import { buildContext } from '../core/planning/context.js';
import * as L from '../app/manage/logic.js';

const AT = '2026-12-06T01:00:00.000Z';

function cat(key, extra = {}) {
  return { key, name: key, color: null, parent: null, archived: false, order: 0, createdAt: AT, ...extra };
}
function project(key, extra = {}) {
  return { key, title: key, notes: '', category: 'study', status: 'maintain', due: null, availability: { kind: 'usualSlots' }, archived: false, order: 0, createdAt: AT, ...extra };
}
function routine(key, extra = {}) {
  return { key, title: key, notes: '', category: 'study', project: null, level: 'maintain', minutes: 30, weeklyTarget: 3, minimumCount: null,
    availability: { kind: 'usualSlots' }, archived: false, order: 0, createdAt: AT, ...extra };
}
function data(parts) {
  return { ...emptyData(), categories: [cat('study'), cat('exam', { parent: 'study' })], ...parts };
}

test('a routine has five levels: 반드시 and 여유 are kept as 집중 and 유지 with their strength, and it rests with its project', () => {
  assert.deepEqual(Object.values(L.ROUTINE_LEVEL_NAMES), ['반드시', '집중', '유지', '여유', '쉼']);
  const d = data({ projects: [project('band', { status: 'hold' })], routines: [
    routine('must', { level: 'focus', strength: 'required' }), routine('easy', { level: 'maintain', strength: 'optional' }),
    routine('old', { level: 'focus' }), routine('off', { level: 'rest', strength: 'required' }), routine('sing', { level: 'focus', project: 'band' }),
  ] });
  assert.deepEqual(d.routines.map((r) => L.ownLevel(r)), ['required', 'optional', 'focus', 'rest', 'focus'], 'a routine stored before has no strength');
  assert.deepEqual(d.routines.map((r) => L.levelOf(d, r)), ['required', 'optional', 'focus', 'rest', 'rest']);
});

test('관리 › 루틴 is 집중, 유지, and 쉼 apart, each in its order; 반드시 is in 집중 and a routine resting with its project stays', () => {
  const d = data({ projects: [project('band', { status: 'done' })], routines: [
    routine('b', { level: 'maintain', order: 1 }), routine('a', { level: 'maintain', order: 0 }), routine('must', { level: 'focus', strength: 'required', order: 2 }),
    routine('sing', { level: 'focus', project: 'band', order: 1 }), routine('off', { level: 'rest' }), routine('gone', { archived: true }),
  ] });
  assert.deepEqual(L.routineGroups(d).map((g) => [g.word, g.routines.map((r) => r.key)]), [['집중', ['sing', 'must']], ['유지', ['a', 'b']], ['쉼', ['off']]]);
  assert.deepEqual(L.routineGroups(data({ routines: [routine('a')] })).map((g) => g.word), ['유지'], 'a group with none is not shown');
});

test('a routine\'s row says its level, 카테고리 / 세부 카테고리, 한 회 in minutes, and the week, as iOS\'s RoutineRow', () => {
  const d = data({ projects: [project('band', { status: 'hold' })], routines: [
    routine('a', { category: 'exam', minutes: 90, strength: null }), routine('b', { category: null, minutes: null, weeklyTarget: 0, project: 'band' }),
  ] });
  assert.deepEqual(L.routineFacts(d, d.routines[0]), { level: '유지', classification: 'study / exam', length: '한 회 90분', weekly: '주 3회' });
  assert.deepEqual(L.routineFacts(d, d.routines[1]), { level: '쉼', classification: '미지정', length: '시간 미정', weekly: '주간 목표 없음' });
  assert.equal(L.routineArchiveLine(d.routines[1]), '유지 · 시간 미정', '보관함 says its own level, not its project\'s rest');
  assert.equal(L.routineArchiveLine(routine('c', { level: 'focus', strength: 'required', minutes: 45 })), '반드시 · 한 회 45분');
});

test('saving at a level writes its pace and strength, 최소 only at 집중 or 유지 within the target, and a new pace goes last', () => {
  const d = data({ routines: [routine('r', { level: 'maintain', order: 0, minimumCount: 2 }), routine('f1', { level: 'focus', order: 4 }),
    routine('f2', { level: 'focus', order: 7, archived: true })] });
  const r = d.routines[0];
  const must = L.savedRoutine(d, { ...r, title: ' 운동 ' }, 'required');
  assert.deepEqual([must.title, must.level, must.strength, must.minimumCount, must.order], ['운동', 'focus', 'required', null, 5]);
  const easy = L.savedRoutine(d, r, 'optional');
  assert.deepEqual([easy.level, easy.strength, easy.minimumCount, easy.order], ['maintain', 'optional', null, 0], 'the same pace keeps its place');
  const focus = L.savedRoutine(d, { ...r, minimumCount: 5, weeklyTarget: 4 }, 'focus');
  assert.deepEqual([focus.level, focus.strength, focus.minimumCount], ['focus', null, 4]);
  assert.deepEqual([L.savedRoutine(d, { ...r, weeklyTarget: 0 }, 'maintain').minimumCount, L.savedRoutine(d, r, 'rest').level], [null, 'rest']);
  assert.equal(L.savedRoutine(d, r).minimumCount, 2, 'with no level given it keeps its own');
});

test('while its project rests a routine keeps its own level and 최소; a new one starts at 유지; it takes the project\'s 카테고리', () => {
  const d = data({
    categories: [cat('study'), cat('exam', { parent: 'study' }), cat('old', { parent: 'study', archived: true }), cat('music')],
    projects: [project('band', { status: 'hold', category: 'exam' }), project('done', { status: 'done', category: 'old' })],
    routines: [routine('sing', { project: 'band', level: 'focus', strength: 'required', minimumCount: 2, category: 'exam' })],
  });
  const kept = L.savedRoutine(d, { ...d.routines[0], weeklyTarget: 1, category: 'music' }, 'rest');
  assert.deepEqual([kept.level, kept.strength, kept.minimumCount, kept.weeklyTarget, kept.category], ['focus', 'required', 2, 1, 'exam']);
  const fresh = L.savedRoutine(d, routine('new', { project: 'band', minimumCount: 2 }), 'required');
  assert.deepEqual([fresh.level, fresh.strength, fresh.minimumCount], ['maintain', null, null]);
  assert.equal(L.savedRoutine(d, routine('x', { project: 'done' }), 'maintain').category, 'study', 'an archived 세부 카테고리 is not taken');
});

test('a save is refused in iOS\'s words: no title, no 카테고리, an archived one newly picked, or 0분', () => {
  const d = data({ categories: [cat('study'), cat('gone', { archived: true }), cat('exam', { parent: 'study', archived: true })],
    routines: [routine('kept', { category: 'gone' })] });
  assert.equal(L.routineProblem(d, routine('a', { title: ' ' })), '루틴 제목을 입력해 주세요.');
  assert.equal(L.routineProblem(d, routine('a', { category: null })), '루틴에 카테고리를 하나 정해 주세요.');
  assert.equal(L.routineProblem(d, routine('a', { category: 'gone' })), '보관된 카테고리에는 루틴을 둘 수 없어요. 카테고리를 먼저 복원해 주세요.');
  assert.equal(L.routineProblem(d, routine('a', { category: 'exam' })), '보관된 세부 카테고리에는 루틴을 둘 수 없어요. 세부 카테고리를 먼저 복원해 주세요.');
  assert.equal(L.routineProblem(d, routine('a', { minutes: 0 })), '한 회 시간은 1분 이상이어야 해요.');
  assert.equal(L.routineProblem(d, routine('kept', { category: 'gone', title: '새 이름' })), null, 'a category it keeps is not asked again');
  assert.equal(L.routineProblem(d, routine('a', { minutes: null, availability: { kind: 'windows', byDay: {} } })), null, '할 수 있는 시간 is not the editor\'s');
});

test('복원 is refused with iOS\'s sentence for a missing 카테고리, an archived 카테고리, and an archived 세부 카테고리', () => {
  const d = data({ categories: [cat('study'), cat('gone', { archived: true }), cat('exam', { parent: 'study', archived: true }), cat('lab', { parent: 'gone' })] });
  assert.equal(L.restoreRoutineRefusal(d, routine('a', { category: null })), '루틴에 카테고리를 하나 정해 주세요.');
  assert.equal(L.restoreRoutineRefusal(d, routine('a', { category: 'gone' })), '루틴의 카테고리가 보관돼 있어요. 카테고리를 먼저 복원해 주세요.');
  assert.equal(L.restoreRoutineRefusal(d, routine('a', { category: 'lab' })), '루틴의 카테고리가 보관돼 있어요. 카테고리를 먼저 복원해 주세요.');
  assert.equal(L.restoreRoutineRefusal(d, routine('a', { category: 'exam' })), '루틴의 세부 카테고리가 보관돼 있어요. 세부 카테고리를 먼저 복원해 주세요.');
  assert.equal(L.restoreRoutineRefusal(d, routine('a')), null);
});

test('한 회 steps a quarter hour at a time from 0 to 24시간, as iOS\'s stepper', () => {
  assert.deepEqual([L.stepLength(20, true), L.stepLength(20, false), L.stepLength(15, false), L.stepLength(0, false), L.stepLength(1440, true)],
    [30, 15, 0, 0, 1440]);
});

test('+ › 루틴 adds at 유지, last in 유지, with no 메모 or 세부 카테고리 of its own, and 추가 waits for a title, a 카테고리, and 최소 ≤ 목표', () => {
  const d = data({ projects: [project('band', { status: 'hold', category: 'exam' })], routines: [routine('a', { order: 3 }), routine('f', { level: 'focus', order: 9 })] });
  const draft = { title: ' 독서 ', category: 'study', project: null, desired: 4, minimum: 2, minutes: null };
  const doc = L.directRoutine(d, draft, AT);
  assert.deepEqual([doc.title, doc.notes, doc.category, doc.level, doc.strength ?? null, doc.weeklyTarget, doc.minimumCount, doc.minutes, doc.order],
    ['독서', '', 'study', 'maintain', null, 4, 2, null, 4]);
  assert.equal(L.directRoutine(d, { ...draft, project: 'band', minimum: 1 }, AT).category, 'exam', 'a project gives its 세부 카테고리');
  assert.equal(L.directRoutine(d, { ...draft, project: 'band', minimum: 1 }, AT).minimumCount, 1, 'its 최소 is kept even while the project rests');
  assert.deepEqual([
    L.directRoutineReady(draft), L.directRoutineReady({ ...draft, title: ' ' }), L.directRoutineReady({ ...draft, category: null }),
    L.directRoutineReady({ ...draft, minimum: 5 }), L.directRoutineReady({ ...draft, minimum: null }),
  ], [true, false, false, false, true]);
});

test('planning reads 반드시 and 여유 from the strength, and a routine stored before plans as it did', () => {
  const d = data({ routines: [routine('must', { level: 'focus', strength: 'required' }), routine('easy', { strength: 'optional' }), routine('old', { level: 'focus' })] });
  const ctx = buildContext({ data: d, now: new Date(2026, 11, 9, 10, 0), horizon: { start: 0, end: 7 * 1440 } });
  const pair = (key) => { const c = ctx.commitments.get(`routine:${key}`); return [c.strength, c.role]; };
  assert.deepEqual([pair('must'), pair('easy'), pair('old')], [['required', 'focus'], ['optional', 'maintain'], ['intended', 'focus']]);
});
