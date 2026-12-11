// What a time put in by hand meets, as iOS's DirectScheduleConflictValidator.preflight and its callers, on the preset's
// week of 2026-12-07: 일정 상세's new time for an 일정 (D12) or a plan (D23–D25, T52), + 일정's refusals (A29, A42), and
// + 일정 › 기존 항목 (A43–A45). Also what 일정 상세 shows of a plan (D17–D22, D26) and 검색's rows (D42, D44).

import test from 'node:test';
import assert from 'node:assert/strict';
import * as PRESET from '../demo/preset.js';
import { fromPreset, recordId } from '../core/model.js';
import { addPlan, movePlan, preflight, scheduleChoices } from '../core/manual-plan.js';
import { stamp } from '../core/time.js';
import { findPlan, moveEvent, saveEvent, stampWeek } from '../core/week.js';
import { addReview, eventCategory, overlapText, planDetail, recordRows, timeChange } from '../app/plan/logic/event.js';

const WEEK = '2026-12-07';
const at = (day, hhmm) => stamp(WEEK, day * 1440 + Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3)));
const MON7 = at(0, '07:00');
const event = (id, title, start, end, extra = {}) => ({ id, title, start, end, category: null, project: null, location: '', notes: '', ...extra });
// 산책, a 유동 보호 일정 on Sunday 14:00–18:00 that needs 2 hours in one stretch.
const WALK = { id: 'walk', title: '산책', days: [6], start: 840, end: 1080, need: 120, from: null, to: null, travelBefore: 0, travelAfter: 0, category: null, project: null };

function week(...events) {
  let data = fromPreset(PRESET, WEEK, '2026-12-06T00:00:00.000Z');
  data.weeks = [stampWeek(data, WEEK, '2026-12-06T00:00:00.000Z')];
  for (const e of events) {
    const { put } = saveEvent(data, e, MON7).patch;
    data = { ...data, events: [...data.events.filter((x) => x.id !== e.id), ...put.events], weeks: put.weeks.length ? put.weeks : data.weeks };
  }
  return data;
}
const planOf = (data, item, day) => data.weeks[0].plans.find((p) => p.item === item && p.day === day);
const withPlan = (data, id, change) => ({ ...data, weeks: data.weeks.map((w) => ({ ...w, plans: w.plans.map((p) => (p.id === id ? { ...p, ...change } : p)) })) });
const record = (data, id, status, minutes = null) => ({ ...data, records: [...data.records, { id: recordId({ kind: 'block', id }), ref: { kind: 'block', id }, status, minutes }] });
const apply = (data, patch) => ({
  ...data,
  events: [...data.events.filter((e) => !(patch.put?.events ?? []).some((x) => x.id === e.id)), ...(patch.put?.events ?? [])],
  weeks: [...data.weeks.filter((w) => !(patch.put?.weeks ?? []).some((x) => x.week === w.week)), ...(patch.put?.weeks ?? [])],
});

// ---- 일정 상세: a new time for an 일정 (D12)

test('moveEvent saves the new time alone: no plan is pushed out or given back, and a start before now is refused', () => {
  const e1 = event('e1', '약속', at(1, '19:30'), at(1, '20:30'));
  const data = week(e1);
  const moved = { ...e1, start: at(2, '19:00'), end: at(2, '20:00') };
  assert.deepEqual(moveEvent(data, moved, MON7), { patch: { put: { events: [moved] } } });
  assert.deepEqual(moveEvent(data, moved, at(2, '19:30')), { error: 'past' });
  // A time that is not changed is no move before now.
  assert.deepEqual(moveEvent(data, { ...e1, title: '약속 2' }, at(2, '19:30')).patch.put.events[0].title, '약속 2');
});

