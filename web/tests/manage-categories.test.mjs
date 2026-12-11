// 관리 › 카테고리 as iOS u1 has it (C12–C14, C18, C25–C27, C30–C38, C40, C41): what the list shows, and what
// archiving, restoring, moving, and deleting refuse or write, checked by applying each patch the way the store does.
import test from 'node:test';
import assert from 'node:assert/strict';
import { PALETTE, diagnose, emptyData, isSubCategory, makeBackup, parseBackup } from '../core/model.js';
import { applyPatch } from '../core/patch.js';
import * as L from '../app/manage/logic.js';
import { catalogIcon } from '../app/manage/category-icons.js';

const AT = '2026-12-10T01:00:00.000Z';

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
function event(id, extra = {}) {
  return { id, title: id, start: '2026-12-11T10:00', end: '2026-12-11T11:00', category: null, project: null, location: '', notes: '', ...extra };
}
function memo(id, extra = {}) {
  return { id, title: id, start: '2026-12-11', end: '2026-12-11', category: null, ...extra };
}
const data = (parts) => ({ ...emptyData(), ...parts });
const rows = (list) => list.map((r) => [r.id, r.detail, r.badge]);
const categoryIn = (list, id) => list.find((x) => (x.key ?? x.id) === id).category;

test('a 카테고리 lists its projects, tasks, and routines in iOS words, under its active 세부 카테고리 when they have one', () => {
  const d = data({
    categories: [cat('study'), cat('exam', { parent: 'study' }), cat('old', { parent: 'study', archived: true })],
    projects: [project('thesis'), project('inExam', { category: 'exam', status: 'focus' })],
    tasks: [task('step', { project: 'thesis', category: null }), task('paused', { project: 'thesis', category: null, status: 'hold' }),
      task('wait', { status: 'hold' }), task('read', { category: 'exam' })],
    routines: [routine('run', { order: 0 }), routine('free', { weeklyTarget: 0, minutes: null, order: 1 }), routine('kept', { category: 'old', order: 2 })],
  });
  const listing = L.categoryListing(d, 'study');
  assert.deepEqual(rows(listing.items), [
    ['thesis', '할 일 1개', null], ['wait', null, '보류'], ['run', '주 3회 · 30분', null], ['free', '주간 목표 없음 · 시간 미정', null],
    ['kept', '주 3회 · 30분', null],
  ]);
  assert.deepEqual(listing.groups.map((g) => [g.sub.key, rows(g.items)]), [['exam', [['inExam', '할 일 0개', null], ['read', null, null]]]]);
  assert.deepEqual(listing.counts, { subs: 1, projects: 2, tasks: 2, routines: 3 });
  assert.equal(listing.empty, null);
});

test('finished items are listed only with 끝난 것도 보이기, as 완료 or 보관됨, and the counts follow the switch', () => {
  const d = data({
    categories: [cat('study')],
    projects: [project('live', { order: 0 }), project('over', { status: 'done', order: 1 }), project('boxed', { status: 'done', archived: true, order: 2 })],
    tasks: [task('done', { status: 'done' })],
    routines: [routine('gone', { archived: true })],
  });
  assert.deepEqual(rows(L.categoryListing(d, 'study').items), [['live', '할 일 0개', null]]);
  assert.deepEqual(L.categoryListing(d, 'study').counts, { subs: 0, projects: 1, tasks: 0, routines: 0 });
  const all = L.categoryListing(d, 'study', true);
  assert.deepEqual(rows(all.items), [['live', '할 일 0개', null], ['over', '할 일 0개', '완료'], ['boxed', '할 일 0개', '보관됨'],
    ['done', null, '완료'], ['gone', '주 3회 · 30분', '보관됨']]);
  assert.deepEqual(all.items.map((r) => r.finished), [false, true, true, true, true]);
  assert.deepEqual(all.counts, { subs: 0, projects: 3, tasks: 1, routines: 1 });
});

