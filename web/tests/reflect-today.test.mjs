// Today (NW-02, NW-03, RP-05): the day's rows by time with its 보호 일정, where 지금 goes, what runs now, how each block
// stands, and the time a 일부 or 못 함 left on a 할 일 or 프로젝트 block. Run from web/: node --test tests/reflect-today.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { saveEvent } from '../core/week.js';
import { dayModel, partialPick } from '../app/reflect/logic/today.js';
import { at, event, example, plan, recordOf } from './reflect-fixture.mjs';

const WED = '2026-12-09';

test('the day lists its plans, 일정, and 보호 일정 by time, and 지금 goes before the first that has not ended', () => {
  const day = dayModel(example(), WED, at(2, '16:00'));
  const titles = day.rows.map((r) => r.title);
  assert.deepEqual(titles.slice(0, 6), ['잠', '아침', '영어', '통학', '수업', '점심']);
  // 과제 15:00–17:00 runs at 16:00: it is the first row that has not ended, and the only one that runs.
  assert.equal(day.rows[day.marker].title, '과제');
  assert.deepEqual(day.rows.filter((r) => r.running).map((r) => r.title), ['과제']);
  // No card of what runs or comes next above the list (T10, as iOS).
  assert.ok(!('current' in day) && !('next' in day));
});

test('a block that ended with no record is 기록 없음; one to come is 예정; a record decides the rest', () => {
  let data = example();
  data = { ...data, records: [recordOf(data, plan(data, 'english', 2, '08:00'), 'partial', 20)] };
  const rows = dayModel(data, WED, at(2, '16:00')).rows.filter((r) => r.type === 'plan');
  const state = Object.fromEntries(rows.map((r) => [r.title, r.state]));
  assert.deepEqual(state, { 영어: 'partial', 과제: 'scheduled', 운동: 'scheduled', 독서: 'scheduled' });
  assert.equal(dayModel(data, WED, at(2, '22:30')).rows.find((r) => r.title === '독서').state, 'unknown');
});

test('a block takes a record once it has ended, not while it runs (D30, as iOS)', () => {
  const recordable = (time) => Object.fromEntries(dayModel(example(), WED, at(2, time)).rows
    .filter((r) => r.type === 'plan').map((r) => [r.title, r.recordable]));
  // 과제 15:00–17:00 runs at 16:00; it ended at 17:00.
  assert.deepEqual(recordable('16:00'), { 영어: true, 과제: false, 운동: false, 독서: false });
  assert.equal(recordable('17:00')['과제'], true);
});

test('일부 offers 5분 steps up to the plan, keeps a recorded 일부 off the step, and starts from it (D32, as iOS)', () => {
  assert.deepEqual(partialPick({ minutes: 30, record: null }), { options: [5, 10, 15, 20, 25, 30], selected: 5 });
  assert.deepEqual(partialPick({ minutes: 30, record: { status: 'partial', minutes: 12 } }),
    { options: [5, 10, 12, 15, 20, 25, 30], selected: 12 });
  // A recorded length past the plan, or a 완료's, is not offered: the sheet starts at 5분.
  assert.deepEqual(partialPick({ minutes: 30, record: { status: 'partial', minutes: 40 } }), { options: [5, 10, 15, 20, 25, 30], selected: 5 });
  assert.equal(partialPick({ minutes: 30, record: { status: 'done', minutes: 20 } }).selected, 5);
  // A block shorter than 5분 offers no 일부.
  assert.deepEqual(partialPick({ minutes: 4, record: null }), { options: [], selected: null });
});

test('free time of 30분 or more shows before the next row', () => {
  const rows = dayModel(example(), WED, at(2, '16:00')).rows;
  // Wednesday: 저녁 ends 19:00 and 운동 starts 19:00 (no gap); 20:00–21:00 is 자유 in the 보통 주 but nothing stands there.
  const reading = rows.find((r) => r.title === '독서');
  assert.equal(reading.gapBefore, 60);
  assert.equal(rows.find((r) => r.title === '운동').gapBefore, 0);
});

test('일부 or 못 함 on a 프로젝트 block leaves its unused time; a routine or an 일정 leaves none', () => {
  let data = example();
  data = {
    ...data,
    events: [event('e1', '스터디', at(2, '10:00'), at(2, '11:00'))],
    records: [
      recordOf(data, plan(data, 'assignment', 2, '15:00'), 'partial', 45),
      recordOf(data, plan(data, 'english', 2, '08:00'), 'missed'),
      { id: 'rec:event:e1', ref: { kind: 'event', id: 'e1' }, date: WED, status: 'missed', minutes: null, task: null, title: '스터디', category: null, item: null, start: at(2, '10:00'), end: at(2, '11:00'), at: '2026-12-09T02:00:00.000Z' },
    ],
  };
  const rows = dayModel(data, WED, at(2, '18:00')).rows;
  const unused = Object.fromEntries(rows.filter((r) => r.type !== 'life').map((r) => [r.title, r.unused]));
  assert.equal(unused['과제'], 120 - 45);
  assert.equal(unused['영어'], 0);
  assert.equal(unused['스터디'], 0);
});

test('the 메모 of a day are those whose dates hold it', () => {
  let data = example();
  data = { ...data, memos: [{ id: 'm1', title: '시험 기간', start: '2026-12-08', end: '2026-12-10', category: null }, { id: 'm2', title: '휴가', start: '2026-12-12', end: '2026-12-13', category: null }] };
  assert.deepEqual(dayModel(data, WED, at(2, '16:00')).memos.map((m) => m.id), ['m1']);
});

test('a plan an 일정 pushed out is not in the day: only planned blocks are listed (T13, as iOS)', () => {
  let data = example();
  const out = saveEvent(data, event('e1', '병원', at(2, '18:30'), at(2, '20:00')), at(2, '07:00'));
  data = { ...data, events: [...data.events, ...out.patch.put.events], weeks: out.patch.put.weeks };
  assert.ok(data.weeks[0].plans.some((p) => p.state === 'pushed' && p.by === 'e1'));
  const rows = dayModel(data, WED, at(2, '16:00')).rows;
  assert.ok(!rows.some((r) => r.title === '운동'));
  assert.ok(rows.some((r) => r.type === 'event' && r.title === '병원'));
});

test('a 보호 일정 row keeps its 카테고리, which colors its icon', () => {
  let data = example();
  data = { ...data, life: data.life.map((f) => (f.title === '잠' ? { ...f, category: 'c-rest' } : f)) };
  const rows = dayModel(data, WED, at(2, '16:00')).rows.filter((r) => r.type === 'life' && r.title === '잠');
  assert.ok(rows.length > 0 && rows.every((r) => r.category === 'c-rest'));
});
