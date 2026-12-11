// Today's 일 and 주 place a day's blocks as iOS's CalendarLayoutEngine (T24): blocks that overlap on screen sit side by
// side in equal columns, a group at a time, and blocks that only touch share one. Run from web/:
// node --test tests/today-views-layout.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { clampZoom, layoutColumns, minDisplayMinutes } from '../core/calendar-layout.js';
import { memoLayout } from '../core/calendar.js';

const at = (list) => Object.fromEntries(list.map((x) => [x.id, [x.column, x.columns]]));

test('a block alone takes the whole width; blocks that only touch share one column', () => {
  assert.deepEqual(at(layoutColumns([{ id: 'a', start: 540, end: 600 }])), { a: [0, 1] });
  assert.deepEqual(at(layoutColumns([{ id: 'a', start: 540, end: 600 }, { id: 'b', start: 600, end: 660 }])),
    { a: [0, 1], b: [0, 1] });
});

test('blocks that overlap split the width into columns, and the next free column is reused', () => {
  const out = layoutColumns([
    { id: 'meeting', start: 600, end: 720 },
    { id: 'study', start: 630, end: 690 },
    { id: 'call', start: 700, end: 730 },
  ]);
  // study ends at 11:30, so the call takes its column; all three are one group of two columns.
  assert.deepEqual(at(out), { meeting: [0, 2], study: [1, 2], call: [1, 2] });
});

test('a group ends where nothing runs on, and the next group starts over at one column', () => {
  const out = layoutColumns([
    { id: 'a', start: 540, end: 600 }, { id: 'b', start: 550, end: 580 }, { id: 'c', start: 560, end: 570 },
    { id: 'd', start: 600, end: 660 },
  ]);
  assert.deepEqual(at(out), { a: [0, 3], b: [1, 3], c: [2, 3], d: [0, 1] });
});

test('a block shorter than its drawn height still pushes the next one aside, as it covers it on screen', () => {
  // At 64px an hour a block is drawn at least 12px, which is 11.25 minutes.
  assert.equal(minDisplayMinutes(64), 11.25);
  const short = [{ id: 'a', start: 600, end: 605 }, { id: 'b', start: 610, end: 640 }];
  assert.deepEqual(at(layoutColumns(short, minDisplayMinutes(64))), { a: [0, 2], b: [1, 2] });
  assert.deepEqual(at(layoutColumns(short)), { a: [0, 1], b: [0, 1] });
});

test('the output is in time order, ties by end and then id, and a block is kept inside its day', () => {
  const out = layoutColumns([
    { id: 'z', start: 600, end: 660 }, { id: 'y', start: 600, end: 630 }, { id: 'x', start: 600, end: 630 },
    { id: 'late', start: 1380, end: 1500 }, { id: 'none', start: 700, end: 700 },
  ]);
  assert.deepEqual(out.map((x) => x.id), ['x', 'y', 'z', 'late']);
  assert.deepEqual(out.find((x) => x.id === 'late'), { id: 'late', start: 1380, end: 1440, column: 0, columns: 1 });
});

test('the zoom of the hours stays within 0.55 and 1.8 of their height, 1 when none is kept (T20)', () => {
  assert.equal(clampZoom(2.4), 1.8);
  assert.equal(clampZoom(0.3), 0.55);
  assert.equal(clampZoom(1.25), 1.25);
  assert.equal(clampZoom(undefined), 1);
});

test('주 lays its 메모 in lanes across all the days it scrolls through, not one week at a time (T57)', () => {
  const memos = [
    { id: 'trip', start: '2026-12-06', end: '2026-12-08' },
    { id: 'early', start: '2026-11-20', end: '2026-11-24' },
    { id: 'last', start: '2026-12-27', end: '2026-12-27' },
    { id: 'after', start: '2026-12-28', end: '2026-12-29' },
  ];
  // 35 days from Monday 11월 23일: a 메모 over a Monday keeps one bar, and one begun before the days starts at the first.
  const { bars, hidden } = memoLayout(memos, '2026-11-23', 35);
  assert.deepEqual(bars.map(({ memo, lane, start, end }) => [memo.id, lane, start, end]),
    [['early', 0, 0, 1], ['trip', 0, 13, 15], ['last', 0, 34, 34]]);
  assert.equal(hidden.length, 35);
  assert.deepEqual(memoLayout(memos, '2026-11-23').bars.map(({ memo }) => memo.id), ['early']);
});
