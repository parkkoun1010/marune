// 검색 (CA-12): every typed word must be in a thing's names, case and width aside; dated things come upcoming-nearest
// first and past-newest first; 할 일, 프로젝트, and 루틴 rank a title that starts with the query first. Plans pushed out
// and 보호 일정 are not found. Run from web/: node --test tests/reflect-search.test.mjs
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
  assert.deepEqual(found.items.map((e) => e.id), ['exercise']);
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
  assert.equal(sleep.upcoming.length + sleep.past.length + sleep.items.length, 0);
});

test('a 메모 lasts through its last day', () => {
  let data = example();
  data = { ...data, memos: [{ id: 'm1', title: '시험 기간', start: '2026-12-08', end: '2026-12-09', category: null }] };
  const found = search(buildIndex(data, NOW), '시험', NOW);
  assert.deepEqual(found.upcoming.map((e) => e.id), ['m1']); // still Wednesday, its last day
  assert.deepEqual(search(buildIndex(data, at(3, '00:00')), '시험', at(3, '00:00')).past.map((e) => e.id), ['m1']);
});

test('items rank a title starting with the query, then a title holding it, then another name; open before done', () => {
  let data = example();
  const task = (id, title, extra = {}) => ({ id, title, notes: '', project: null, category: 'study', status: 'todo', critical: false, estimate: 60, due: null, doneAt: null, order: 9, createdAt: '2026-12-01T00:00:00.000Z', ...extra });
  data = { ...data, tasks: data.tasks.concat([task('t1', '보고서 마감 확인'), task('t2', '최종 보고서'), task('t3', '보고서 초안', { status: 'done' })]) };
  const items = search(buildIndex(data, NOW), '보고서', NOW).items.map((e) => e.title);
  // 보고서 정리 (preset, in 팀 프로젝트) and 보고서 마감 확인 start with it; 보고서 초안 does too but is done; 최종 보고서 holds it.
  assert.deepEqual(items, ['보고서 마감 확인', '보고서 정리', '보고서 초안', '최종 보고서']);
  // A 카테고리 name finds what is in it, and a title holding more of the words comes first.
  const study = search(buildIndex(data, NOW), '학업', NOW).items;
  assert.ok(study.some((e) => e.id === 'team') && study.some((e) => e.id === 't1'));
  assert.equal(search(buildIndex(data, NOW), '팀 학업', NOW).items[0].id, 'team');
});
