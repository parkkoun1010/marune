// The day groups of a 보호 일정's times, as iOS's first run keeps them (start-logic.js), which the 보호 일정 editor uses.
// The web's first run has no Iru conversation (S3–S22). Run from web/: node --test tests/settings-start.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import * as S from '../app/manage/start-logic.js';

const H = (hh, mm = 0) => hh * 60 + mm;

test('sleep\'s 평일/주말 are 일–목 and 금·토 nights; other times\' are 평일 and 주말', () => {
  const split = S.selectMode(S.dayPattern(H(23), H(7), { complete: true, sleep: true }), 'weekdayWeekend');
  assert.deepEqual(split.rows.map((r) => r.days), [[6, 0, 1, 2, 3], [4, 5]]);
  assert.deepEqual(split.rows.map((r) => S.rowTitle(split, r)), ['일·월·화·수·목', '금·토']);
  const other = S.selectMode(S.dayPattern(H(9), H(10)), 'weekdayWeekend');
  assert.deepEqual(other.rows.map((r) => [r.days, S.rowTitle(other, r)]), [[[0, 1, 2, 3, 4], '평일'], [[5, 6], '주말']]);
});

test('a 요일별 지정 row added takes the first day left and the last row\'s times', () => {
  let p = S.selectMode(S.dayPattern(H(9), H(10)), 'custom');
  p.rows[0].days = [0, 2];
  p.rows[0].start = H(10);
  p = S.addRow(p);
  assert.deepEqual(p.rows[1].days, [1]);
  assert.equal(p.rows[1].start, H(10));
  assert.deepEqual(S.unassigned(p), [3, 4, 5, 6]);
});
