// The 보통 주 by date, as iOS's UsualWeekSlot.swift and ScheduleStoreActor+UsualWeek(Stamp).swift: a change from
// 이번 주부터 or 다음 주부터 ends the row in force before that day and starts a new one, and this week is stamped from
// what is in force each day. Run from web/: node --test tests/plan-usual.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { emptyData } from '../core/model.js';
import { changeStart, deleteSlot, inForce, inForceNextWeek, saveSlot, slotChoices, slotsOn, weekSlots } from '../core/usual.js';
import { readWeek, refillWeek, stampWeek, thisWeekDoc } from '../core/week.js';

const WEEK = '2026-12-07'; // Monday
const TODAY = '2026-12-10'; // Thursday
const run = { id: 'a', item: 'run', days: [0, 2, 4], start: 1140, end: 1200, shortenable: false };
/** A slot's shape as the sheet hands it over. */
const item = (o = {}) => ({ item: 'run', days: [0, 2, 4], start: 1140, end: 1200, shortenable: false, travelBefore: 0, travelAfter: 0, ...o });

function seed(slots = [run]) {
  const data = emptyData();
  const base = { notes: '', category: 'health', availability: { kind: 'usualSlots' }, createdAt: '2026-12-01T00:00:00.000Z' };
  data.categories = [{ key: 'health', name: '건강', color: '#067D4D', parent: null, archived: false, order: 0, createdAt: 'x' }];
  data.routines = [
    { ...base, key: 'run', title: '달리기', project: null, level: 'maintain', minutes: 60, weeklyTarget: 3, minimumCount: null, archived: false, order: 0 },
    { ...base, key: 'old', title: '옛 루틴', project: null, level: 'maintain', minutes: 60, weeklyTarget: 1, minimumCount: null, archived: true, order: 1 },
  ];
  data.projects = [
    { ...base, key: 'team', title: '팀 발표', status: 'focus', due: null, archived: false, order: 0 },
    { ...base, key: 'shipped', title: '끝난 일', status: 'done', due: null, archived: false, order: 1 },
  ];
  const task = { notes: '', category: null, critical: false, estimate: 60, due: null, doneAt: null, createdAt: 'x' };
  data.tasks = [
    { ...task, id: 'slides', title: '슬라이드', project: 'team', status: 'todo', order: 0 },
    { ...task, id: 'gone', title: '끝낸 할 일', project: 'team', status: 'done', order: 1 },
  ];
  data.slots = slots;
  return data;
}

test('a slot is in force from its first day through its last, and a day shows what is in force then', () => {
  const ended = { ...run, id: 'old', to: '2026-12-09' };
  const later = { ...run, id: 'new', start: 1200, end: 1260, from: TODAY };
  assert.equal(inForce(ended, '2026-12-09'), true);
  assert.equal(inForce(ended, TODAY), false);
  assert.equal(inForce(later, '2026-12-09'), false);
  assert.equal(inForce(later, TODAY), true);
  assert.equal(inForce(run, '2000-01-01'), true);
  const buffer = { id: 'b', buffer: true, days: [1], start: 600, end: 660 };
  assert.deepEqual(slotsOn([later, ended, buffer], TODAY).map((s) => s.id), ['b', 'new']);
});

test("a week's 보통 주 holds each slot on its days in force that week, without its dates", () => {
  const ended = { ...run, to: '2026-12-09' };
  const later = { ...run, id: 'b', start: 1200, end: 1260, from: TODAY };
  const nextWeek = { ...run, id: 'c', from: '2026-12-14' };
  assert.deepEqual(weekSlots([ended, later, nextWeek], WEEK), [
    { id: 'a', item: 'run', days: [0, 2], start: 1140, end: 1200, shortenable: false },
    { id: 'b', item: 'run', days: [4], start: 1200, end: 1260, shortenable: false },
  ]);
});

test('changes start today or next Monday; on a Sunday next Monday is tomorrow', () => {
  assert.deepEqual(changeStart('thisWeek', TODAY), { from: TODAY, dayBefore: '2026-12-09' });
  assert.deepEqual(changeStart('nextWeek', TODAY), { from: '2026-12-14', dayBefore: '2026-12-13' });
  assert.deepEqual(changeStart('nextWeek', '2026-12-13'), { from: '2026-12-14', dayBefore: '2026-12-13' });
});

test('이번 주부터 ends a slot in force before today yesterday and starts the change today as a new row', () => {
  const out = saveSlot(seed(), item({ start: 1200, end: 1260 }), { replacing: 'a', when: 'thisWeek', today: TODAY, id: 'n' });
  assert.deepEqual(out, {
    put: [{ ...run, to: '2026-12-09' }, { id: 'n', ...item({ start: 1200, end: 1260 }), from: TODAY, to: null }],
    thisWeek: true,
  });
});

test('a slot that starts today or later changes in place', () => {
  const out = saveSlot(seed([{ ...run, from: TODAY }]), item({ start: 1200, end: 1260 }), { replacing: 'a', when: 'thisWeek', today: TODAY, id: 'n' });
  assert.deepEqual(out.put, [{ id: 'a', ...item({ start: 1200, end: 1260 }), from: TODAY, to: null }]);
});

