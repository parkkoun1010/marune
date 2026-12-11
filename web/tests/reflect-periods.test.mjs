// Reflect's periods: where each unit starts and ends, how ‹ › step, how a period is named, and that ‹ goes back only
// to periods with something in them (RF-01). Run from web/: node --test tests/reflect-periods.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { arrowNames, label, nextWith, periodOf, periodText, previousWith, shift, span } from '../app/reflect/logic/period.js';

test('a week runs Monday to Monday, and the calendar units by the calendar', () => {
  assert.deepEqual(periodOf('week', '2026-12-06'), { unit: 'week', start: '2026-11-30', end: '2026-12-07' }); // a Sunday
  assert.deepEqual(periodOf('week', '2026-12-07'), { unit: 'week', start: '2026-12-07', end: '2026-12-14' });
  assert.deepEqual(periodOf('month', '2026-12-31'), { unit: 'month', start: '2026-12-01', end: '2027-01-01' });
  assert.deepEqual(periodOf('quarter', '2026-11-15'), { unit: 'quarter', start: '2026-10-01', end: '2027-01-01' });
  assert.deepEqual(periodOf('quarter', '2026-04-01'), { unit: 'quarter', start: '2026-04-01', end: '2026-07-01' });
  assert.deepEqual(periodOf('half', '2026-06-30'), { unit: 'half', start: '2026-01-01', end: '2026-07-01' });
  assert.deepEqual(periodOf('half', '2026-07-01'), { unit: 'half', start: '2026-07-01', end: '2027-01-01' });
  assert.deepEqual(periodOf('year', '2026-12-06'), { unit: 'year', start: '2026-01-01', end: '2027-01-01' });
});

test('‹ and › step by the unit, across years', () => {
  assert.equal(shift(periodOf('week', '2027-01-01'), -1).start, '2026-12-21');
  assert.equal(shift(periodOf('month', '2027-01-15'), -1).start, '2026-12-01');
  assert.equal(shift(periodOf('quarter', '2026-11-01'), 1).start, '2027-01-01');
  assert.equal(shift(periodOf('half', '2026-03-01'), -1).start, '2025-07-01');
  assert.equal(shift(periodOf('year', '2026-03-01'), -2).start, '2024-01-01');
});

test('the period that holds now is read up to now; others whole', () => {
  const now = '2026-12-09T16:00';
  assert.deepEqual(span(periodOf('week', '2026-12-09'), now), { from: '2026-12-07T00:00', to: now, current: true });
  assert.deepEqual(span(periodOf('week', '2026-12-01'), now), { from: '2026-11-30T00:00', to: '2026-12-07T00:00', current: false });
});

test('a period is named as Reflect names it, the week up to today while it runs', () => {
  const now = '2026-12-09T16:00';
  assert.equal(label(periodOf('week', '2026-12-01'), now), '11월 30일–12월 6일');
  assert.equal(label(periodOf('week', '2026-12-15'), now), '12월 14일–20일');
  assert.equal(label(periodOf('week', '2026-12-09'), now), '12월 7일–9일');
  assert.equal(label(periodOf('week', '2026-12-07'), '2026-12-07T08:00'), '12월 7일');
  assert.equal(label(periodOf('month', '2026-12-09'), now), '2026년 12월');
  assert.equal(label(periodOf('quarter', '2026-12-09'), now), '2026년 4분기');
  assert.equal(label(periodOf('half', '2026-03-09'), now), '2026년 상반기');
  assert.equal(label(periodOf('half', '2026-12-09'), now), '2026년 하반기');
  assert.equal(label(periodOf('year', '2026-12-09'), now), '2026년');
});

test('‹ goes to the nearest earlier period that something reaches, and nowhere when nothing does', () => {
  const spans = [
    { start: '2026-11-03T09:00', end: '2026-11-03T10:00' },
    { start: '2026-11-23T23:00', end: '2026-11-24T00:00' }, // ends at midnight: stays in the 23rd's week
  ];
  const week = periodOf('week', '2026-12-09');
  assert.equal(previousWith(week, spans).start, '2026-11-23');
  assert.equal(previousWith(periodOf('week', '2026-11-23'), spans).start, '2026-11-02');
  assert.equal(previousWith(periodOf('week', '2026-11-02'), spans), null);
  assert.equal(previousWith(periodOf('month', '2026-12-09'), spans).start, '2026-11-01');
  assert.equal(previousWith(periodOf('month', '2026-11-09'), spans), null);
});

test('R5: the period that holds now says so in the same line, after a middle dot', () => {
  const now = '2026-12-09T16:00';
  assert.equal(periodText(periodOf('week', '2026-12-09'), now), '12월 7일–9일 · 진행 중');
  assert.equal(periodText(periodOf('month', '2026-12-09'), now), '2026년 12월 · 진행 중');
  assert.equal(periodText(periodOf('week', '2026-12-01'), now), '11월 30일–12월 6일');
  assert.equal(periodText(periodOf('year', '2025-03-01'), now), '2025년');
});

test('R6: the arrows step by 주, 달, 분기, 반기, and 해', () => {
  assert.deepEqual(arrowNames('week'), ['이전 주', '다음 주']);
  assert.deepEqual(arrowNames('month'), ['이전 달', '다음 달']);
  assert.deepEqual(arrowNames('quarter'), ['이전 분기', '다음 분기']);
  assert.deepEqual(arrowNames('half'), ['이전 반기', '다음 반기']);
  assert.deepEqual(arrowNames('year'), ['이전 해', '다음 해']);
});

test('R8: › goes to the nearest later period something reaches, else straight to the one that holds now', () => {
  const now = '2026-12-09T16:00';
  const spans = [
    { start: '2026-11-03T09:00', end: '2026-11-03T10:00' },
    { start: '2026-11-23T23:00', end: '2026-11-24T00:00' },
    { start: '2026-12-08T09:00', end: '2026-12-08T10:00' }, // this week: never a step of its own
  ];
  assert.equal(nextWith(periodOf('week', '2026-11-02'), spans, now).start, '2026-11-23');
  assert.equal(nextWith(periodOf('week', '2026-11-23'), spans, now).start, '2026-12-07'); // nothing between: now
  assert.equal(nextWith(periodOf('week', '2026-10-05'), spans, now).start, '2026-11-02'); // empty weeks are skipped
  assert.equal(nextWith(periodOf('month', '2026-10-01'), spans, now).start, '2026-11-01');
  assert.equal(nextWith(periodOf('month', '2026-11-01'), spans, now).start, '2026-12-01');
  // A span that runs on past the shown period reaches the next one.
  const long = [{ start: '2026-11-08T22:00', end: '2026-11-09T02:00' }];
  assert.equal(nextWith(periodOf('week', '2026-11-02'), long, now).start, '2026-11-09');
});
