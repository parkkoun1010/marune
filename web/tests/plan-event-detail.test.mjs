// 일정 상세 as iOS's ScheduleBlockDetailView (CA-02, CA-03), on the preset's week of 2026-12-07: the time editor keeps
// the length when the start moves and ends on the next day when it must, the words it shows, and what saving does:
// the 일정 alone, the plans under it staying where they are (D12).

import test from 'node:test';
import assert from 'node:assert/strict';
import * as PRESET from '../demo/preset.js';
import { fromPreset } from '../core/model.js';
import { stamp } from '../core/time.js';
import { saveEvent, stampWeek } from '../core/week.js';
import { canChangeTime, changeText, dateText, draftTimes, moveStart, overlapText, runTime, timeChange, timeDraft } from '../app/plan/logic/event.js';

const WEEK = '2026-12-07';
const at = (day, hhmm) => stamp(WEEK, day * 1440 + Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3)));
const MON7 = at(0, '07:00');
const event = (id, title, start, end) => ({ id, title, start, end, category: null, project: null, location: '', notes: '' });

function withEvents(...events) {
  let data = fromPreset(PRESET, WEEK, '2026-12-06T00:00:00.000Z');
  data.weeks = [stampWeek(data, WEEK, '2026-12-06T00:00:00.000Z')];
  for (const e of events) {
    const { put } = saveEvent(data, e, MON7).patch;
    data = { ...data, events: [...data.events.filter((x) => x.id !== e.id), ...put.events], weeks: put.weeks.length ? put.weeks : data.weeks };
  }
  return data;
}

test('the draft holds the day and the minutes, and moving the start keeps the length (iOS moveStart)', () => {
  const draft = timeDraft(event('e1', '약속', at(1, '19:30'), at(1, '20:30')));
  assert.deepEqual(draft, { day: '2026-12-08', start: 1170, end: 1230 });
  assert.deepEqual(moveStart(draft, 1200), { day: '2026-12-08', start: 1200, end: 1260 });
  // Past midnight the end comes round the clock.
  assert.deepEqual(moveStart({ day: '2026-12-08', start: 1320, end: 1380 }, 1410), { day: '2026-12-08', start: 1410, end: 30 });
});

test('an end not after the start is on the next day, and a draft with no day gives no times', () => {
  assert.deepEqual(draftTimes({ day: '2026-12-08', start: 1170, end: 1230 }), { start: '2026-12-08T19:30', end: '2026-12-08T20:30' });
  assert.deepEqual(draftTimes({ day: '2026-12-08', start: 1410, end: 30 }), { start: '2026-12-08T23:30', end: '2026-12-09T00:30' });
  assert.deepEqual(draftTimes({ day: '2026-12-08', start: 600, end: 600 }), { start: '2026-12-08T10:00', end: '2026-12-09T10:00' });
  assert.equal(draftTimes({ day: '', start: 600, end: 660 }), null);
});

test('바뀔 시간 reads as iOS: 12-hour times, and 다음 날 before an end on the next day', () => {
  // As Swift's .dateTime.month().day().weekday(.abbreviated) and .hour().minute() print them in ko_KR (measured 2026-12-09).
  assert.equal(changeText({ start: '2026-12-08T19:30', end: '2026-12-08T20:30' }), '12월 8일 (화) 오후 7:30–오후 8:30');
  assert.equal(changeText({ start: '2026-12-08T23:30', end: '2026-12-09T00:30' }), '12월 8일 (화) 오후 11:30–다음 날 오전 12:30');
  assert.equal(changeText({ start: '2026-12-13T00:05', end: '2026-12-13T12:00' }), '12월 13일 (일) 오전 12:05–오후 12:00');
});

test('날짜 reads one day, or the first and the last', () => {
  assert.equal(dateText(event('e1', '약속', at(1, '19:30'), at(1, '20:30'))), '2026년 12월 8일');
  assert.equal(dateText(event('e1', '여행', at(4, '18:00'), at(6, '12:00'))), '2026년 12월 11일 – 2026년 12월 13일');
});

test('the time takes a pencil only before the 일정 starts and while it has no record', () => {
  const e = event('e1', '약속', at(1, '19:30'), at(1, '20:30'));
  assert.equal(canChangeTime(e, null, MON7), true);
  assert.equal(canChangeTime(e, { status: 'done', minutes: null }, MON7), false);
  assert.equal(canChangeTime(e, null, at(1, '19:30')), false);
});

test('saving a new time refuses one before now and one over another 일정, in iOS words', () => {
  const e1 = event('e1', '약속', at(1, '19:30'), at(1, '20:30'));
  const data = withEvents(e1, event('e2', '회의', at(2, '10:00'), at(2, '11:00')));
  assert.deepEqual(timeChange(data, e1, { start: at(1, '09:00'), end: at(1, '10:00') }, at(1, '12:00')),
    { refusal: '지금보다 이른 시간으로는 옮길 수 없어요.' });
  assert.deepEqual(timeChange(data, e1, { start: at(2, '10:30'), end: at(2, '11:30') }, MON7),
    { refusal: '그 시간에는 이미 정해진 일정이 있어요. 다른 시간을 골라 주세요.' });
});

test('a new time over a 보호 일정 and a plan asks first with both, and the plans stay where they are (D12)', () => {
  const e1 = event('e1', '약속', at(1, '19:30'), at(1, '20:30'));
  const data = withEvents(e1);
  const moved = { start: at(2, '18:30'), end: at(2, '19:30') };
  const out = timeChange(data, e1, moved, MON7);
  assert.equal(overlapText(out.review),
    '겹치는 보호 일정: 저녁 18:00–19:00\n바꾸면 이 시간에는 이 일정이 먼저예요.\n겹치는 계획: 운동\n겹치는 계획은 계획 세우기에서 조정할 수 있어요.');
  assert.deepEqual(timeChange(data, e1, moved, MON7, out.review), { patch: { put: { events: [{ ...e1, ...moved }] } } });

  const free = timeChange(data, e1, { start: at(1, '20:00'), end: at(1, '21:00') }, MON7);
  assert.equal(free.review, undefined);
  assert.deepEqual(free.patch, { put: { events: [{ ...e1, start: at(1, '20:00'), end: at(1, '21:00') }] } });
});

test('실행 시간 reads as iOS', () => {
  assert.equal(runTime(45), '45분');
  assert.equal(runTime(60), '1시간 0분');
  assert.equal(runTime(135), '2시간 15분');
});