test('다음 주부터 keeps this week as it is and starts the change next Monday', () => {
  const out = saveSlot(seed(), item({ start: 1200, end: 1260 }), { replacing: 'a', when: 'nextWeek', today: TODAY, id: 'n' });
  assert.deepEqual(out.put.map((s) => [s.id, s.from ?? null, s.to]), [['a', null, '2026-12-13'], ['n', '2026-12-14', null]]);
  assert.equal(out.thisWeek, false);
});

test('a new slot starts on the day of the change', () => {
  const out = saveSlot(seed([]), item({ days: [1] }), { replacing: null, when: 'thisWeek', today: TODAY, id: 'n' });
  assert.deepEqual(out.put, [{ id: 'n', ...item({ days: [1] }), from: TODAY, to: null }]);
});

test('a save that changes nothing writes nothing', () => {
  assert.equal(saveSlot(seed(), item(), { replacing: 'a', when: 'thisWeek', today: TODAY, id: 'n' }), null);
  assert.equal(saveSlot(seed(), item({ days: [4, 0, 2] }), { replacing: 'a', when: 'nextWeek', today: TODAY, id: 'n' }), null);
});

test('the refusals: a gone slot, one ended before the change, an item that takes no new slot, midnight, overlap', () => {
  const sat = { id: 'sat', item: 'team', days: [5], start: 600, end: 720, shortenable: true, to: '2026-12-12' };
  const data = seed([run, sat]);
  const opts = { replacing: null, when: 'thisWeek', today: TODAY, id: 'n' };
  assert.deepEqual(saveSlot(data, item(), { ...opts, replacing: 'x' }), { error: 'slotNotFound' });
  assert.deepEqual(saveSlot(data, item({ item: 'team', days: [5], start: 600, end: 660, shortenable: true }), { ...opts, replacing: 'sat', when: 'nextWeek' }),
    { error: 'endsBeforeTheChange' });
  for (const key of ['old', 'shipped', 'gone', 'nothing']) {
    assert.deepEqual(saveSlot(data, item({ item: key, days: [1] }), opts), { error: 'targetUnavailable' }, key);
  }
  assert.deepEqual(saveSlot(data, item({ days: [1], start: 1395, end: 1455 }), opts), { error: 'endsAfterMidnight' });
  assert.deepEqual(saveSlot(data, item({ days: [0, 1], start: 1170, end: 1230 }), opts), { error: 'overlapsAnotherSlot' });
});

test('a slot keeps pointing to an item that takes no new slot', () => {
  const out = saveSlot(seed([{ ...run, item: 'old' }]), item({ item: 'old', days: [0] }), { replacing: 'a', when: 'thisWeek', today: TODAY, id: 'n' });
  assert.equal(out.put.at(-1).item, 'old');
});

test('slots overlap only on a weekday and minute of days both are in force; 보호 일정 never refuse a slot', () => {
  const data = seed([{ ...run, id: 'gone', days: [3], to: '2026-12-09' }]);
  data.life = [{ id: 'sleep', title: '수면', days: [3], start: 1140, end: 1200, need: null, from: null, to: null, travelBefore: 0, travelAfter: 0, category: null, project: null }];
  assert.ok(saveSlot(data, item({ days: [3] }), { replacing: null, when: 'thisWeek', today: TODAY, id: 'n' }).put);
});

test('지우기 ends a slot in force before the change and deletes one that starts on that day or later', () => {
  const data = seed([run, { ...run, id: 'b', days: [1], from: TODAY }]);
  assert.deepEqual(deleteSlot(data, 'a', { when: 'thisWeek', today: TODAY }), { put: [{ ...run, to: '2026-12-09' }], remove: [], thisWeek: true });
  assert.deepEqual(deleteSlot(data, 'b', { when: 'thisWeek', today: TODAY }), { put: [], remove: ['b'], thisWeek: true });
  assert.deepEqual(deleteSlot(data, 'a', { when: 'nextWeek', today: TODAY }), { put: [{ ...run, to: '2026-12-13' }], remove: [], thisWeek: false });
  assert.deepEqual(deleteSlot(data, 'x', { when: 'thisWeek', today: TODAY }), { error: 'slotNotFound' });
  assert.deepEqual(deleteSlot(seed([{ ...run, to: '2026-12-12' }]), 'a', { when: 'nextWeek', today: TODAY }), { error: 'endsBeforeTheChange' });
});

test('다음 주부터 is offered for a new slot and for one still in force next Monday', () => {
  assert.equal(inForceNextWeek(null, TODAY), true);
  assert.equal(inForceNextWeek(run, TODAY), true);
  assert.equal(inForceNextWeek({ ...run, to: '2026-12-13' }, TODAY), false);
  assert.equal(inForceNextWeek({ ...run, to: '2026-12-14' }, TODAY), true);
});