test('D12: a new time over a 보호 일정 and a plan Marune made asks with both, and the plan stays where it is', () => {
  const e1 = event('e1', '약속', at(1, '19:30'), at(1, '20:30'));
  const data = week(e1);
  const exercise = planOf(data, 'exercise', 2);
  const times = { start: at(2, '18:30'), end: at(2, '19:30') };
  const out = timeChange(data, e1, times, MON7);
  assert.deepEqual(out, { review: { plans: [{ id: exercise.id, title: '운동' }], life: ['저녁 18:00–19:00'] } });
  assert.equal(overlapText(out.review),
    '겹치는 보호 일정: 저녁 18:00–19:00\n바꾸면 이 시간에는 이 일정이 먼저예요.\n겹치는 계획: 운동\n겹치는 계획은 계획 세우기에서 조정할 수 있어요.');
  // 이대로 바꾸기: the same question answered writes the 일정 alone.
  assert.deepEqual(timeChange(data, e1, times, MON7, out.review), { patch: { put: { events: [{ ...e1, ...times }] } } });
  // What the question showed changed since: iOS's stale review.
  assert.deepEqual(timeChange(withPlan(data, exercise.id, { pinned: true }), e1, times, MON7, out.review),
    { refusal: '그 시간에는 이미 정해진 일정이 있어요. 다른 시간을 골라 주세요.' });
  assert.deepEqual(timeChange(withPlan(data, exercise.id, { state: 'removed' }), e1, times, MON7, out.review),
    { refusal: '그사이 일정이 바뀌었어요. 상세를 다시 열어 주세요.' });
  // Nothing under it: saved at once.
  assert.deepEqual(timeChange(data, e1, { start: at(1, '20:00'), end: at(1, '21:00') }, MON7),
    { patch: { put: { events: [{ ...e1, start: at(1, '20:00'), end: at(1, '21:00') }] } } });
});

test('D10: a plan the user moved or placed, or one that started, stands as an 일정 does: the time is refused', () => {
  const e1 = event('e1', '약속', at(3, '19:30'), at(3, '20:30'));
  const data = week(e1);
  const exercise = planOf(data, 'exercise', 2);
  const times = { start: at(2, '19:00'), end: at(2, '20:00') };
  const exact = { refusal: '그 시간에는 이미 정해진 일정이 있어요. 다른 시간을 골라 주세요.' };
  assert.deepEqual(timeChange(withPlan(data, exercise.id, { pinned: true }), e1, times, MON7), exact);
  assert.deepEqual(timeChange(withPlan(data, exercise.id, { source: 'user' }), e1, times, MON7), exact);
  assert.deepEqual(timeChange(data, e1, { start: at(2, '19:45'), end: at(2, '20:30') }, at(2, '19:30')), exact);
  // A record alone does not hold a plan that has not started, as iOS's policy reads only a session in progress.
  assert.deepEqual(timeChange(record(data, exercise.id, 'done'), e1, times, MON7).review.plans, [{ id: exercise.id, title: '운동' }]);
  // An 일정 with a record, or one that started, keeps its time (iOS notChangeable).
  const recorded = { ...data, records: [{ id: recordId({ kind: 'event', id: 'e1' }), ref: { kind: 'event', id: 'e1' }, status: 'done', minutes: null }] };
  assert.deepEqual(timeChange(recorded, e1, { start: at(4, '20:00'), end: at(4, '21:00') }, MON7), { refusal: '이 일정은 지금 시간을 바꿀 수 없어요.' });
  // A plan pushed out, taken back, or cancelled is not there.
  assert.equal(timeChange(withPlan(data, exercise.id, { state: 'pushed' }), e1, times, MON7).patch.put.events[0].start, times.start);
});

test('D12: a time that leaves a 유동 보호 일정 without its need in one stretch is refused in iOS words', () => {
  const e1 = event('e1', '약속', at(1, '19:30'), at(1, '20:30'));
  const data = { ...week(e1), life: [...week().life, WALK] };
  assert.deepEqual(timeChange(data, e1, { start: at(6, '15:00'), end: at(6, '17:00') }, MON7),
    { refusal: '그 시간으로 옮기면 보호 일정을 지킬 시간이 모자라요.' });
  // 16:00–18:00 is left whole.
  assert.ok(timeChange(data, e1, { start: at(6, '14:00'), end: at(6, '16:00') }, MON7).patch);
});

// ---- + 일정 (A29, A42)

test('A29: + 일정 over another 일정 or a 할 일 placed with 기존 항목 is refused; a 루틴 placed so is asked about', () => {
  const data = week(event('e2', '회의', at(2, '21:30'), at(2, '22:30')));
  const exact = { refusal: '이미 정해진 일정과 겹쳐요. 시간을 바꿔 주세요.' };
  assert.deepEqual(addReview(data, event('e1', '친구 약속', at(2, '19:00'), at(2, '22:00')), MON7), exact);
  // Tuesday 19:00–21:00 is free.
  const placed = addPlan(data, { item: 'homework', start: at(1, '19:00'), end: at(1, '20:00') }, MON7);
  assert.deepEqual(addReview(apply(data, placed.patch), event('e1', '병원', at(1, '19:30'), at(1, '20:30')), MON7), exact);
  const routine = addPlan(data, { item: 'guitar', start: at(1, '19:00'), end: at(1, '20:00') }, MON7);
  assert.deepEqual(addReview(apply(data, routine.patch), event('e1', '병원', at(1, '19:30'), at(1, '20:30')), MON7),
    { life: [], pushOut: [], pinned: [routine.plan.id] });
});

