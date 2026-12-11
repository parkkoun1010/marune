// + 일정's save as iOS's DirectAddFlowView and ScheduleStoreActor+UsualWeekPushOut (A34–A41), on the preset's week of
// 2026-12-07: which plans a new 일정 pushes out at once, which it asks about first, the question's words, and the
// answer that is refused when the week changed since the question.

import test from 'node:test';
import assert from 'node:assert/strict';
import * as PRESET from '../demo/preset.js';
import { fromPreset, recordId } from '../core/model.js';
import { stamp } from '../core/time.js';
import { stampWeek } from '../core/week.js';
import { addReview, asks, confirmAdd, reviewText, scheduleLabel } from '../app/plan/logic/event.js';

const WEEK = '2026-12-07';
const at = (day, hhmm) => stamp(WEEK, day * 1440 + Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3)));
const MON7 = at(0, '07:00');
const event = (id, title, start, end) => ({ id, title, start, end, category: null, project: null, location: '', notes: '' });
const LIFE_NOTE = '확정하면 이 시간에는 새 일정이 먼저예요. 보호 일정은 그대로 두고, 계획도 이 시간을 비워 둬요.';
const PINNED_NOTE = '직접 옮긴 계획이에요. 빼면 이번 주 맞추기에서 다시 맞출 수 있어요.';
const STALE = { refusal: '일정이 바뀌었어요. 겹침을 다시 확인해 주세요.' };

function week() {
  const data = fromPreset(PRESET, WEEK, '2026-12-06T00:00:00.000Z');
  data.weeks = [stampWeek(data, WEEK, '2026-12-06T00:00:00.000Z')];
  return data;
}

// Wednesday's plans: 운동 19:00–20:00 and 독서 21:00–22:00.
const wednesday = (data, item) => data.weeks[0].plans.find((p) => p.item === item && p.day === 2);
const idOf = (data, item) => wednesday(data, item).id;

/** `data` with Wednesday's plans of `items` changed as `change` says. */
function withPlans(data, items, change) {
  const ids = items.map((item) => idOf(data, item));
  return { ...data, weeks: [{ ...data.weeks[0], plans: data.weeks[0].plans.map((p) => (ids.includes(p.id) ? { ...p, ...change } : p)) }] };
}
// Moved or placed by hand, as core/manual-plan.js leaves a plan.
const pin = (data, ...items) => withPlans(data, items, { pinned: true });

function saved(data, patch) {
  return { ...data, events: [...data.events, ...patch.put.events], weeks: patch.put.weeks.length ? patch.put.weeks : data.weeks };
}

test('an 일정 over plans Marune made saves without a question and pushes them out (A34)', () => {
  const data = week();
  const visit = event('e1', '친구 약속', at(2, '19:00'), at(2, '22:00'));
  const review = addReview(data, visit, MON7);
  assert.deepEqual(review, { life: [], pushOut: [idOf(data, 'exercise'), idOf(data, 'reading')], pinned: [] });
  assert.equal(asks(review), false);
  const out = confirmAdd(data, visit, review, false, MON7);
  assert.deepEqual(out.pushed, [idOf(data, 'exercise'), idOf(data, 'reading')]);
  const after = saved(data, out.patch);
  assert.deepEqual([wednesday(after, 'exercise'), wednesday(after, 'reading')].map((p) => [p.state, p.by]), [['pushed', 'e1'], ['pushed', 'e1']]);
});

test('a plan the user moved or placed is asked about first; 빼기 pushes it out too, 그대로 두기 leaves it beside (A35)', () => {
  const data = pin(week(), 'exercise');
  const visit = event('e1', '친구 약속', at(2, '19:00'), at(2, '22:00'));
  const review = addReview(data, visit, MON7);
  assert.deepEqual(review, { life: [], pushOut: [idOf(data, 'reading')], pinned: [idOf(data, 'exercise')] });
  assert.equal(asks(review), true);
  assert.deepEqual(reviewText(data, review), { title: '겹치는 계획', plans: ['운동'], notes: [PINNED_NOTE, '겹치는 다른 계획 1개는 이 일정으로 빠져요.'] });

  const removed = confirmAdd(data, visit, review, true, MON7);
  assert.deepEqual(removed.pushed, [idOf(data, 'exercise'), idOf(data, 'reading')]);
  assert.equal(wednesday(saved(data, removed.patch), 'exercise').state, 'pushed');

  const kept = confirmAdd(data, visit, review, false, MON7);
  assert.deepEqual(kept.pushed, [idOf(data, 'reading')]);
  const after = saved(data, kept.patch);
  assert.equal(wednesday(after, 'exercise').state, 'planned');
  assert.equal(wednesday(after, 'reading').state, 'pushed');
});

