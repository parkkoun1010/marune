// Today's 일 and 주 as iOS's ScheduleCalendarViewModel and its presentation: where ‹ › and 일·주·월·년 take the
// calendar (T4, T6, T7), the hour a day first opens at (T21), and what a day draws and how (T27, T30–T36).
// Run from web/: node --test tests/today-views-timeline.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { dateTitle, goToday, heading, initialHour, pickDate, setMode, step, timelineDays, weekdayLabel } from '../app/plan/logic/timeline.js';

const TODAY = '2026-12-09'; // a Wednesday
const day = (date) => ({ date, month: date.slice(0, 7), mode: 'day' });

test('월\'s ‹ › moves only the month in view, so 일 comes back to the day chosen before (T7)', () => {
  let pos = setMode(day(TODAY), 'month');
  pos = step(step(pos, 1), 1);
  assert.deepEqual(pos, { date: TODAY, month: '2027-02', mode: 'month' });
  assert.deepEqual(heading(pos, TODAY), { title: '2027년 2월', unit: '달', holdsToday: false });
  pos = setMode(pos, 'day');
  assert.equal(heading(pos, TODAY).title, '12월 9일 수요일');
  // 월 from 일 shows the chosen date's month again.
  assert.equal(setMode(pos, 'month').month, '2026-12');
});

test('년 keeps the month 월 showed; from 일 or 주 it takes the chosen date\'s; its ‹ › moves the date a year too (T7)', () => {
  const fromMonth = setMode({ date: TODAY, month: '2027-03', mode: 'month' }, 'year');
  assert.equal(heading(fromMonth, TODAY).title, '2027년');
  assert.equal(setMode({ date: TODAY, month: '2027-03', mode: 'week' }, 'year').month, '2026-12');
  // A leap day a year on is the last day of February.
  assert.deepEqual(step({ date: '2024-02-29', month: '2024-05', mode: 'year' }, 1), { date: '2025-02-28', month: '2025-05', mode: 'year' });
});

test('주 is titled by the chosen date\'s week with spaces around the dash, and ‹ › moves seven days (T4, T6)', () => {
  const pos = { date: TODAY, month: '2026-12', mode: 'week' };
  assert.deepEqual(heading(pos, TODAY), { title: '12월 7일 – 12월 13일', unit: '주', holdsToday: true });
  assert.equal(step(pos, 1).date, '2026-12-16');
  assert.equal(heading({ ...pos, date: '2026-12-13' }, TODAY).holdsToday, true);
  assert.equal(heading({ ...pos, date: '2026-12-14' }, TODAY).holdsToday, false);
});

test('a date picked in the title\'s picker moves the month in view only in 월 and 년; 오늘 moves both', () => {
  assert.deepEqual(pickDate(day(TODAY), '2027-01-20'), { date: '2027-01-20', month: '2026-12', mode: 'day' });
  assert.deepEqual(pickDate({ date: TODAY, month: '2026-12', mode: 'month' }, '2027-01-20'), { date: '2027-01-20', month: '2027-01', mode: 'month' });
  assert.deepEqual(goToday({ date: '2027-01-20', month: '2027-04', mode: 'month' }, TODAY), { date: TODAY, month: '2026-12', mode: 'month' });
  assert.equal(heading({ date: '2027-01-20', month: '2026-12', mode: 'month' }, TODAY).holdsToday, true);
});

test('주\'s date header reads "E d" and names its whole date for the 일 it opens (T59, T60)', () => {
  assert.equal(weekdayLabel('2026-12-09'), '수 9');
  assert.equal(weekdayLabel('2026-12-13'), '일 13');
  assert.equal(dateTitle('2026-12-09'), '2026년 12월 9일');
});

test('a day first opens two hours before now on today, an hour before its first block elsewhere, else at 08:00 (T21)', () => {
  assert.equal(initialHour(TODAY, `${TODAY}T10:00`, []), 8);
  assert.equal(initialHour(TODAY, `${TODAY}T01:30`, []), 0);
  const blocks = [{ start: 0, end: 420, starts: false }, { start: 570, end: 630, starts: true }, { start: 840, end: 900, starts: true }];
  // The sleep carried over from the night before is not where the day starts.
  assert.equal(initialHour('2026-12-10', `${TODAY}T10:00`, blocks), 8);
  assert.equal(initialHour('2026-12-10', `${TODAY}T10:00`, [{ start: 30, end: 60, starts: true }]), 0);
  assert.equal(initialHour('2026-12-10', `${TODAY}T10:00`, [blocks[0]]), 8);
});