test('an empty 카테고리 says 아직 항목이 없어요 only without 세부 카테고리, and offers 끝난 것 N개 보기 when all are finished', () => {
  const finished = data({ categories: [cat('study'), cat('exam', { parent: 'study' })], projects: [project('over', { status: 'done' })],
    tasks: [task('done', { status: 'done', category: 'exam' })] });
  assert.deepEqual(L.categoryListing(finished, 'study').empty, { kind: 'allFinished', count: 2 });
  assert.equal(L.categoryListing(finished, 'study', true).empty, null);
  assert.deepEqual(L.categoryListing(data({ categories: [cat('study')] }), 'study').empty, { kind: 'noItems' });
  assert.equal(L.categoryListing(data({ categories: [cat('study'), cat('exam', { parent: 'study' })] }), 'study').empty, null);
});

test('a 세부 카테고리 may have no 카테고리: it is no 카테고리, no item can newly take it, and a backup keeps it', () => {
  const d = data({ categories: [cat('study', { color: PALETTE[0] })] });
  const loose = L.newCategory(d, { name: ' 시험 ', sub: true }, AT);
  assert.equal(loose.name, '시험');
  assert.equal(loose.color, null);
  const after = applyPatch(d, { put: { categories: [loose] } });
  assert.equal(isSubCategory(after.categories.find((c) => c.key === loose.key)), true);
  assert.equal(isSubCategory(after.categories.find((c) => c.key === 'study')), false);
  assert.deepEqual(L.topCategories(after).map((c) => c.key), ['study']);
  assert.deepEqual(L.subCategories(after, null).map((c) => c.name), ['시험']);
  assert.equal(L.isOpenCategory(after, loose.key), false);
  assert.equal(L.nextColor(after), PALETTE[1]);
  assert.equal(isSubCategory(L.newCategory(after, { name: '퀴즈', parent: 'study' }, AT)), true);
  const read = parseBackup(JSON.stringify(makeBackup(after)));
  assert.equal(read.ok, true);
  assert.deepEqual(L.subCategories(read.data, null).map((c) => c.name), ['시험']);
  assert.equal(diagnose(after).level, 'healthy');
  assert.equal(parseBackup(JSON.stringify(makeBackup(data({ categories: [cat('odd', { sub: 'yes' })] })))).ok, false);
});

test('a 세부 카테고리 moves to another 카테고리 or to none only while no project, task, or routine uses it', () => {
  const d = data({
    categories: [cat('study'), cat('work', { order: 1 }), cat('exam', { parent: 'study' }), cat('quiz', { parent: 'study', order: 1 }),
      cat('memo', { parent: 'work' })],
    projects: [project('p', { category: 'exam', status: 'done' })],
    routines: [routine('r', { category: 'exam', archived: true }), routine('q', { category: 'quiz' })],
    life: [life('desk', { category: 'memo' })], events: [event('call', { category: 'memo' })], memos: [memo('note', { category: 'memo' })],
  });
  assert.equal(L.subMoveRefusal(d, 'exam', 'work'),
    '이 세부 카테고리를 옮기면 연결된 프로젝트 1개, 할 일 0개, 루틴 1개의 카테고리와 맞지 않아요. 먼저 다른 세부 카테고리로 옮겨 주세요.');
  assert.equal(L.subMoveRefusal(d, 'quiz', null),
    '이 세부 카테고리를 옮기면 연결된 루틴 1개의 카테고리와 맞지 않아요. 루틴을 먼저 다른 세부 카테고리로 옮겨 주세요.');
  assert.equal(L.subMoveRefusal(d, 'exam', 'study'), null, 'staying in its own 카테고리 is no move');
  assert.equal(L.subMoveRefusal(d, 'memo', null), null);
  const loose = applyPatch(d, L.subPatch(d, 'memo', { name: '메모', parent: null }));
  assert.deepEqual(L.subCategories(loose, null).map((c) => c.name), ['메모']);
  assert.deepEqual(L.subCategories(loose, 'work'), []);
  for (const [list, id] of [[loose.life, 'desk'], [loose.events, 'call'], [loose.memos, 'note']]) {
    assert.equal(categoryIn(list, id), 'work', `${id} keeps the 카테고리 it had`);
  }
  assert.equal(L.categoryLook(loose, 'memo').key, null, 'a 세부 카테고리 with no 카테고리 is in none');
  const moved = applyPatch(loose, L.subPatch(loose, 'memo', { name: '메모', parent: 'study' }));
  assert.deepEqual(L.subCategories(moved, 'study').map((c) => c.key), ['exam', 'quiz', 'memo'], 'a move puts it last');
  assert.deepEqual(L.subCategories(moved, null), []);
  assert.deepEqual(L.topCategories(moved).map((c) => c.key), ['study', 'work']);
});