test('with only asked-about plans the question lists each by name and says no count', () => {
  const data = pin(week(), 'exercise', 'reading');
  const review = addReview(data, event('e1', '친구 약속', at(2, '19:00'), at(2, '22:00')), MON7);
  assert.deepEqual(reviewText(data, review), { title: '겹치는 계획', plans: ['운동', '독서'], notes: [PINNED_NOTE] });
});

test('a 보호 일정 under it asks first in iOS words; with plans pushed out the count is said too (A41)', () => {
  const data = week();
  const clinic = event('e1', '병원', at(2, '17:30'), at(2, '19:00'));
  const review = addReview(data, clinic, MON7);
  assert.deepEqual(review, { life: ['통학 17:30–18:00', '저녁 18:00–19:00'], pushOut: [], pinned: [] });
  assert.equal(asks(review), true);
  assert.deepEqual(reviewText(data, review), { title: '보호 일정과 겹쳐요', plans: [], notes: [LIFE_NOTE] });
  const out = confirmAdd(data, clinic, review, false, MON7);
  assert.deepEqual(out.pushed, []);
  assert.deepEqual(out.patch.put.events, [clinic]);

  const longer = addReview(data, event('e1', '병원', at(2, '18:00'), at(2, '20:00')), MON7);
  assert.deepEqual(reviewText(data, longer), { title: '보호 일정과 겹쳐요', plans: [], notes: [LIFE_NOTE, '겹치는 계획 1개는 이 일정으로 빠져요.'] });
  // An asked-about plan names the question 겹치는 계획, and the 보호 일정 still has its line.
  const pinned = pin(week(), 'exercise');
  const both = addReview(pinned, event('e1', '병원', at(2, '18:00'), at(2, '22:00')), MON7);
  assert.deepEqual(reviewText(pinned, both), { title: '겹치는 계획', plans: ['운동'], notes: [LIFE_NOTE, PINNED_NOTE, '겹치는 다른 계획 1개는 이 일정으로 빠져요.'] });
});

test('a plan that has started or has a record stays beside the 일정 and is not asked about', () => {
  const data = pin(week(), 'exercise');
  const visit = event('e1', '친구 약속', at(2, '19:00'), at(2, '22:00'));
  assert.deepEqual(addReview(data, visit, at(2, '19:30')), { life: [], pushOut: [idOf(data, 'reading')], pinned: [] });
  const ref = { kind: 'block', id: idOf(data, 'exercise') };
  const recorded = { ...data, records: [{ id: recordId(ref), ref, date: '2026-12-09', status: 'done', minutes: null }] };
  assert.deepEqual(addReview(recorded, visit, MON7), { life: [], pushOut: [idOf(data, 'reading')], pinned: [] });
});

test('another 일정 under it is refused when 추가 is pressed, in iOS words (A29)', () => {
  const data = { ...week(), events: [event('e2', '회의', at(2, '21:30'), at(2, '22:30'))] };
  assert.deepEqual(addReview(data, event('e1', '친구 약속', at(2, '19:00'), at(2, '22:00')), MON7),
    { refusal: '이미 정해진 일정과 겹쳐요. 시간을 바꿔 주세요.' });
});

test('the answer is refused when what the question showed has changed since (iOS staleRealityReview)', () => {
  const data = pin(week(), 'exercise');
  const visit = event('e1', '친구 약속', at(2, '19:00'), at(2, '22:00'));
  const shown = addReview(data, visit, MON7);
  // 운동 was handed back to Marune elsewhere, so it would now go without a question.
  assert.deepEqual(confirmAdd(withPlans(data, ['exercise'], { pinned: false }), visit, shown, true, MON7), STALE);
  // Another 일정 now stands there, which is refused outright (A29).
  assert.deepEqual(confirmAdd({ ...data, events: [event('e2', '회의', at(2, '21:30'), at(2, '22:30'))] }, visit, shown, false, MON7),
    { refusal: '이미 정해진 일정과 겹쳐요. 시간을 바꿔 주세요.' });
  // A 보호 일정 was added under it.
  const lecture = { id: 'lx', title: '특강', days: [2], start: 1200, end: 1260, need: null, from: null, to: null, travelBefore: 0, travelAfter: 0, category: null, project: null };
  assert.deepEqual(confirmAdd({ ...data, life: [...data.life, lecture] }, visit, shown, false, MON7), STALE);
  assert.deepEqual(confirmAdd(data, visit, shown, false, MON7).pushed, [idOf(data, 'reading')]);
});