test('A42: + 일정 that leaves a 유동 보호 일정 short is refused first, counting what stands there', () => {
  const data = { ...week(), life: [...week().life, WALK] };
  const short = { refusal: '이 시간에는 생활에 필요한 여유가 부족해져요. 다른 시간을 골라 주세요.' };
  assert.deepEqual(addReview(data, event('e1', '전화', at(6, '15:00'), at(6, '17:00')), MON7), short);
  assert.deepEqual(addReview(data, event('e1', '전화', at(6, '14:00'), at(6, '15:30')), MON7), { life: [], pushOut: [], pinned: [] });
  // With 영화 at 17:00–18:00 only 15:30–17:00 is left: 90 minutes.
  const film = { ...data, events: [event('e9', '영화', at(6, '17:00'), at(6, '18:00'))] };
  assert.deepEqual(addReview(film, event('e1', '전화', at(6, '14:00'), at(6, '15:30')), MON7), short);
});

// ---- 일정 상세: a new time for a plan (D23–D25, T52)

test('D23 T52: a plan moved in its detail is pinned where it is put, and the others stay', () => {
  const data = week();
  const reading = planOf(data, 'reading', 2);
  const out = movePlan(data, reading.id, { start: at(2, '22:00'), end: at(2, '23:00') }, MON7);
  const after = apply(data, out.patch);
  assert.deepEqual(findPlan(after, reading.id).plan, { ...reading, start: 1320, end: 1380, pinned: true });
  assert.equal(after.weeks[0].plans.filter((p) => p.id !== reading.id).every((p) => p === data.weeks[0].plans.find((x) => x.id === p.id)), true);
});

test('D24: a 루틴 plan takes any length', () => {
  const data = week();
  const reading = planOf(data, 'reading', 2);
  const out = movePlan(data, reading.id, { start: at(2, '21:00'), end: at(2, '22:45') }, MON7);
  assert.deepEqual([out.plan.start, out.plan.end], [1260, 1365]);
});

test('D23: a plan that started, has a record, or is not planned cannot move; nor to before now', () => {
  const data = week();
  const reading = planOf(data, 'reading', 2);
  const times = { start: at(3, '10:00'), end: at(3, '11:00') };
  const no = { refusal: '이 일정은 지금 시간을 바꿀 수 없어요.' };
  assert.deepEqual(movePlan(data, reading.id, times, at(2, '21:00')), no);
  assert.deepEqual(movePlan(record(data, reading.id, 'partial', 20), reading.id, times, MON7), no);
  assert.deepEqual(movePlan(withPlan(data, reading.id, { state: 'cancelled' }), reading.id, times, MON7), no);
  assert.deepEqual(movePlan(data, reading.id, { start: at(2, '20:00'), end: at(2, '21:00') }, at(2, '20:30')),
    { refusal: '지금보다 이른 시간으로는 옮길 수 없어요.' });
});

test('D25: over a plan Marune made or a 보호 일정 it asks first; over an 일정 or a 유동 보호 일정 left short it refuses', () => {
  let data = week(event('e2', '회의', at(3, '10:00'), at(3, '11:00')));
  const reading = planOf(data, 'reading', 2);
  const exercise = planOf(data, 'exercise', 2);
  const over = { start: at(2, '18:30'), end: at(2, '19:30') };
  const asked = movePlan(data, reading.id, over, MON7);
  assert.deepEqual(asked, { review: { plans: [{ id: exercise.id, title: '운동' }], life: ['저녁 18:00–19:00'] } });
  const saved = movePlan(data, reading.id, over, MON7, asked.review);
  assert.equal(findPlan(apply(data, saved.patch), exercise.id).plan.state, 'planned');
  assert.deepEqual(movePlan(data, reading.id, { start: at(3, '10:30'), end: at(3, '11:30') }, MON7),
    { refusal: '그 시간에는 이미 정해진 일정이 있어요. 다른 시간을 골라 주세요.' });
  data = { ...data, life: [...data.life, WALK] };
  assert.deepEqual(movePlan(data, reading.id, { start: at(6, '15:00'), end: at(6, '17:00') }, MON7),
    { refusal: '그 시간으로 옮기면 보호 일정을 지킬 시간이 모자라요.' });
});

