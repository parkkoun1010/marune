// Today's 일 and 주 edited in place, as iOS's CalendarGridEditor, CalendarGridDrag and ScheduleBlockTimeChange with
// overlapRule .allow (CA-11, T39, T42–T46, T48–T53, T56), on the preset's week of 2026-12-07 at Tuesday 10:00.

import test from 'node:test';
import assert from 'node:assert/strict';
import * as PRESET from '../demo/preset.js';
import { fromPreset, recordId } from '../core/model.js';
import { stamp } from '../core/time.js';
import { findPlan, stampWeek } from '../core/week.js';
import { overlapText } from '../app/plan/logic/event.js';
import { timelineDays } from '../app/plan/logic/timeline.js';
import { blockMenu, blockTimes, cancelBlock, dragInterval, dropBlock, duplicateBlock, liftRefusal, newInterval, noticeText } from '../app/plan/logic/drag.js';

const WEEK = '2026-12-07';
const day = (n) => stamp(WEEK, n * 1440).slice(0, 10);
const at = (n, hhmm) => stamp(WEEK, n * 1440 + Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3)));
const NOW = at(1, '10:00');
const event = (id, title, start, end) => ({ id, title, start, end, category: null, project: null, location: '', notes: '' });
// 산책, a 유동 보호 일정 on Sunday 14:00–18:00 that needs 2 hours in one stretch.
const WALK = { id: 'walk', title: '산책', days: [6], start: 840, end: 1080, need: 120, from: null, to: null, travelBefore: 0, travelAfter: 0, category: null, project: null };
const MEET = event('meet', '회의', at(2, '20:00'), at(2, '21:00'));
const DATE = event('date', '약속', at(3, '20:00'), at(3, '21:00'));
// 대학 과제 (due Wednesday 23:59) placed by hand on Tuesday 20:00–21:00.
const HAND = { id: `${WEEK}:hand`, item: 'homework', day: 1, start: 1200, end: 1260, source: 'user', slot: null, task: 'homework', state: 'planned', by: null, pinned: true };

function week() {
  const data = fromPreset(PRESET, WEEK, '2026-12-06T00:00:00.000Z');
  const doc = stampWeek(data, WEEK, '2026-12-06T00:00:00.000Z');
  return { ...data, life: [...data.life, WALK], events: [MEET, DATE], weeks: [{ ...doc, plans: [...doc.plans, HAND] }] };
}
const planOf = (data, item, n) => data.weeks[0].plans.find((p) => p.item === item && p.day === n);

// ---- where a finger puts a block (CalendarGridDrag)

test('T42: a lifted block moves in quarter hours and never before the next quarter hour of now', () => {
  const original = { start: at(2, '19:00'), end: at(2, '20:00') };
  const grab = { date: day(2), minute: 1150 };
  // 37 minutes down from 19:00 is nearest 19:30.
  assert.deepEqual(dragInterval('whole', original, grab, { date: day(2), minute: 1187 }, NOW), { start: at(2, '19:30'), end: at(2, '20:30') });
  // Today before now: from the first quarter hour after now, as long as it was; a day before today: nowhere.
  assert.deepEqual(dragInterval('whole', original, grab, { date: day(1), minute: 490 }, NOW), { start: at(1, '10:00'), end: at(1, '11:00') });
  assert.deepEqual(dragInterval('whole', original, grab, { date: day(1), minute: 490 }, at(1, '10:01')), { start: at(1, '10:15'), end: at(1, '11:15') });
  assert.equal(dragInterval('whole', original, grab, { date: day(0), minute: 1150 }, NOW), null);
});

test('T43: a block moves to another day, and starts up to 23:45 even when that runs past midnight', () => {
  const original = { start: at(2, '22:00'), end: at(2, '23:30') };
  const grab = { date: day(2), minute: 1330 };
  assert.deepEqual(dragInterval('whole', original, grab, { date: day(4), minute: 1330 }, NOW), { start: at(4, '22:00'), end: at(4, '23:30') });
  assert.deepEqual(dragInterval('whole', original, grab, { date: day(2), minute: 1480 }, NOW), { start: at(2, '23:45'), end: at(3, '01:15') });
  // A plan is kept inside its day, which is how the web stores it.
  assert.deepEqual(dragInterval('whole', original, grab, { date: day(2), minute: 1480 }, NOW, { withinDay: true }), { start: at(2, '22:30'), end: at(3, '00:00') });
  // The first quarter hour after now late at night would carry a plan past midnight: it goes nowhere.
  assert.equal(dragInterval('whole', original, grab, { date: day(2), minute: 600 }, at(2, '23:00'), { withinDay: true }), null);
});