test('항목 offers the routines, projects, and 할 일 a slot may point to, and the one it points to now', () => {
  const data = seed();
  const titles = (choices) => Object.fromEntries(Object.entries(choices).map(([k, list]) => [k, list.map((x) => x.title)]));
  assert.deepEqual(titles(slotChoices(data, null)), { routines: ['달리기'], projects: ['팀 발표'], tasks: ['슬라이드'] });
  assert.deepEqual(titles(slotChoices(data, 'old')).routines, ['달리기', '옛 루틴']);
  assert.deepEqual(titles(slotChoices(data, 'gone')).tasks, ['슬라이드', '끝낸 할 일']);
  assert.equal(slotChoices(data, null).tasks[0].project, '팀 발표');
});

test('a week is stamped from what is in force each day', () => {
  const data = seed([{ ...run, to: '2026-12-09' }, { ...run, id: 'b', start: 1200, end: 1260, from: TODAY }]);
  const doc = stampWeek(data, WEEK, 'x');
  assert.deepEqual(doc.plans.map((p) => [p.slot, p.day, p.start]), [['a', 0, 1140], ['a', 2, 1140], ['b', 4, 1200]]);
  assert.deepEqual(doc.usual.slots.map((s) => [s.id, s.days]), [['a', [0, 2]], ['b', [4]]]);
});

test('이번 주부터 restamps from now: plans the slot no longer gives go, and pushed or cancelled ones stay', () => {
  const data = seed();
  let doc = stampWeek(data, WEEK, '2026-12-06T15:00:00.000Z');
  doc = { ...doc, plans: doc.plans.map((p) => (p.day === 4 ? { ...p, state: 'pushed' } : p)) };
  // Thursday 10:00: 달리기 moves to 20:00 from this week on.
  const change = saveSlot(data, item({ start: 1200, end: 1260 }), { replacing: 'a', when: 'thisWeek', today: TODAY, id: 'b' });
  const next = refillWeek({ ...data, slots: change.put }, doc, 3 * 1440 + 600);
  assert.deepEqual(next.plans.map((p) => [p.slot, p.day, p.start, p.state]),
    [['a', 0, 1140, 'planned'], ['a', 2, 1140, 'planned'], ['a', 4, 1140, 'pushed'], ['b', 4, 1200, 'planned']]);
  assert.deepEqual(next.usual.slots.map((s) => [s.id, s.days]), [['a', [0, 2]], ['b', [4]]]);
});

test('a slot changed in place gives nothing new on a date whose plan the user cancelled', () => {
  const data = seed([{ ...run, days: [3, 4], from: TODAY }]);
  let doc = stampWeek(data, WEEK, '2026-12-10T00:00:00.000Z');
  doc = { ...doc, plans: doc.plans.map((p) => (p.day === 4 ? { ...p, state: 'cancelled' } : p)) };
  const change = saveSlot(data, item({ days: [3, 4], start: 1200, end: 1260 }), { replacing: 'a', when: 'thisWeek', today: TODAY, id: 'n' });
  const next = refillWeek({ ...data, slots: change.put }, doc, 3 * 1440 + 600);
  assert.deepEqual(next.plans.map((p) => [p.day, p.start, p.state]), [[4, 1140, 'cancelled'], [3, 1200, 'planned']]);
});

test('opening the app stamps this week whole once, then only what it lacks; a week stamped before it began is stamped again', () => {
  const data = seed();
  const at = new Date(2026, 11, 10, 10);
  const first = thisWeekDoc(data, WEEK, at);
  assert.deepEqual(first.plans.map((p) => p.day), [0, 2, 4]);
  data.weeks = [first];
  assert.equal(thisWeekDoc(data, WEEK, at), null);
  // A slot added where the editor did not restamp the week is stamped at the next open, over the whole week.
  data.slots = [...data.slots, { id: 'b', item: 'team', days: [1], start: 600, end: 660, shortenable: false }];
  const topped = thisWeekDoc(data, WEEK, at);
  assert.deepEqual(topped.plans.slice(3).map((p) => [p.slot, p.day]), [['b', 1]]);
  assert.deepEqual(topped.usual.slots.map((s) => s.id), ['a', 'b']);
  // An older app stamped this week before it began: the plans nobody touched follow the 보통 주 in force now.
  const early = stampWeek({ ...data, slots: [{ ...run, start: 600, end: 660 }] }, WEEK, '2026-12-01T00:00:00.000Z');
  const restamped = thisWeekDoc({ ...data, weeks: [early] }, WEEK, at);
  assert.deepEqual(restamped.plans.filter((p) => p.item === 'run').map((p) => p.start), [1140, 1140, 1140]);
  assert.equal(restamped.stampedAt, at.toISOString());
  assert.equal(thisWeekDoc(seed([]), WEEK, at), null);
});

test("a stamped plan carries its slot's travel as 이동, and the item takes its slots' longest travel after", () => {
  const data = seed([{ ...run, travelBefore: 15, travelAfter: 30 }]);
  const read = readWeek(data, stampWeek(data, WEEK, 'x'), 0);
  assert.equal(read.items.find((i) => i.key === 'run').travelAfter, 30);
  const travel = read.blocks.filter((b) => b.kind === 'life' && b.key === '이동' && b.day === 0).map((b) => [b.start, b.end]);
  assert.deepEqual(travel, [[1125, 1140], [1200, 1230]]);
});