test('archiving is refused in iOS words while something still uses the 카테고리 or the 세부 카테고리', () => {
  const top = data({
    categories: [cat('study'), cat('exam', { parent: 'study', archived: true })],
    projects: [project('over', { category: 'exam', status: 'done' })],
    tasks: [task('wait', { status: 'hold' }), task('done', { status: 'done' })],
    routines: [routine('gone', { archived: true })],
  });
  assert.equal(L.archiveRefusal(top, 'study'),
    '이 카테고리에 세부 카테고리 0개, 프로젝트 1개, 루틴 0개, 할 일 0개가 남아 있어요. 먼저 다른 카테고리로 옮기거나 끝내 주세요.');
  const quiet = applyPatch(top, { put: { projects: [project('over', { category: 'exam', status: 'done', archived: true })] } });
  assert.equal(L.archiveRefusal(quiet, 'study'), null);
  const busy = data({ categories: [cat('study'), cat('exam', { parent: 'study' })], tasks: [task('t', { status: 'doing' })], routines: [routine('r')] });
  assert.equal(L.archiveRefusal(busy, 'study'),
    '이 카테고리에 세부 카테고리 1개, 프로젝트 0개, 루틴 1개, 할 일 1개가 남아 있어요. 먼저 다른 카테고리로 옮기거나 끝내 주세요.');

  const sub = data({ categories: [cat('study'), cat('exam', { parent: 'study' })],
    projects: [project('p', { category: 'exam', status: 'hold' })], routines: [routine('r', { category: 'exam' })] });
  assert.equal(L.archiveRefusal(sub, 'exam'),
    '이 세부 카테고리를 쓰는 프로젝트 1개, 할 일 0개, 루틴 1개가 있어요. 먼저 다른 세부 카테고리로 옮기거나 끝내 주세요.');
  const routinesOnly = data({ categories: [cat('study'), cat('exam', { parent: 'study' })], projects: [project('p', { category: 'exam', status: 'done' })],
    tasks: [task('t', { category: 'exam', status: 'hold' })], routines: [routine('r', { category: 'exam' })] });
  assert.equal(L.archiveRefusal(routinesOnly, 'exam'), '이 세부 카테고리를 쓰는 루틴이 1개 있어요. 루틴을 먼저 다른 세부 카테고리로 옮기거나 보관해 주세요.');
  const free = applyPatch(routinesOnly, { put: { routines: [routine('r', { category: 'exam', archived: true })] } });
  assert.equal(L.archiveRefusal(free, 'exam'), null);
});

test('a restored 카테고리 or 세부 카테고리 goes last; one with no color takes a free preset; a 세부 카테고리 waits for its 카테고리', () => {
  const d = data({ categories: [cat('a', { color: PALETTE[0], order: 1 }), cat('b', { color: PALETTE[2], order: 2 }), cat('x', { archived: true, order: 0 }),
    cat('s1', { parent: 'a', order: 3 }), cat('s2', { parent: 'a', archived: true, order: 0 }), cat('s3', { parent: 'x', archived: true })] });
  const back = applyPatch(d, { put: { categories: [L.restoredCategory(d, d.categories[2])] } });
  assert.deepEqual(L.topCategories(back).map((c) => c.key), ['a', 'b', 'x']);
  assert.equal(back.categories.find((c) => c.key === 'x').color, PALETTE[1]);
  const sub = applyPatch(d, { put: { categories: [L.restoredCategory(d, d.categories[4])] } });
  assert.deepEqual(L.subCategories(sub, 'a').map((c) => c.key), ['s1', 's2']);
  assert.equal(sub.categories.find((c) => c.key === 's2').color, null);
  assert.equal(L.restoreRefusal(d, 's3'), '이 세부 카테고리가 속한 카테고리가 보관돼 있어요. 그 카테고리를 먼저 복원해 주세요.');
  assert.equal(L.restoreRefusal(d, 's2'), null);
});