test('T45: a handle changes one end in quarter hours, at least 15 minutes, the end up to its day\'s midnight', () => {
  const original = { start: at(2, '19:00'), end: at(2, '20:00') };
  const grab = { date: day(2), minute: 1140 };
  assert.deepEqual(dragInterval('start', original, grab, { date: day(2), minute: 1200 }, NOW), { start: at(2, '19:45'), end: at(2, '20:00') });
  assert.deepEqual(dragInterval('start', original, grab, { date: day(2), minute: 1112 }, NOW), { start: at(2, '18:30'), end: at(2, '20:00') });
  assert.deepEqual(dragInterval('start', original, grab, { date: day(2), minute: -900 }, NOW), { start: at(2, '00:00'), end: at(2, '20:00') });
  // On today the start stops at the first quarter hour after now.
  assert.deepEqual(dragInterval('start', { start: at(1, '13:00'), end: at(1, '14:00') }, { date: day(1), minute: 780 }, { date: day(1), minute: 0 }, at(1, '10:05')),
    { start: at(1, '10:15'), end: at(1, '14:00') });
  const end = { date: day(2), minute: 1200 };
  assert.deepEqual(dragInterval('end', original, end, { date: day(2), minute: 1080 }, NOW), { start: at(2, '19:00'), end: at(2, '19:15') });
  assert.deepEqual(dragInterval('end', original, end, { date: day(2), minute: 1300 }, NOW), { start: at(2, '19:00'), end: at(2, '21:45') });
  assert.deepEqual(dragInterval('end', original, end, { date: day(2), minute: 1900 }, NOW), { start: at(2, '19:00'), end: at(3, '00:00') });
  // One that already ends past midnight keeps that end as its limit.
  const night = { start: at(2, '23:00'), end: at(3, '01:00') };
  assert.deepEqual(dragInterval('end', night, { date: day(2), minute: 1500 }, { date: day(2), minute: 1620 }, NOW), night);
  assert.deepEqual(dragInterval('end', night, { date: day(2), minute: 1500 }, { date: day(2), minute: 1410 }, NOW), { start: at(2, '23:00'), end: at(2, '23:30') });
});

test('T39: a long press on empty time holds an hour from the quarter hour under the finger, not before now', () => {
  assert.deepEqual(newInterval({ date: day(2), minute: 1000 }, NOW), { start: at(2, '16:30'), end: at(2, '17:30') });
  assert.deepEqual(newInterval({ date: day(1), minute: 545 }, at(1, '10:05')), { start: at(1, '10:15'), end: at(1, '11:15') });
  assert.deepEqual(newInterval({ date: day(2), minute: 1439 }, NOW), { start: at(2, '23:45'), end: at(3, '00:45') });
  assert.equal(newInterval({ date: day(0), minute: 1000 }, NOW), null);
});

// ---- what may be lifted (ScheduleBlockTimeChangePolicy)

test('T44: a block that started, or has a record, is not lifted, with iOS\'s words; an 일정 past midnight may be', () => {
  assert.equal(liftRefusal({ date: day(1), start: 540, movable: false }, NOW), '이미 시작한 일정은 옮길 수 없어요.');
  assert.equal(liftRefusal({ date: day(1), start: 600, movable: true }, NOW), '이미 시작한 일정은 옮길 수 없어요.');
  assert.equal(liftRefusal({ date: day(2), start: 540, movable: false }, NOW), '이 일정은 옮길 수 없어요.');
  assert.equal(liftRefusal({ date: day(2), start: 540, movable: true }, NOW), null);
  const data = { ...week(), events: [event('late', '야간 작업', at(2, '23:00'), at(3, '01:00'))] };
  const days = timelineDays(data, [day(2), day(3)], NOW);
  assert.deepEqual([day(2), day(3)].map((d) => days.get(d).blocks.find((b) => b.id === 'late')).map((b) => [b.starts, b.movable]), [[true, true], [false, true]]);
  const recorded = { ...data, records: [{ id: recordId({ kind: 'event', id: 'late' }), ref: { kind: 'event', id: 'late' }, status: 'done' }] };
  assert.equal(timelineDays(recorded, [day(2)], NOW).get(day(2)).blocks.find((b) => b.id === 'late').movable, false);
});

