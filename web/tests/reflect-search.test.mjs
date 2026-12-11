// 검색 (CA-12): every typed word must be in a thing's names, case and width aside; dated things come upcoming-nearest
// first and past-newest first. 할 일, 프로젝트, and 루틴 themselves are not found, as on iOS (D42); plans pushed out and
// 보호 일정 are not found either. Run from web/: node --test tests/reflect-search.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { buildIndex, search } from '../app/reflect/logic/search.js';
import { at, event, example, plan, withPlan } from './reflect-fixture.mjs';

const NOW = at(2, '16:00'); // Wednesday 16:00

test('nothing typed finds nothing to show', () => {
  assert.equal(search(buildIndex(example(), NOW), '   ', NOW), null);
});

test('every word must be in the names: title, project, or 카테고리', () => {
  const index = buildIndex(example(), NOW);
  const found = search(index, '운동 건강', NOW);
  assert.ok(found.upcoming.length > 0 && found.upcoming.every((e) => e.title === '운동'));
  assert.deepEqual(Object.keys(found), ['upcoming', 'past']);
  assert.equal(search(index, '운동 학업', NOW).upcoming.length, 0);
});

test('upcoming comes nearest first and past newest first, split at now', () => {
  const found = search(buildIndex(example(), NOW), '운동', NOW);
  // 운동 is Mon, Wed, Fri 19:00: Mon is past, Wed and Fri are to come.
  assert.deepEqual(found.upcoming.map((e) => e.start), [at(2, '19:00'), at(4, '19:00')]);
  assert.deepEqual(found.past.map((e) => e.start), [at(0, '19:00')]);
  const english = search(buildIndex(example(), NOW), '영어', NOW);
  assert.deepEqual(english.past.map((e) => e.start), [at(2, '08:00'), at(1, '08:00'), at(0, '08:00')]);
});

test('case and width do not matter, and an 일정 is found by its place', () => {
  let data = example();
  data = { ...data, events: [event('e1', 'API 스터디', at(3, '10:00'), at(3, '11:00'), { location: '중앙도서관 3층' })] };
  const index = buildIndex(data, NOW);
  assert.deepEqual(search(index, 'ａｐｉ', NOW).upcoming.map((e) => e.id), ['e1']);
  assert.deepEqual(search(index, '도서관', NOW).upcoming.map((e) => e.id), ['e1']);
});

test('a plan pushed out is not found, and 보호 일정 never are', () => {
  let data = example();
  const p = plan(data, 'exercise', 4, '19:00');
  data = withPlan(data, p.id, { state: 'pushed', by: 'e9' });
  const found = search(buildIndex(data, NOW), '운동', NOW);
  assert.ok(!found.upcoming.some((e) => e.id === p.id));
  const sleep = search(buildIndex(data, NOW), '수업', NOW);
  assert.equal(sleep.upcoming.length + sleep.past.length, 0);
});

test('a 메모 lasts through its last day', () => {
  let data = example();
  data = { ...data, memos: [{ id: 'm1', title: '시험 기간', start: '2026-12-08', end: '2026-12-09', category: null }] };
  const found = search(buildIndex(data, NOW), '시험', NOW);
  assert.deepEqual(found.upcoming.map((e) => e.id), ['m1']); // still Wednesday, its last day
  assert.deepEqual(search(buildIndex(data, at(3, '00:00')), '시험', at(3, '00:00')).past.map((e) => e.id), ['m1']);
});

test('D42: 할 일, 프로젝트, and 루틴 themselves are not found, only their blocks', () => {
  let data = example();
  const task = { id: 't1', title: '보고서 마감 확인', notes: '', project: null, category: 'study', status: 'todo', critical: false, estimate: 60, due: null, doneAt: null, order: 9, createdAt: '2026-12-01T00:00:00.000Z' };
  data = { ...data, tasks: data.tasks.concat([task]) };
  const index = buildIndex(data, NOW);
  assert.ok(index.every((e) => ['plan', 'event', 'memo'].includes(e.type)));
  const found = search(index, '보고서', NOW);
  assert.equal(found.upcoming.length + found.past.length, 0);
  // 팀 프로젝트's blocks are found by the project's name.
  assert.ok(search(index, '팀 프로젝트', NOW).upcoming.length > 0);
});

test('D44: a result shows its kind on its 카테고리 tile, as Today, a placed 할 일 as an 일정 and a 메모 with its note', async () => {
  const { resultIcon } = await import('../app/reflect/logic/search.js');
  const { rowIcon } = await import('../app/reflect/logic/today.js');
  assert.deepEqual(resultIcon({ type: 'event' }, null), rowIcon({ type: 'event' }, null));
  assert.deepEqual(resultIcon({ type: 'memo' }, '#4C9A6B'), { ...rowIcon({ type: 'event' }, '#4C9A6B'), icon: 'memo' });
  assert.deepEqual(resultIcon({ type: 'plan', kind: 'routine', source: 'usual' }, null), rowIcon({ type: 'plan', itemKind: 'routine' }, null));
  assert.deepEqual(resultIcon({ type: 'plan', kind: 'task', source: 'balance' }, null), rowIcon({ type: 'plan', itemKind: 'task' }, null));
  assert.deepEqual(resultIcon({ type: 'plan', kind: 'task', source: 'user' }, null), rowIcon({ type: 'event' }, null));
  const index = buildIndex(example(), NOW);
  assert.ok(index.filter((e) => e.type === 'plan').every((e) => typeof e.source === 'string'));
});