test('보관함 rows count what each one holds, in iOS words', () => {
  const d = data({
    categories: [cat('study', { archived: true }), cat('exam', { parent: 'study', archived: true }), cat('quiz', { parent: 'study', archived: true })],
    projects: [project('p', { category: 'exam', status: 'done' }), project('q', { archived: true })],
    tasks: [task('t', { status: 'done' }), task('in-p', { project: 'p', category: null })],
    routines: [routine('r', { category: 'quiz', archived: true }), routine('s', { category: 'quiz', archived: true })],
  });
  assert.equal(L.archivedCategoryLine(d, d.categories[0]), '세부 카테고리 2 · 프로젝트 2 · 루틴 2 · 할 일 1');
  assert.equal(L.archivedCategoryLine(d, d.categories[1]), '연결 프로젝트 1 · 할 일 0 · 루틴 0');
  assert.equal(L.archivedCategoryLine(d, d.categories[2]), '연결 루틴 2');
});

test('deleting a 카테고리 moves its projects, routines, and tasks; 보호 일정 follow them; a loose 일정 and a 메모 let go', () => {
  const d = data({
    categories: [cat('study', { archived: true }), cat('exam', { parent: 'study', archived: true }), cat('work', { order: 1 })],
    projects: [project('thesis', { title: '논문' }), project('alpha', { title: '가설', archived: true }), project('kept', { category: 'exam' })],
    tasks: [task('alone', { title: '신청' }), task('in-p', { project: 'thesis', category: null })],
    routines: [routine('run', { title: '달리기' })],
    life: [life('sleep', { category: 'study' })],
    events: [event('meet', { category: 'study', project: 'thesis' }), event('loose', { category: 'study' }), event('inExam', { category: 'exam' })],
    memos: [memo('note', { category: 'study' })],
    records: [{ id: 'rec:block:x', category: 'study' }],
  });
  const impact = L.deleteImpact(d, 'study');
  assert.deepEqual(impact.projects.map((p) => [p.key, p.archived]), [['alpha', true], ['thesis', false]]);
  assert.deepEqual(impact.routines.map((r) => r.key), ['run']);
  assert.deepEqual(impact.tasks.map((t) => t.key), ['alone']);
  assert.equal(impact.movable, 4);
  assert.equal(impact.detached, 2, 'the 일정 with no project and the 메모');
  assert.deepEqual(impact.targets.map((c) => c.key), ['work']);
  assert.throws(() => L.deletePatch(d, 'study', null));
  const after = applyPatch(d, L.deletePatch(d, 'study', 'work'));
  for (const [list, id] of [[after.projects, 'thesis'], [after.projects, 'alpha'], [after.tasks, 'alone'], [after.routines, 'run'],
    [after.life, 'sleep'], [after.events, 'meet'], [after.records, 'rec:block:x']]) assert.equal(categoryIn(list, id), 'work', id);
  assert.equal(categoryIn(after.events, 'loose'), null);
  assert.equal(categoryIn(after.memos, 'note'), null);
  assert.equal(categoryIn(after.tasks, 'in-p'), null, "a project's task follows its project");
  assert.equal(categoryIn(after.projects, 'kept'), 'exam', 'what a 세부 카테고리 holds stays with it (C37)');
  assert.equal(categoryIn(after.events, 'inExam'), 'exam');
});

test('with nothing to move a 카테고리 is deleted with no target, and its 보호 일정, 일정, and 메모 keep no 카테고리', () => {
  const d = data({ categories: [cat('old', { archived: true })], life: [life('sleep', { category: 'old' })], events: [event('e', { category: 'old' })],
    memos: [memo('m', { category: 'old' })], records: [{ id: 'rec:block:y', category: 'old' }] });
  const impact = L.deleteImpact(d, 'old');
  assert.equal(impact.movable, 0);
  assert.equal(impact.detached, 2);
  const after = applyPatch(d, L.deletePatch(d, 'old', null));
  assert.deepEqual([after.life[0].category, after.events[0].category, after.memos[0].category, after.records[0].category], [null, null, null, null]);
  assert.deepEqual(after.categories, []);
});