test('a lifted block is read again from what is stored: its time, or nothing once it is gone or no longer planned', () => {
  const data = week();
  assert.deepEqual(blockTimes(data, { kind: 'event', id: 'date' }), { start: at(3, '20:00'), end: at(3, '21:00') });
  assert.deepEqual(blockTimes(data, { kind: 'plan', id: HAND.id }), { start: at(1, '20:00'), end: at(1, '21:00') });
  assert.equal(blockTimes(data, { kind: 'event', id: 'gone' }), null);
  const cancelled = { ...data, weeks: [{ ...data.weeks[0], plans: data.weeks[0].plans.map((p) => (p.id === HAND.id ? { ...p, state: 'cancelled' } : p)) }] };
  assert.equal(blockTimes(cancelled, { kind: 'plan', id: HAND.id }), null);
});

// ---- what a drop writes (ScheduleBlockTimeChange, overlapRule .allow)

test('T48, T49: an 일정 dropped over another 일정 or a plan is saved as it is; no plan is pushed out or given back', () => {
  const data = week();
  const over = { start: at(2, '20:00'), end: at(2, '21:00') };
  assert.deepEqual(dropBlock(data, { kind: 'event', id: 'date' }, over, NOW), { patch: { put: { events: [{ ...DATE, ...over }] } }, id: 'date' });
  const onReading = { start: at(2, '20:30'), end: at(2, '21:30') };
  assert.deepEqual(dropBlock(data, { kind: 'event', id: 'date' }, onReading, NOW), { patch: { put: { events: [{ ...DATE, ...onReading }] } }, id: 'date' });
});

test('T51: over a fixed 보호 일정 it asks once in iOS\'s words; the answer saves, and what changed since is refused', () => {
  const data = week();
  const times = { start: at(2, '18:30'), end: at(2, '19:30') };
  const out = dropBlock(data, { kind: 'event', id: 'date' }, times, NOW);
  assert.deepEqual(out, { review: { plans: [], life: ['저녁 18:00–19:00'] } });
  assert.equal(overlapText(out.review), '겹치는 보호 일정: 저녁 18:00–19:00\n바꾸면 이 시간에는 이 일정이 먼저예요.');
  assert.deepEqual(dropBlock(data, { kind: 'event', id: 'date' }, times, NOW, out.review), { patch: { put: { events: [{ ...DATE, ...times }] } }, id: 'date' });
  assert.deepEqual(dropBlock(data, { kind: 'event', id: 'date' }, times, NOW, { plans: [], life: ['점심 12:00–13:00'] }),
    { refusal: '그사이 일정이 바뀌었어요. 상세를 다시 열어 주세요.' });
  // A 유동 보호 일정 left without its 2 hours refuses the time.
  assert.deepEqual(dropBlock(data, { kind: 'event', id: 'date' }, { start: at(6, '15:00'), end: at(6, '17:00') }, NOW),
    { refusal: '그 시간으로 옮기면 보호 일정을 지킬 시간이 모자라요.' });
});

test('T50, T52: a plan dropped over other blocks is saved and pinned; over a fixed 보호 일정 it asks once', () => {
  const data = week();
  const reading = planOf(data, 'reading', 2);
  const out = dropBlock(data, { kind: 'plan', id: reading.id }, { start: at(2, '20:00'), end: at(2, '21:00') }, NOW);
  assert.equal(out.id, reading.id);
  const moved = findPlan({ ...data, weeks: out.patch.put.weeks }, reading.id).plan;
  assert.deepEqual([moved.day, moved.start, moved.end, moved.pinned, moved.state], [2, 1200, 1260, true, 'planned']);
  // The plans and the 일정 under it stay.
  assert.equal(findPlan({ ...data, weeks: out.patch.put.weeks }, planOf(data, 'exercise', 2).id).plan.state, 'planned');
  assert.deepEqual(dropBlock(data, { kind: 'plan', id: reading.id }, { start: at(2, '18:30'), end: at(2, '19:30') }, NOW),
    { review: { plans: [], life: ['저녁 18:00–19:00'] } });
  // Into the next week it becomes the user's block there, as 일정 상세 moves it.
  const next = dropBlock(data, { kind: 'plan', id: reading.id }, { start: at(9, '20:00'), end: at(9, '21:00') }, NOW);
  assert.notEqual(next.id, reading.id);
  assert.deepEqual(next.patch.put.weeks.map((w) => w.week), ['2026-12-14', WEEK]);
});

