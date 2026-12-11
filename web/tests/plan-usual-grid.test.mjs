// The 보통 주 editor's grid and totals, as iOS's UsualWeekGridLayout, UsualWeekGrid.tapEmpty, and UsualWeekTotalsCard.
// Run from web/: node --test tests/plan-usual-grid.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { fillOf } from '../core/look.js';
import { emptyData } from '../core/model.js';
import { emptySlot, gridLayout, totals } from '../app/plan/logic/usual-grid.js';

const DATE = '2026-12-10';
const life = (o) => ({ id: 'l', title: '수업', days: [0], start: 540, end: 720, need: null, from: null, to: null,
  travelBefore: 0, travelAfter: 0, category: null, project: null, ...o });

function seed() {
  const data = emptyData();
  const at = '2026-12-01T00:00:00.000Z';
  data.categories = [
    { key: 'study', name: '공부', color: '#4F7CFF', parent: null, archived: false, order: 1, createdAt: at },
    { key: 'health', name: '건강', color: '#067D4D', parent: null, archived: false, order: 0, createdAt: at },
    { key: 'gym', name: '헬스', color: '#067D4D', parent: 'health', archived: false, order: 0, createdAt: at },
    { key: 'old', name: '옛것', color: '#C2410C', parent: null, archived: true, order: 2, createdAt: at },
  ];
  const base = { notes: '', availability: { kind: 'usualSlots' }, archived: false, order: 0, createdAt: at };
  data.routines = [{ ...base, key: 'run', title: '달리기', category: 'gym', project: null, level: 'maintain', minutes: 60, weeklyTarget: 3, minimumCount: null }];
  data.projects = [
    { ...base, key: 'team', title: '팀 발표', category: 'study', status: 'focus', due: null },
    { ...base, key: 'past', title: '옛 프로젝트', category: 'old', status: 'focus', due: null },
  ];
  const task = { notes: '', critical: false, estimate: 60, due: null, doneAt: null, status: 'todo', order: 0, createdAt: at };
  data.tasks = [{ ...task, id: 'slides', title: '슬라이드', project: 'team', category: null }, { ...task, id: 'mail', title: '메일', project: null, category: null }];
  return data;
}

const run = { id: 'a', item: 'run', days: [2, 0], start: 1140, end: 1200, shortenable: false };

test('seven columns, Monday first: slots on each of their days, and each fixed 보호 일정 cut to its day, wrapping into Monday', () => {
  const data = seed();
  data.life = [
    life({ id: 'sleep', title: '수면', days: [6], start: 1380, end: 1860 }),
    life({ id: 'flex', title: '점심', days: [0], start: 720, end: 840, need: 30 }),
    life({ id: 'over', title: '지난 수업', to: '2026-12-09' }),
  ];
  const layout = gridLayout(data, [run, { id: 'b', buffer: true, days: [0], start: 360, end: 420 }], DATE);
  assert.equal(layout.firstMinute, 360);
  assert.deepEqual(layout.days.map((d) => d.day), [0, 1, 2, 3, 4, 5, 6]);
  assert.deepEqual(layout.days[0].blocks.map((b) => [b.title, b.start, b.end]), [['수면', 0, 420], ['완충', 360, 420], ['달리기', 1140, 1200]]);
  assert.deepEqual(layout.days[6].blocks.map((b) => [b.title, b.start, b.end, b.slot]), [['수면', 1380, 1440, null]]);
  assert.deepEqual(layout.days[2].blocks.map((b) => b.title), ['달리기']);
});

test('the grid opens at 07:00, or at the hour of an earlier slot; what ends before it is not drawn', () => {
  const data = seed();
  data.life = [life({ id: 'early', title: '새벽', start: 300, end: 360 })];
  assert.equal(gridLayout(data, [run], DATE).firstMinute, 420);
  assert.equal(gridLayout(data, [], DATE).firstMinute, 420);
  assert.deepEqual(gridLayout(data, [run], DATE).days[0].blocks.map((b) => b.title), ['달리기']);
  assert.equal(gridLayout(data, [{ ...run, start: 390, end: 450 }], DATE).firstMinute, 360);
});