// A week by hand: 학업 is blue, 건강 orange and archived, 취미 a light color of the user's.
const WEEK = '2026-12-07';
const plan = (id, item, dayIndex, start, end, extra = {}) => ({ id, item, day: dayIndex, start, end, source: 'usual', slot: null, task: null, state: 'planned', by: null, pinned: false, ...extra });
function data() {
  return {
    categories: [
      { key: 'study', name: '학업', color: '#1B76E7', parent: null, archived: false },
      { key: 'health', name: '건강', color: '#C74007', parent: null, archived: true },
      { key: 'hobby', name: '취미', color: '#FFE14D', parent: null, archived: false },
    ],
    routines: [{ key: 'run', title: '운동', category: 'study', minutes: 60 }, { key: 'draw', title: '그림', category: 'hobby', minutes: 60 }],
    projects: [{ key: 'thesis', title: '졸업 논문', category: 'study' }],
    tasks: [{ id: 'chapter', title: '2장 쓰기', project: 'thesis', category: null }, { id: 'laundry', title: '빨래', project: null, category: 'study' }],
    life: [
      { id: 'class', title: '수업', days: [2], start: 540, end: 720, need: null, from: null, to: null, travelBefore: 30, travelAfter: 0, category: null, project: null },
      { id: 'reading', title: '독서', days: [2], start: 1200, end: 1320, need: 60, from: null, to: null, travelBefore: 0, travelAfter: 15, category: null, project: null },
    ],
    events: [
      { id: 'dentist', title: '치과', start: '2026-12-09T13:00', end: '2026-12-09T14:00', category: 'health', project: null, location: '연세치과', notes: '' },
      { id: 'party', title: '송년회', start: '2026-12-08T23:00', end: '2026-12-09T01:00', category: 'study', project: null, location: '', notes: '' },
    ],
    weeks: [{ week: WEEK, plans: [
      plan('p-run', 'run', 2, 1140, 1200),
      plan('p-chapter', 'chapter', 2, 900, 1020, { source: 'balance', task: 'chapter' }),
      plan('p-laundry', 'laundry', 2, 1020, 1050),
      plan('p-thesis', 'thesis', 2, 600, 660, { source: 'deadline' }),
      plan('p-hand', 'laundry', 2, 1380, 1410, { source: 'user', pinned: true }),
      plan('p-draw', 'draw', 2, 1320, 1380, { source: 'user', pinned: true }),
      plan('p-pushed', 'run', 2, 480, 540, { state: 'pushed', by: 'dentist' }),
      plan('p-cancelled', 'run', 2, 420, 480, { state: 'cancelled' }),
    ] }],
    records: [{ id: 'rec:block:p-run', status: 'done' }, { id: 'rec:block:p-thesis', status: 'missed' }],
    memos: [], slots: [],
  };
}

test('a day draws its planned plans and 일정 as blocks; pushed and cancelled plans are not drawn (T33)', () => {
  const { blocks } = timelineDays(data(), [TODAY], `${TODAY}T10:00`).get(TODAY);
  assert.deepEqual(blocks.map((b) => b.title).sort(),
    ['2장 쓰기', '그림', '빨래', '빨래', '송년회', '운동', '졸업 논문', '치과'].sort());
});

test('each kind fills at iOS\'s strength in its 카테고리\'s color, with no border but the 일정\'s (T35, T36)', () => {
  const blocks = timelineDays(data(), [TODAY], `${TODAY}T10:00`).get(TODAY).blocks;
  const look = (id) => { const b = blocks.find((x) => x.ref.id === id); return { kind: b.kind, icon: b.icon, fill: b.fill, line: b.line }; };
  // #1B76E7 over midnight at 0.52, 0.80, 0.30.
  assert.deepEqual(look('p-run'), { kind: 'routine', icon: 'routine', fill: 'rgb(16, 65, 132)', line: null });
  assert.deepEqual(look('p-chapter'), { kind: 'projectTask', icon: null, fill: 'rgb(23, 96, 190)', line: null });
  assert.deepEqual(look('p-laundry'), { kind: 'task', icon: null, fill: 'rgb(12, 41, 87)', line: null });
  // An archived 카테고리 draws no color: an 일정 is slate with a slate border.
  assert.deepEqual(look('dentist'), { kind: 'fixedEvent', icon: 'pin', fill: 'rgb(40, 47, 77)', line: '#7A8CC4' });
});