test('deleting a 세부 카테고리 leaves what used it in its 카테고리, or in none when it had none', () => {
  const d = data({ categories: [cat('study'), cat('exam', { parent: 'study', archived: true }), cat('loose', { sub: true, archived: true })],
    routines: [routine('r', { category: 'exam' })], projects: [project('p', { category: 'loose' })] });
  assert.deepEqual(L.subUsage(d, 'exam'), { projects: 0, tasks: 0, routines: 1 });
  const after = applyPatch(d, L.deleteSubPatch(d, 'exam'));
  assert.equal(after.routines[0].category, 'study');
  const none = applyPatch(after, L.deleteSubPatch(after, 'loose'));
  assert.equal(none.projects[0].category, null);
  assert.deepEqual(none.categories.map((c) => c.key), ['study']);
});

test('dragging puts a 카테고리 where it is dropped and writes the order of its whole list', () => {
  const list = [cat('a', { order: 0 }), cat('b', { order: 1 }), cat('c', { order: 2 })];
  const after = applyPatch(data({ categories: list }), L.moveTo('categories', list, 0, 2));
  assert.deepEqual(L.topCategories(after).map((c) => c.key), ['b', 'c', 'a']);
  const back = applyPatch(after, L.moveTo('categories', L.topCategories(after), 2, 1));
  assert.deepEqual(L.topCategories(back).map((c) => c.key), ['b', 'a', 'c']);
  assert.equal(L.moveTo('categories', list, 1, 1), null);
});

test('카테고리 정리 lists the projects and routines with no 카테고리, current ones apart from archived ones, and assigns them', () => {
  const d = data({
    categories: [cat('study')],
    projects: [project('b', { title: '나', category: null }), project('a', { title: '가', category: null, archived: true }), project('ok')],
    routines: [routine('r', { title: '다', category: null }), routine('gone', { title: '마', category: null, archived: true })],
  });
  const items = L.unresolvedItems(d);
  assert.deepEqual(items.active.map((i) => [i.kind, i.key, i.title]), [['project', 'b', '나'], ['routine', 'r', '다']]);
  assert.deepEqual(items.archived.map((i) => [i.kind, i.key]), [['project', 'a'], ['routine', 'gone']]);
  const picks = { 'project:b': 'study', 'project:a': 'study', 'routine:r': 'study', 'routine:gone': 'study' };
  const after = applyPatch(d, L.resolvePatch(d, picks));
  assert.deepEqual(L.unresolvedItems(after), { active: [], archived: [] });
  assert.equal(categoryIn(after.routines, 'gone'), 'study');
});

test('an outline icon name and its .fill form are one icon; a name outside the catalog has none', () => {
  assert.equal(catalogIcon('paintpalette'), 'paintpalette.fill');
  assert.equal(catalogIcon('paintpalette.fill'), 'paintpalette.fill');
  assert.equal(catalogIcon('pencil.fill'), 'pencil');
  assert.equal(catalogIcon('circle'), null);
});

test('a 카테고리 with no icon looks like a circle, as iOS draws it, and a 세부 카테고리 like its 카테고리', () => {
  const d = data({ categories: [cat('study'), cat('art', { icon: 'paintpalette.fill' }), cat('exam', { parent: 'study' }), cat('memo', { sub: true })] });
  assert.equal(L.categoryLook(d, 'study').icon, 'circle');
  assert.equal(L.categoryLook(d, 'exam').icon, 'circle');
  assert.equal(L.categoryLook(d, 'art').icon, 'paintpalette.fill');
  assert.equal(L.categoryLook(d, 'memo').icon, null, 'a 세부 카테고리 with no 카테고리 has no look');
  assert.equal(L.categoryLook(d, null).icon, null);
  assert.equal(d.categories.find((c) => c.key === 'study').icon, undefined, 'the circle is drawn, not stored');
});