test('D23: a 할 일 plan cannot go past its deadline, checked last as iOS does at the write', () => {
  const data = week();
  const placed = addPlan(data, { item: 'slides', start: at(2, '20:00'), end: at(2, '21:00') }, MON7);
  const after = apply(data, placed.patch);
  // 발표 자료 is due Thursday 18:00; Thursday 19:00–21:00 is free.
  assert.deepEqual(movePlan(after, placed.plan.id, { start: at(3, '19:00'), end: at(3, '20:00') }, MON7), { refusal: '마감 뒤로는 옮길 수 없어요.' });
  assert.ok(movePlan(after, placed.plan.id, { start: at(2, '20:00'), end: at(2, '20:45') }, MON7).patch);
});

test('a plan moved to another week becomes the user\'s there and is cancelled where it was', () => {
  const data = week();
  const reading = planOf(data, 'reading', 2);
  const out = movePlan(data, reading.id, { start: '2026-12-15T19:00', end: '2026-12-15T20:00' }, MON7);
  const after = apply(data, out.patch);
  assert.equal(findPlan(after, reading.id).plan.state, 'cancelled');
  const next = after.weeks.find((w) => w.week === '2026-12-14');
  assert.deepEqual(next.plans.find((p) => p.id === out.plan.id), { ...out.plan, item: 'reading', day: 1, start: 1140, end: 1200, source: 'user', state: 'planned', pinned: true });
});

test('an end past midnight cannot be kept on a plan, which ends by its day\'s end', () => {
  const data = week();
  const reading = planOf(data, 'reading', 2);
  assert.deepEqual(movePlan(data, reading.id, { start: at(2, '23:00'), end: at(3, '00:30') }, MON7), { refusal: '같은 날 종료 시간을 시작보다 늦게 정해 주세요.' });
  // Ending at midnight is its day's end (here over 잠, so it asks first).
  assert.equal(movePlan(data, reading.id, { start: at(2, '23:00'), end: at(3, '00:00') }, MON7).refusal, undefined);
});

// ---- + 일정 › 기존 항목 (A43–A45)

test('A43: 기존 항목 offers 할 일 still to do, alone or in an open project, then every 루틴 in an active 카테고리', () => {
  let data = week();
  assert.deepEqual(scheduleChoices(data).map((c) => [c.key, c.note, c.category]), [
    ['slides', '프로젝트 · 팀 프로젝트', '학업'], ['report', '프로젝트 · 팀 프로젝트', '학업'], ['homework', '프로젝트 · 과제', '학업'],
    ['exercise', '루틴 · 건강', '건강'], ['guitar', '루틴 · 취미', '취미'], ['reading', '루틴 · 취미', '취미'], ['english', '루틴 · 성장', '성장'],
  ]);
  data = {
    ...data,
    tasks: [...data.tasks.map((t) => (t.id === 'slides' ? { ...t, status: 'done' } : t)),
      { ...data.tasks[0], id: 'alone', title: '서류', project: null, category: 'health', order: 9 },
      { ...data.tasks[0], id: 'held', title: '보류', project: null, category: 'health', status: 'hold', order: 10 }],
    projects: data.projects.map((p) => (p.key === 'assignment' ? { ...p, status: 'done' } : p)),
    routines: data.routines.map((r) => (r.key === 'guitar' ? { ...r, level: 'rest' } : r.key === 'reading' ? { ...r, archived: true } : r)),
    categories: data.categories.map((c) => (c.key === 'growth' ? { ...c, archived: true } : c)),
  };
  assert.deepEqual(scheduleChoices(data).map((c) => [c.key, c.note]), [
    ['report', '프로젝트 · 팀 프로젝트'], ['alone', '할 일'], ['exercise', '루틴 · 건강'], ['guitar', '루틴 · 취미'],
  ]);
  // A 루틴 with no 카테고리 reads as iOS's does, with nothing after the dot.
  data = { ...data, routines: data.routines.map((r) => (r.key === 'exercise' ? { ...r, category: null } : r)) };
  assert.equal(scheduleChoices(data).find((c) => c.key === 'exercise').note, '루틴 · ');
});