test('a 할 일 placed by hand draws as an 일정, a routine placed by hand stays a routine (as iOS\'s directUser)', () => {
  const blocks = timelineDays(data(), [TODAY], `${TODAY}T10:00`).get(TODAY).blocks;
  const hand = blocks.find((b) => b.ref.id === 'p-hand');
  assert.deepEqual([hand.kind, hand.icon, hand.fill, hand.line], ['fixedEvent', 'pin', 'rgb(12, 41, 87)', '#1B76E7']);
  assert.equal(blocks.find((b) => b.ref.id === 'p-draw').kind, 'routine');
});

test('a light color of the user\'s takes the dark ink; a block of 못 함 dims to 0.62 of its strength', () => {
  const blocks = timelineDays(data(), [TODAY], `${TODAY}T10:00`).get(TODAY).blocks;
  assert.equal(blocks.find((b) => b.ref.id === 'p-draw').dark, true);
  assert.equal(blocks.find((b) => b.ref.id === 'p-run').dark, false);
  const missed = blocks.find((b) => b.ref.id === 'p-thesis');
  // #1B76E7 at 0.80 × 0.62 = 0.496 over midnight.
  assert.deepEqual([missed.status, missed.dim, missed.fill], ['missed', true, 'rgb(16, 62, 127)']);
});

test('a block reads its name, time, kind, how fixed it is, its record, and its place, as iOS\'s', () => {
  const blocks = timelineDays(data(), [TODAY], `${TODAY}T10:00`).get(TODAY).blocks;
  const label = (id) => blocks.find((b) => b.ref.id === id).label;
  assert.equal(label('dentist'), '치과, 13:00–14:00, 일정, 고정, 기록 없음, 연세치과');
  assert.equal(label('p-run'), '운동, 19:00–20:00, 루틴, 유동, 완료');
  assert.equal(label('p-hand'), '빨래, 23:00–23:30, 일정, 고정, 기록 없음');
  // The 일정 that began the night before keeps its whole time and does not start this day.
  const party = blocks.find((b) => b.ref.id === 'party');
  assert.deepEqual([party.start, party.end, party.starts, party.time], [0, 60, false, '23:00–01:00']);
});

test('보호 일정 draw as bands with their travel; a flexible one draws only its travel (T28–T30)', () => {
  const { bands } = timelineDays(data(), [TODAY], `${TODAY}T10:00`).get(TODAY);
  assert.deepEqual(bands.map((b) => [b.title, b.start, b.end]), [['이동', 510, 540], ['수업', 540, 720], ['이동', 1320, 1335]]);
  assert.equal(bands[1].label, '수업, 보호 일정, 반복 일정');
  assert.equal(bands[1].fill, 'rgba(122, 140, 196, 0.18)');
});

test('a day with no block and no band is empty; days of other weeks read their own week', () => {
  const days = timelineDays(data(), ['2026-12-12', '2026-12-16'], `${TODAY}T10:00`);
  assert.deepEqual([...days.keys()], ['2026-12-12', '2026-12-16']);
  assert.deepEqual(days.get('2026-12-12'), { blocks: [], bands: [] });
  assert.deepEqual(days.get('2026-12-16').bands.map((b) => b.title), ['이동', '수업', '이동']);
});

test('a plan or an 일정 can be moved until it starts, unless it has a record (T44)', () => {
  const blocks = timelineDays(data(), [TODAY], `${TODAY}T15:30`).get(TODAY).blocks;
  const movable = Object.fromEntries(blocks.map((b) => [b.ref.id, b.movable]));
  assert.deepEqual(movable, { party: false, 'p-thesis': false, dentist: false, 'p-chapter': false, 'p-laundry': true,
    'p-run': false, 'p-draw': true, 'p-hand': true });
});
