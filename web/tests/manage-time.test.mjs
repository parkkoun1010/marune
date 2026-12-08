// 관리 reads a stored ISO time (UTC) by the visitor's own day and clock, here in Korea.
process.env.TZ = 'Asia/Seoul';

import test from 'node:test';
import assert from 'node:assert/strict';

const L = await import('../app/manage/logic.js');

test('a task done at 01:30 on 12월 7일 in Korea reads 12월 7일, though its UTC date is the 6th', () => {
  const iso = '2026-12-06T16:30:00.000Z';
  assert.equal(L.doneText(iso, '2026-12-07'), '12월 7일 완료');
  assert.equal(L.momentText(iso, '2026-12-07'), '12월 7일 01:30');
  assert.equal(L.momentText('2025-12-31T15:00:00.000Z', '2026-12-07'), '1월 1일 00:00', "New Year's midnight in Korea is this year");
  assert.equal(L.momentText('2025-12-30T15:00:00.000Z', '2026-12-07'), '2025년 12월 31일 00:00');
});