test('A44 A45: 기존 항목 places the 할 일 or 루틴 as the user\'s own block, any length, past times too', () => {
  const data = week();
  const out = addPlan(data, { item: 'guitar', start: at(0, '20:00'), end: at(0, '21:45') }, at(2, '12:00'));
  assert.deepEqual(out.plan, { ...out.plan, item: 'guitar', day: 0, start: 1200, end: 1305, source: 'user', slot: null, task: null, state: 'planned', by: null, pinned: true });
  const task = addPlan(data, { item: 'report', start: at(5, '19:00'), end: at(5, '21:00') }, MON7);
  assert.equal(task.plan.task, 'report');
});

test('A45: 기존 항목 over an 일정 is refused; over a plan or a 보호 일정 it asks first, with what stands there', () => {
  const data = week(event('e2', '회의', at(3, '10:00'), at(3, '11:00')));
  assert.deepEqual(addPlan(data, { item: 'report', start: at(3, '10:30'), end: at(3, '11:30') }, MON7),
    { refusal: '이미 정해진 일정과 겹쳐요. 시간을 바꿔 주세요.' });
  const exercise = planOf(data, 'exercise', 2);
  const asked = addPlan(data, { item: 'report', start: at(2, '18:30'), end: at(2, '19:30') }, MON7);
  assert.deepEqual(asked, { review: { plans: [{ id: exercise.id, title: '운동' }], life: ['저녁 18:00–19:00'] } });
  const saved = addPlan(data, { item: 'report', start: at(2, '18:30'), end: at(2, '19:30') }, MON7, asked.review);
  assert.equal(findPlan(apply(data, saved.patch), exercise.id).plan.state, 'planned');
  assert.deepEqual(addPlan(withPlan(data, exercise.id, { pinned: true }), { item: 'report', start: at(2, '18:30'), end: at(2, '19:30') }, MON7, asked.review),
    { refusal: '이미 정해진 일정과 겹쳐요. 시간을 바꿔 주세요.' });
  assert.deepEqual(addPlan(withPlan(data, exercise.id, { state: 'removed' }), { item: 'report', start: at(2, '18:30'), end: at(2, '19:30') }, MON7, asked.review),
    { refusal: '일정이 바뀌었어요. 겹침을 다시 확인해 주세요.' });
});

test('A45: a 할 일 cannot be placed past its deadline or its project\'s', () => {
  let data = week();
  assert.deepEqual(addPlan(data, { item: 'slides', start: at(3, '19:00'), end: at(3, '20:00') }, MON7), { refusal: '마감 뒤로는 넣을 수 없어요.' });
  // 보고서 정리 is due Sunday; 팀 프로젝트 on Thursday, so Friday is past it.
  data = { ...data, projects: data.projects.map((p) => (p.key === 'team' ? { ...p, due: '2026-12-10' } : p)) };
  assert.deepEqual(addPlan(data, { item: 'report', start: at(4, '20:00'), end: at(4, '21:00') }, MON7), { refusal: '마감 뒤로는 넣을 수 없어요.' });
  assert.ok(addPlan(data, { item: 'report', start: at(3, '22:00'), end: at(3, '23:00') }, MON7).patch);
});

test('preflight reads a week not stamped yet as it would be written', () => {
  const data = week();
  const out = preflight(data, { start: '2026-12-16T19:30', end: '2026-12-16T20:30' }, MON7, { docs: [stampWeek(data, '2026-12-14')] });
  assert.deepEqual(out.plans.map((p) => p.title), ['운동']);
});

// ---- 일정 상세 of a plan (D17–D22, D26), and of an 일정 in a project (D5)

test('D17 D18 D19: a plan\'s kind, its 카테고리 and who decides it, and whose name the title is', () => {
  const data = week();
  const doc = data.weeks[0];
  const reading = planOf(data, 'reading', 2);
  assert.deepEqual(planDetail(data, doc, reading, MON7), {
    kind: '루틴', icon: 'routine', category: 'hobby', locked: false, owner: { kind: 'routine', key: 'reading' },
    canMove: true, pinnedAhead: false, canCancel: true,
  });
  const team = planOf(data, 'team', 3);
  assert.deepEqual(planDetail(data, doc, team, MON7),
    { kind: '프로젝트 할 일', icon: 'checklist', category: 'study', locked: true, owner: null, canMove: true, pinnedAhead: false, canCancel: true });
  const placed = apply(data, addPlan(data, { item: 'report', start: at(5, '19:00'), end: at(5, '20:00') }, MON7).patch);
  const report = placed.weeks[0].plans.find((p) => p.item === 'report');
  assert.deepEqual(planDetail(placed, placed.weeks[0], report, MON7),
    { kind: '일정', icon: 'pin', category: 'study', locked: true, owner: { kind: 'task', key: 'report' }, canMove: true, pinnedAhead: false, canCancel: true });
});