test('a slot takes its kind and its 카테고리 color as the timeline draws it', () => {
  const data = seed();
  const slots = [
    run, { id: 't', item: 'team', days: [1], start: 600, end: 660, shortenable: true },
    { id: 's', item: 'slides', days: [1], start: 700, end: 760, shortenable: false },
    { id: 'm', item: 'mail', days: [1], start: 800, end: 860, shortenable: false },
    { id: 'p', item: 'past', days: [1], start: 900, end: 960, shortenable: false },
  ];
  const fills = Object.fromEntries(gridLayout(data, slots, DATE).days[1].blocks.map((b) => [b.title, b.look.fill]));
  assert.deepEqual(fills, {
    '팀 발표': fillOf('#4F7CFF', 0.8), 슬라이드: fillOf('#4F7CFF', 0.8), 메일: fillOf('#4C42C2', 0.3), '옛 프로젝트': fillOf('#4C42C2', 0.8),
  });
  assert.equal(gridLayout(data, slots, DATE).days[0].blocks[0].look.fill, fillOf('#067D4D', 0.52));
});

test('the spoken label gives the day and time, and 줄여도 됨 or 꼭 쉬는 시간 when it is so', () => {
  const data = seed();
  const slots = [
    { ...run, shortenable: true, days: [0] }, { id: 'f', free: true, days: [0], start: 1260, end: 1440, rest: 180 },
    { id: 'g', free: true, days: [1], start: 1260, end: 1380, rest: 0 },
  ];
  const labels = gridLayout(data, slots, DATE).days.flatMap((d) => d.blocks.map((b) => b.label));
  assert.deepEqual(labels, ['달리기, 월 19:00–20:00, 줄여도 됨', '자유, 월 21:00–24:00, 꼭 쉬는 시간', '자유, 화 21:00–23:00']);
  assert.deepEqual(gridLayout(data, slots, DATE).days[0].blocks[1].look, { kind: 'free', keepsFreeTime: true });
});

test('a tap on empty time makes a slot on the quarter hour, an hour long or up to the next block; none on a block', () => {
  const blocks = [{ start: 540, end: 720 }, { start: 1140, end: 1200 }];
  assert.deepEqual(emptySlot(blocks, 420, 50), { start: 465, length: 60 });
  assert.deepEqual(emptySlot(blocks, 420, 89), { start: 495, length: 45 });
  assert.equal(emptySlot(blocks, 420, 150), null);
  assert.deepEqual(emptySlot([], 420, 1015), { start: 1425, length: 15 });
  assert.equal(emptySlot([], 420, 1020), null);
});

test('totals: each 카테고리 with time, in its order, then 카테고리 없음, and always 자유, 꼭 쉬는 시간, and 완충', () => {
  const data = seed();
  const slots = [
    run, { id: 't', item: 'team', days: [1, 3], start: 600, end: 690, shortenable: true },
    { id: 'm', item: 'mail', days: [1], start: 800, end: 830, shortenable: false },
    { id: 'p', item: 'past', days: [1], start: 900, end: 960, shortenable: false },
    { id: 'f', free: true, days: [5, 6], start: 600, end: 780, rest: 60 },
  ];
  assert.deepEqual(totals(data, slots).map((r) => [r.title, r.minutes, r.swatch.color ?? r.swatch.kind]), [
    ['건강', 120, '#067D4D'], ['공부', 180, '#4F7CFF'], ['옛것', 60, '#4C42C2'], ['카테고리 없음', 30, '#4C42C2'],
    ['자유', 360, 'free'], ['꼭 쉬는 시간', 120, 'keptFree'], ['완충', 0, 'buffer'],
  ]);
});