test('the 새 일정 card reads iOS\'s date and 24-hour times', () => {
  assert.equal(scheduleLabel(event('e1', '친구 약속', '2026-12-09T19:00', '2026-12-09T22:00')), '12월 9일 19:00–22:00');
  assert.equal(scheduleLabel(event('e1', '야간 촬영', '2026-12-09T23:00', '2026-12-10T01:00')), '12월 9일 23:00–01:00');
});

// With no 보통 주 slot, iOS's + 일정 takes submitDirectScheduledWorkItem, as 기존 항목 does: nothing is pushed out.
const noUsualWeek = (data) => ({ ...data, slots: [] });

test('with no 보통 주, an 일정 over plans Marune made asks first and leaves them where they are', () => {
  const data = noUsualWeek(week());
  const visit = event('e1', '친구 약속', at(2, '19:00'), at(2, '22:00'));
  const review = addReview(data, visit, MON7);
  assert.deepEqual(review, { plans: [{ id: idOf(data, 'exercise'), title: '운동' }, { id: idOf(data, 'reading'), title: '독서' }], life: [] });
  assert.equal(asks(review), true);
  assert.deepEqual(reviewText(data, review), { title: '겹치는 계획', plans: ['운동', '독서'], notes: ['지금은 새 일정만 확정해요. 겹치는 계획은 따로 옮길 수 있어요.'] });
  const out = confirmAdd(data, visit, review, false, MON7);
  assert.deepEqual(out, { patch: { put: { events: [visit] } }, pushed: [], restored: [], needsAdjustment: true });

  const clinic = event('e2', '병원', at(2, '17:30'), at(2, '19:00'));
  const life = addReview(data, clinic, MON7);
  assert.deepEqual(life, { plans: [], life: ['통학 17:30–18:00', '저녁 18:00–19:00'] });
  assert.deepEqual(reviewText(data, life), { title: '보호 일정과 겹쳐요', plans: [], notes: [LIFE_NOTE] });
  assert.equal(confirmAdd(data, clinic, life, false, MON7).needsAdjustment, false);

  const free = addReview(data, event('e3', '산책', at(2, '22:30'), at(2, '23:00')), MON7);
  assert.deepEqual(free, { plans: [], life: [] });
  assert.equal(asks(free), false);
});

test('with no 보통 주, a plan the user moved, another 일정, or a 유동 보호 일정 left short refuses it in iOS words', () => {
  const visit = event('e1', '친구 약속', at(2, '19:00'), at(2, '22:00'));
  const refused = { refusal: '이미 정해진 일정과 겹쳐요. 시간을 바꿔 주세요.' };
  assert.deepEqual(addReview(noUsualWeek(pin(week(), 'exercise')), visit, MON7), refused);
  assert.deepEqual(addReview({ ...noUsualWeek(week()), events: [event('e2', '회의', at(2, '21:30'), at(2, '22:30'))] }, visit, MON7), refused);
  // 휴식 needs an hour of 20:00–22:00, where 독서 already takes 21:00–22:00.
  const rest = { id: 'lr', title: '휴식', days: [2], start: 1200, end: 1320, need: 60, from: null, to: null, travelBefore: 0, travelAfter: 0, category: null, project: null };
  const data = { ...noUsualWeek(week()), life: [...week().life, rest] };
  assert.deepEqual(addReview(data, event('e4', '산책', at(2, '22:30'), at(2, '23:00')), MON7), { plans: [], life: [] });
  assert.deepEqual(addReview(data, event('e4', '면담', at(2, '20:00'), at(2, '20:30')), MON7),
    { refusal: '이 시간에는 생활에 필요한 여유가 부족해져요. 다른 시간을 골라 주세요.' });
  // The answer is refused when what the question showed changed since.
  const shown = addReview(noUsualWeek(week()), visit, MON7);
  assert.deepEqual(confirmAdd(noUsualWeek(withPlans(week(), ['reading'], { state: 'cancelled' })), visit, shown, false, MON7), STALE);
});