test('D22 D26: 계획 취소 for any planned plan, a pencil only before it starts with no record, 다시 맡기기 for a pinned Marune plan ahead', () => {
  const data = week();
  const reading = planOf(data, 'reading', 2);
  const later = planDetail(record(data, reading.id, 'done'), data.weeks[0], reading, at(2, '22:30'));
  assert.deepEqual([later.canMove, later.canCancel, later.pinnedAhead], [false, true, false]);
  const pinned = { ...reading, pinned: true };
  assert.equal(planDetail(data, data.weeks[0], pinned, MON7).pinnedAhead, true);
  assert.equal(planDetail(data, data.weeks[0], { ...pinned, source: 'user' }, MON7).pinnedAhead, false);
  assert.equal(planDetail(data, data.weeks[0], pinned, at(2, '21:00')).pinnedAhead, false);
});

test('D20: 실행 시간 and 계획 대비 as iOS writes the record: a tap 완료 is the plan\'s length and 100%', () => {
  assert.deepEqual(recordRows({ status: 'done', minutes: null }, 60), [['실행 시간', '1시간 0분'], ['계획 대비', '100%']]);
  assert.deepEqual(recordRows({ status: 'done', minutes: 50 }, 60), [['실행 시간', '50분']]);
  assert.deepEqual(recordRows({ status: 'partial', minutes: 45 }, 60), [['실행 시간', '45분']]);
  assert.deepEqual(recordRows({ status: 'missed', minutes: null }, 60), [['실행 시간', '0분']]);
});

test('D5: an 일정 in a project shows the project\'s 카테고리, locked', () => {
  const data = week();
  assert.deepEqual(eventCategory(data, event('e1', '회의', at(1, '10:00'), at(1, '11:00'), { project: 'team', category: 'health' })), { category: 'study', locked: true });
  assert.deepEqual(eventCategory(data, event('e1', '회의', at(1, '10:00'), at(1, '11:00'), { category: 'health' })), { category: 'health', locked: false });
  assert.deepEqual(eventCategory(data, event('e1', '회의', at(1, '10:00'), at(1, '11:00'), { project: 'gone', category: 'health' })), { category: 'health', locked: false });
});

test('A24: + 일정 starts today at the next whole hour for an hour, or at the time a calendar opened it on', async () => {
  const { firstTimes } = await import('../app/plan/logic/event.js');
  assert.deepEqual(firstTimes('2026-12-09', 14 * 60 + 20.5), { day: '2026-12-09', start: 900, end: 960 });
  assert.deepEqual(firstTimes('2026-12-09', 15 * 60), { day: '2026-12-09', start: 900, end: 960 });
  assert.deepEqual(firstTimes('2026-12-09', 15 * 60 + 0.01), { day: '2026-12-09', start: 960, end: 1020 });
  assert.deepEqual(firstTimes('2026-12-09', 22 * 60 + 10), { day: '2026-12-09', start: 1380, end: 0 });
  assert.deepEqual(firstTimes('2026-12-09', 23 * 60 + 10), { day: '2026-12-10', start: 0, end: 60 });
  assert.deepEqual(firstTimes('2026-12-09', 600, { date: '2026-12-12', start: 1140 }), { day: '2026-12-12', start: 1140, end: 1200 });
});

test('A45: 기존 항목\'s question reads as iOS\'s review without a usual week', async () => {
  const { itemReviewText } = await import('../app/plan/logic/event.js');
  assert.deepEqual(itemReviewText({ plans: [{ id: 'p1', title: '운동' }], life: ['저녁 18:00–19:00'] }), {
    title: '겹치는 계획', plans: ['운동'],
    notes: ['확정하면 이 시간에는 새 일정이 먼저예요. 보호 일정은 그대로 두고, 계획도 이 시간을 비워 둬요.', '지금은 새 일정만 확정해요. 겹치는 계획은 따로 옮길 수 있어요.'],
  });
  assert.deepEqual(itemReviewText({ plans: [], life: ['저녁 18:00–19:00'] }), {
    title: '보호 일정과 겹쳐요', plans: [], notes: ['확정하면 이 시간에는 새 일정이 먼저예요. 보호 일정은 그대로 두고, 계획도 이 시간을 비워 둬요.'],
  });
});
