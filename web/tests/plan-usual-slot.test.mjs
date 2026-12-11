// The 평소 시간표 slot sheet's draft, as iOS's UsualWeekSlotDraft (UsualWeekSlotSheet.swift).
import assert from 'node:assert/strict';
import test from 'node:test';

import { canSave, changesAvailability, changesSlot, draftOf, keepFreeTime, newDraft, pick, shapeOf, windowsText } from '../app/plan/logic/usual-slot.js';

const data = {
  categories: [],
  routines: [{ key: 'run', title: '달리기', minutes: 45, category: null, availability: { kind: 'usualSlots' }, archived: false }],
  projects: [{ key: 'team', title: '팀 발표', category: null, status: 'focus', availability: { kind: 'anytime' }, archived: false }],
  tasks: [{ id: 'slides', title: '슬라이드', project: 'team', status: 'todo' }],
};

test('a new slot points to nothing, so it saves nothing until an item is picked', () => {
  const draft = newDraft(2, 1140, 60);
  assert.deepEqual([draft.what, draft.days, draft.start, draft.length], [null, [2], 1140, 60]);
  assert.equal(shapeOf(data, draft), null);
  assert.equal(canSave(data, draft), false);
  const team = pick(data, draft, { kind: 'item', key: 'team' });
  assert.deepEqual(shapeOf(data, team), { item: 'team', shortenable: false, travelBefore: 0, travelAfter: 0, days: [2], start: 1140, end: 1200 });
  assert.equal(canSave(data, team), true);
});

test('a routine keeps its one length: picking it takes that length, and it is never shortened', () => {
  const run = pick(data, { ...newDraft(0, 420, 60), shortenable: true }, { kind: 'item', key: 'run' });
  assert.equal(run.length, 45);
  assert.equal(shapeOf(data, run).shortenable, false);
});

test('자유 keeps all of its time or none; the fields of every kind stay while another is picked', () => {
  const slot = { id: 's1', free: true, rest: 120, days: [5, 4], start: 1260, end: 1380 };
  const draft = draftOf(data, slot);
  assert.equal(draft.keepsFreeTime, true);
  assert.equal(changesSlot(data, draft), false);
  assert.equal(canSave(data, draft), false);
  assert.deepEqual(shapeOf(data, draft), { free: true, rest: 120, days: [4, 5], start: 1260, end: 1380 });
  assert.equal(shapeOf(data, keepFreeTime(draft, false)).rest, 0);
  const moved = { ...draft, start: 1200 };
  assert.equal(changesSlot(data, moved), true);
  const buffer = pick(data, draft, { kind: 'buffer' });
  assert.deepEqual(shapeOf(data, buffer), { buffer: true, days: [4, 5], start: 1260, end: 1380 });
  assert.equal(pick(data, buffer, { kind: 'free' }).keepsFreeTime, true);
});

test('a web 자유 slot that keeps only its last minutes keeps them until 꼭 쉬는 시간 is set again', () => {
  const draft = draftOf(data, { id: 's3', free: true, rest: 60, days: [0], start: 1200, end: 1380 });
  assert.equal(draft.keepsFreeTime, true);
  assert.equal(changesSlot(data, draft), false);
  assert.equal(shapeOf(data, { ...draft, start: 1140 }).rest, 60);
  assert.equal(shapeOf(data, { ...draft, length: 30 }).rest, 30);
  assert.equal(shapeOf(data, keepFreeTime(draft, true)).rest, 180);
});

test('a slot that would end after midnight, or has no day, cannot be saved', () => {
  const late = pick(data, newDraft(0, 1410, 60), { kind: 'buffer' });
  assert.equal(canSave(data, late), false);
  assert.equal(canSave(data, { ...late, length: 30 }), true);
  assert.equal(canSave(data, { ...late, length: 30, days: [] }), false);
});

test('a routine or project sets its 할 수 있는 시간 here; a change of that alone saves without the slot', () => {
  const slot = { id: 's2', item: 'team', shortenable: true, travelBefore: 15, days: [1], start: 600, end: 720 };
  const draft = draftOf(data, slot);
  assert.deepEqual([draft.shortenable, draft.travelBefore, draft.travelAfter, draft.availability], [true, 15, 0, { kind: 'anytime' }]);
  const usual = { ...draft, availability: { kind: 'usualSlots' } };
  assert.equal(changesAvailability(data, usual), true);
  assert.equal(changesSlot(data, usual), false);
  assert.equal(canSave(data, usual), true);
  // A 할 일 takes its project's, so it sets none.
  const task = pick(data, draft, { kind: 'item', key: 'slides' });
  assert.equal(task.availability, null);
  assert.equal(changesAvailability(data, { ...task, availability: { kind: 'anytime' } }), false);
});

test('직접 정한 시간 reads as iOS writes it: a run of days as 월–금, the same days once', () => {
  const byDay = (days, spans) => Object.fromEntries(days.map((d) => [d, spans]));
  assert.equal(windowsText({ kind: 'windows', byDay: { ...byDay([0, 1, 2, 3, 4], [[420, 720], [1320, 1440]]), 6: [[720, 1260]] } }),
    '월–금 07:00–12:00, 22:00–24:00, 일 12:00–21:00');
  assert.equal(windowsText({ kind: 'windows', byDay: byDay([0, 1, 2, 3, 4, 5, 6], [[540, 600]]) }), '매일 09:00–10:00');
  assert.equal(windowsText({ kind: 'windows', byDay: byDay([5, 6], [[540, 600]]) }), '토, 일 09:00–10:00');
  assert.equal(windowsText({ kind: 'windows', byDay: byDay([0, 2], [[540, 600]]) }), '월, 수 09:00–10:00');
});
