// 시작 알림 (CA-13): off until a choice is picked; 일정 and 할 일과 루틴 by their own lead, 메모 at 9시 of its day or the
// day before; nothing for a block with a record or a plan pushed out; the nearest first. Run from web/:
// node --test tests/reflect-alerts.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { alertsBetween, spoken, stillDue } from '../app/reflect/logic/alerts.js';
import { at, event, example, plan, recordOf, withPlan } from './reflect-fixture.mjs';

const OFF = { event: null, plan: null, memo: null };
const FROM = at(0, '07:00'), TO = at(7, '00:00');

test('with every choice 없음 nothing alerts', () => {
  let data = example();
  data = { ...data, events: [event('e1', '면접', at(1, '10:00'), at(1, '11:00'))], memos: [{ id: 'm1', title: '시험', start: '2026-12-08', end: '2026-12-08', category: null }] };
  assert.deepEqual(alertsBetween(data, OFF, FROM, TO), []);
});

test('할 일과 루틴 alert their lead before the start, named and timed as iOS words them', () => {
  const alerts = alertsBetween(example(), { ...OFF, plan: 10 }, FROM, TO);
  const first = alerts[0];
  assert.deepEqual(first, { tag: `plan:${plan(example(), 'english', 0, '08:00').id}`, at: at(0, '07:50'), start: at(0, '08:00'), title: '영어', body: '오전 8:00 시작' });
  const exercise = alerts.find((a) => a.title === '운동');
  assert.equal(exercise.at, at(0, '18:50'));
  assert.equal(exercise.body, '오후 7:00 시작');
  // 20 plans in the week, all after Monday 07:00.
  assert.equal(alerts.length, 20);
});

test('an 일정 names its start and place; 시작할 때 is at the start', () => {
  let data = example();
  data = { ...data, events: [event('e1', '면접', at(1, '13:30'), at(1, '14:30'), { location: '본관 201호' })] };
  assert.deepEqual(alertsBetween(data, { ...OFF, event: 0 }, FROM, TO), [
    { tag: 'event:e1', at: at(1, '13:30'), start: at(1, '13:30'), title: '면접', body: '오후 1:30 시작, 본관 201호' },
  ]);
});

test('a 메모 alerts at 9시 of its first day or the day before', () => {
  let data = example();
  data = { ...data, memos: [{ id: 'm1', title: '시험 기간', start: '2026-12-09', end: '2026-12-11', category: null }] };
  const same = alertsBetween(data, { ...OFF, memo: 'sameDay9' }, FROM, TO);
  assert.deepEqual(same.map((a) => [a.at, a.body]), [['2026-12-09T09:00', '12월 9일부터 12월 11일까지']]);
  const before = alertsBetween(data, { ...OFF, memo: 'dayBefore9' }, FROM, TO);
  assert.equal(before[0].at, '2026-12-08T09:00');
});

test('a block with a record, or a plan pushed out, alerts nothing', () => {
  let data = example();
  const mon = plan(data, 'exercise', 0, '19:00'), wed = plan(data, 'exercise', 2, '19:00');
  data = withPlan({ ...data, records: [recordOf(data, mon, 'done')] }, wed.id, { state: 'pushed', by: 'e1' });
  const titles = alertsBetween(data, { ...OFF, plan: 0 }, FROM, TO).filter((a) => a.title === '운동');
  assert.deepEqual(titles.map((a) => a.start), [at(4, '19:00')]);
});

test('only alerts after `from` and up to `to` come, nearest first', () => {
  const alerts = alertsBetween(example(), { ...OFF, plan: 0 }, at(2, '16:00'), at(2, '23:59'));
  assert.deepEqual(alerts.map((a) => [a.title, a.at]), [['운동', at(2, '19:00')], ['독서', at(2, '21:00')]]);
});

test('an alert missed while the app was closed still shows until a little after its start', () => {
  const alert = { tag: 'plan:x', at: at(0, '18:50'), start: at(0, '19:00') };
  assert.equal(stillDue(alert, at(0, '19:04')), true);
  assert.equal(stillDue(alert, at(0, '19:05')), false);
  const memo = { tag: 'memo:m', at: '2026-12-08T09:00', start: '2026-12-09T00:00' };
  assert.equal(stillDue(memo, '2026-12-09T20:00'), true);
  assert.equal(stillDue(memo, '2026-12-10T08:00'), false);
});

test('the start is spoken on a 12-hour clock', () => {
  assert.equal(spoken('2026-12-07T00:05'), '오전 12:05');
  assert.equal(spoken('2026-12-07T12:00'), '오후 12:00');
  assert.equal(spoken('2026-12-07T23:30'), '오후 11:30');
});