test('T56: a drop that cannot be saved is refused with iOS\'s words', () => {
  const data = week();
  assert.deepEqual(dropBlock(data, { kind: 'plan', id: HAND.id }, { start: at(3, '20:00'), end: at(3, '21:00') }, NOW), { refusal: '마감 뒤로는 옮길 수 없어요.' });
  assert.deepEqual(dropBlock(data, { kind: 'event', id: 'date' }, { start: at(1, '09:00'), end: at(1, '10:00') }, NOW), { refusal: '지금보다 이른 시간으로는 옮길 수 없어요.' });
  const recorded = { ...data, records: [{ id: recordId({ kind: 'event', id: 'date' }), ref: { kind: 'event', id: 'date' }, status: 'missed' }] };
  assert.deepEqual(dropBlock(recorded, { kind: 'event', id: 'date' }, { start: at(4, '20:00'), end: at(4, '21:00') }, NOW), { refusal: '이 일정은 지금 시간을 바꿀 수 없어요.' });
  assert.deepEqual(dropBlock(data, { kind: 'event', id: 'gone' }, { start: at(4, '20:00'), end: at(4, '21:00') }, NOW), { refusal: '시간을 바꾸지 못했어요. 다시 시도해 주세요.' });
});

test('T53: the notice names the block and its new time, with the date when the day changed', () => {
  assert.equal(noticeText('운동', { start: at(2, '20:00'), end: at(2, '21:00') }, { start: at(2, '19:00'), end: at(2, '20:00') }), '운동, 20:00–21:00');
  assert.equal(noticeText('운동', { start: at(3, '20:00'), end: at(3, '21:00') }, { start: at(2, '19:00'), end: at(2, '20:00') }), '운동, 12월 10일 목요일 20:00–21:00');
  assert.equal(noticeText('약속', { start: at(2, '23:45'), end: at(3, '01:15') }, { start: at(2, '22:00'), end: at(2, '23:30') }), '약속, 23:45–01:15');
});

// ---- the menu of a block let go where it was

test('T46: 복제 and 삭제 for an 일정, 계획 취소 for a plan, with iOS\'s question', () => {
  assert.deepEqual(blockMenu({ kind: 'fixedEvent', title: '약속' }), { duplicate: true, cancel: '삭제', question: '약속 일정을 지울까요?' });
  assert.deepEqual(blockMenu({ kind: 'routine', title: '운동' }), { duplicate: false, cancel: '계획 취소', question: '운동 계획을 취소할까요?' });
  assert.deepEqual(blockMenu({ kind: 'projectTask', title: '팀 프로젝트' }).cancel, '계획 취소');
  const data = week();
  const copy = duplicateBlock(data, { kind: 'event', id: 'date' });
  const made = copy.patch.put.events[0];
  assert.notEqual(made.id, 'date');
  assert.deepEqual({ ...made, id: 'date' }, DATE);
  assert.deepEqual(copy.ref, { kind: 'event', id: made.id });
  const second = duplicateBlock(data, { kind: 'plan', id: HAND.id });
  const plan = second.patch.put.weeks[0].plans.find((p) => p.id === second.ref.id);
  assert.deepEqual({ ...plan, id: HAND.id }, HAND);
  assert.equal(second.patch.put.weeks[0].plans.length, data.weeks[0].plans.length + 1);
  // 삭제 takes the 일정 away as 일정 상세 does; 계획 취소 cancels the plan.
  assert.deepEqual(cancelBlock(data, { kind: 'event', id: 'date' }, NOW).patch.remove, { events: ['date'] });
  const reading = planOf(data, 'reading', 2);
  const cancelled = cancelBlock(data, { kind: 'plan', id: reading.id }, NOW);
  assert.equal(cancelled.patch.put.weeks[0].plans.find((p) => p.id === reading.id).state, 'cancelled');
  assert.deepEqual([cancelled.undo, cancelled.summary], ['계획 취소', '계획 1개 취소']);
  assert.equal(cancelBlock(data, { kind: 'event', id: 'gone' }, NOW), null);
});
