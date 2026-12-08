// Reflect's periods: where each unit starts and ends, how ‹ › step, how a period is named, and that ‹ goes back only
// to periods with something in them (RF-01). Run from web/: node --test tests/reflect-periods.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { label, periodOf, previousWith, shift, span } from '../app/reflect/logic/period.js';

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
