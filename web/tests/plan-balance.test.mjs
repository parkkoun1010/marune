// What Plan's 이번 주 card says, as iOS's WeekBalancePlanCard.swift and WeekBalanceAppliedNotice.
// Run from web/: node --test tests/plan-balance.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { emptyData } from '../core/model.js';
import { appliedNotice, fell, pushedTitle, undoFailure, weekMark } from '../app/plan/logic/balance.js';

const titles = { read: '독서', gym: '운동', team: '팀 발표', sns: 'SNS' };
const piece = (item, day, o = {}) => ({ item, day, start: 1080, end: 1140, cut: null, removed: [], ...o });
const cut = (item, day, start, end) => ({ item: null, day, start, end, cut: { item, start, end, length: 120 }, removed: [] });

test('the applied card names what went in by day, with 을 or 를 by the last syllable', () => {
  assert.deepEqual(appliedNotice([{ moves: [piece('read', 0)] }], titles), { title: '월요일에 독서를 넣었어요', detail: null });
  assert.equal(appliedNotice([{ moves: [piece('read', 2)] }, { moves: [piece('read', 0)] }, { moves: [piece('gym', 4)] }], titles).title,
    '월·수요일에 독서, 금요일에 운동을 넣었어요');
  assert.equal(appliedNotice([{ moves: [piece('team', 6)] }], titles).title, '일요일에 팀 발표를 넣었어요');
});

test('what was cut or taken back goes on the second line; with nothing put in, the first cut is the title', () => {
  assert.deepEqual(appliedNotice([{ moves: [piece('read', 1, { removed: [3, 4] })] }, { moves: [cut('sns', 3, 600, 630)] }], titles),
    { title: '화요일에 독서를 넣었어요', detail: 'SNS는 목요일에 30분 줄었어요 · 앞선 제안 2개를 뺐어요' });
  assert.deepEqual(appliedNotice([{ moves: [cut('gym', 0, 600, 660)] }, { moves: [cut('sns', 1, 600, 630)] }], titles),
    { title: '운동은 월요일에 1시간 줄었어요', detail: 'SNS는 화요일에 30분 줄었어요' });
  assert.deepEqual(appliedNotice([{ moves: [{ item: null, day: 0, cut: null, removed: [1] }] }], titles),
    { title: '이번 주를 맞췄어요', detail: '앞선 제안 1개를 뺐어요' });
});

test('the pushed-out card names the day when one day of 일정 pushed them all, with no period', () => {
  const events = [
    { id: 'sat', start: '2026-12-12T10:00', end: '2026-12-12T18:00' },
    { id: 'sat2', start: '2026-12-12T19:00', end: '2026-12-12T21:00' },
    { id: 'mon', start: '2026-12-07T09:00', end: '2026-12-07T10:00' },
  ];
  assert.equal(pushedTitle([{ by: 'sat' }, { by: 'sat2' }], events), '토요일 일정으로 계획 2개가 빠졌어요');
  assert.equal(pushedTitle([{ by: 'sat' }, { by: 'mon' }, { by: 'mon' }], events), '일정으로 계획 3개가 빠졌어요');
  assert.equal(pushedTitle([{ by: 'gone' }], events), '일정으로 계획 1개가 빠졌어요');
});

test('what fell is per 카테고리 in the order of the bars, one with no bar last', () => {
  const bars = [{ id: 'music', name: '음악' }, { id: 'health', name: '건강' }];
  const pushed = [
    { category: 'none', start: 600, end: 660 }, { category: 'health', start: 600, end: 720 },
    { category: 'music', start: 600, end: 840 }, { category: 'music', start: 900, end: 990 },
  ];
  assert.equal(fell(pushed, bars), '음악 5시간 30분, 건강 2시간, 카테고리 없음 1시간');
});

test('되돌리기 that fails says why in iOS words, and the card stays', () => {
  assert.equal(undoFailure('changed'), '그사이 이번 주가 바뀌어서 되돌리지 못했어요');
  assert.equal(undoFailure('recorded'), '그사이 이번 주가 바뀌어서 되돌리지 못했어요');
  assert.equal(undoFailure('empty'), '되돌리지 못했어요. 다시 해 주세요.');
  assert.equal(undoFailure(undefined), '되돌리지 못했어요. 다시 해 주세요.');
});

test('the applied card is kept while this week, its plans and 일정, has not changed', () => {
  const data = emptyData();
  data.weeks = [{ week: '2026-12-07', usual: { slots: [] }, plans: [], stampedAt: 'x' }];
  data.events = [{ id: 'e', title: '약속', start: '2026-12-08T10:00', end: '2026-12-08T11:00', category: null, project: null, location: '', notes: '' }];
  const mark = weekMark(data, '2026-12-07');
  const later = { ...data, events: [...data.events, { ...data.events[0], id: 'f', start: '2026-12-15T10:00', end: '2026-12-15T11:00' }] };
  assert.equal(weekMark(later, '2026-12-07'), mark);
  assert.notEqual(weekMark({ ...data, events: [] }, '2026-12-07'), mark);
  assert.notEqual(weekMark({ ...data, weeks: [{ ...data.weeks[0], plans: [{ id: 'p' }] }] }, '2026-12-07'), mark);
});
