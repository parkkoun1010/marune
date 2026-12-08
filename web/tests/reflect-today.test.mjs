// Today (NW-02, NW-03, RP-05): the day's rows by time with its 보호 일정, where 지금 goes, what runs and what is next,
// how each block stands, the time a 일부 or 못 함 left on a 할 일 or 프로젝트 block, and earlier days' blocks with no
// record. Run from web/: node --test tests/reflect-today.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { saveEvent } from '../core/week.js';
import { dayModel, waiting } from '../app/reflect/logic/today.js';
import { at, event, example, plan, recordOf } from './reflect-fixture.mjs';

const WED = '2026-12-09';

test('the day lists its plans, 일정, and 보호 일정 by time, and 지금 goes before the first that has not ended', () => {
  const day = dayModel(example(), WED, at(2, '16:00'));
  const titles = day.rows.map((r) => r.title);
  assert.deepEqual(titles.slice(0, 6), ['잠', '아침', '영어', '통학', '수업', '점심']);
  // 과제 15:00–17:00 runs at 16:00: it is the first row that has not ended.
  assert.equal(day.rows[day.marker].title, '과제');
  assert.deepEqual(day.current.map((r) => r.title), ['과제']);
  assert.equal(day.next.title, '운동');
});

test('a block that ended with no record is 기록 없음; one to come is 예정; a record decides the rest', () => {
  let data = example();
  data = { ...data, records: [recordOf(data, plan(data, 'english', 2, '08:00'), 'partial', 20)] };
  const rows = dayModel(data, WED, at(2, '16:00')).rows.filter((r) => r.type === 'plan');
  const state = Object.fromEntries(rows.map((r) => [r.title, r.state]));
  assert.deepEqual(state, { 영어: 'partial', 과제: 'scheduled', 운동: 'scheduled', 독서: 'scheduled' });
  assert.equal(dayModel(data, WED, at(2, '22:30')).rows.find((r) => r.title === '독서').state, 'unknown');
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

test('earlier days list what ended with no record, the latest day first; a recorded block is not waiting', () => {
  let data = example();
  data = { ...data, records: [recordOf(data, plan(data, 'english', 0, '08:00'), 'done')] };
  const list = waiting(data, WED, at(2, '16:00'));
  assert.deepEqual(list.map((d) => d.date), ['2026-12-08', '2026-12-07']);
  assert.deepEqual(list[0].rows.map((r) => r.title), ['영어', '팀 프로젝트', '기타']);
  assert.deepEqual(list[1].rows.map((r) => r.title), ['과제', '운동']);
});

test('the 메모 of a day are those whose dates hold it', () => {
  let data = example();
  data = { ...data, memos: [{ id: 'm1', title: '시험 기간', start: '2026-12-08', end: '2026-12-10', category: null }, { id: 'm2', title: '휴가', start: '2026-12-12', end: '2026-12-13', category: null }] };
  assert.deepEqual(dayModel(data, WED, at(2, '16:00')).memos.map((m) => m.id), ['m1']);
});

test('a plan an 일정 pushed out shows at its time as 빠진 계획, named by the 일정, with no record to take', () => {
  let data = example();
  const out = saveEvent(data, event('e1', '병원', at(2, '18:30'), at(2, '20:00')), at(2, '07:00'));
  data = { ...data, events: [...data.events, ...out.patch.put.events], weeks: out.patch.put.weeks };
  const rows = dayModel(data, WED, at(2, '16:00')).rows;
  const pushed = rows.filter((r) => r.type === 'pushed');
  assert.deepEqual(pushed.map((r) => [r.title, r.start, r.by]), [['운동', at(2, '19:00'), '병원']]);
  assert.ok(!rows.some((r) => r.type === 'plan' && r.title === '운동'));
  assert.ok(rows.some((r) => r.type === 'event' && r.title === '병원'));
});
