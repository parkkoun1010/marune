// What a visitor sees in the demo, computed from the event they enter: plans pushed out, bars against the usual
// week, deadline rows, at most three balance changes, 꼭 쉬는 시간 untouched, and the week after applying.
import test from 'node:test';
import assert from 'node:assert/strict';
import * as PRESET from '../demo/preset.js';
import { readWeek } from '../demo/week.js';
import { makeReport } from '../demo/report.js';
import { demoEvents } from '../engine/tools/demo-scenarios.mjs';

const t = (hhmm) => { const [h, m] = hhmm.split(':').map(Number); return h * 60 + m; };
const quick = (id) => PRESET.QUICK_EVENTS.find((q) => q.id === id);
const run = (event, preset = PRESET) => {
  const read = readWeek(event, preset);
  return { read, report: makeReport(read) };
};
const bar = (report, name) => [...report.bars, report.free].find((b) => b.name === name);
const restMinutes = (blocks) => blocks.filter((b) => b.kind === 'free' && b.protected).reduce((a, b) => a + b.end - b.start, 0);

test('the example week is on the 15-minute grid the engine is exact on', () => {
  const minutes = [PRESET.NOW, ...PRESET.SLOTS.flatMap((s) => [s.start, s.end, s.rest ?? 0]), ...PRESET.LIFE.flatMap((f) => [f.start, f.end]),
    ...PRESET.TASKS.map((x) => x.estimate), ...PRESET.QUICK_EVENTS.flatMap((q) => [q.start, q.end])];
  for (const m of minutes) assert.equal(m % 15, 0, `${m} is off the grid`);
});

test('with no new 일정 nothing is pushed out, every bar sits on its usual week, and nothing is proposed', () => {
  const { read, report } = run(null);
  assert.deepEqual(read.pushedOut, []);
  for (const b of [...report.bars, report.free]) assert.equal(b.now, b.usual, b.name);
  assert.deepEqual(report.changes, []);
  assert.ok(report.deadlines.every((d) => d.status === 'met'));
});

test('a weekday evening 일정 pushes out the plans it covers and the proposal brings their 카테고리 back', () => {
  const { read, report } = run(quick('weekday'));
  assert.deepEqual(read.pushedOut.map((p) => p.title), ['운동', '독서']);
  assert.equal(bar(report, '건강').now, 120);
  assert.equal(bar(report, '취미').now, 240);
  assert.ok(report.changes.length >= 1 && report.changes.length <= 3);
  assert.equal(bar(report, '건강').after, bar(report, '건강').usual);
  assert.equal(bar(report, '취미').after, bar(report, '취미').usual);
  assert.ok(read.lifeOverlap.includes('저녁'));
  for (const c of report.changes) assert.match(c.title, /^[월화수목금토일]요일 \d\d:\d\d .+ \d/);
});

test('an 일정 over a deadline task: the deadline is met first, before its due, with no count limit', () => {
  const { read, report } = run(quick('deadline'));
  assert.deepEqual(read.pushedOut.map((p) => p.title), ['팀 프로젝트']);
  const slides = report.deadlines.find((d) => d.id === 'slides');
  assert.equal(slides.status, 'metByChanges');
  assert.equal(slides.short, 120);
  const deadline = report.changes.filter((c) => c.phase === 'deadline');
  assert.ok(deadline.length >= 1);
  assert.equal(deadline.reduce((a, c) => a + (c.minutes.study ?? 0), 0), 120);
  for (const c of deadline) assert.ok(c.day * 1440 + c.end <= slides.due, c.title);
  assert.equal(bar(report, '학업').after, bar(report, '학업').usual);
});

test('a deadline no room can save is said plainly, with its shortfall', () => {
  const tight = { ...PRESET, ITEMS: PRESET.ITEMS.map((it) => (it.key === 'team' ? { ...it, availability: { kind: 'usualSlots' } } : it)) };
  const { report } = run(quick('deadline'), tight);
  const slides = report.deadlines.find((d) => d.id === 'slides');
  assert.equal(slides.status, 'short');
  assert.equal(slides.short, 120);
  assert.deepEqual(report.changes.filter((c) => c.phase === 'deadline'), []);
});

test('a weekend-long 일정 can use 자유 but never 꼭 쉬는 시간, and keeps to three balance changes', () => {
  const { read, report } = run(quick('weekend'));
  assert.equal(read.pushedOut.length, 3);
  assert.ok(report.changes.filter((c) => c.phase === 'balance').length <= 3);
  assert.equal(restMinutes(report.after), restMinutes(report.before));
  assert.equal(report.protectedFree, restMinutes(report.before));
  assert.ok(report.deadlines.every((d) => d.status !== 'short'));
});

test('an 일정 outside waking hours pushes nothing out and proposes nothing', () => {
  const { read, report } = run({ day: 4, start: t('23:15'), end: t('24:00'), title: '밤 통화' });
  assert.deepEqual(read.pushedOut, []);
  assert.deepEqual(report.changes, []);
  assert.deepEqual(read.lifeOverlap, ['잠']);
});

test('across every demo event: proposals stay inside waking hours, after now, off 꼭 쉬는 시간, and within the limits', () => {
  for (const event of demoEvents()) {
    const { read, report } = run(event);
    const moves = report.proposal.moves;
    assert.ok(moves.filter((m) => m.phase === 'balance').length <= 3);
    assert.ok(moves.filter((m) => m.phase === 'deadline').length <= 8);
    for (const m of moves.filter((x) => x.item != null)) {
      assert.ok(m.start >= 450 && m.end <= 1380, `${event?.id} ${m.item} ${m.start}`);
      assert.ok(m.day * 1440 + m.start >= read.now);
    }
    assert.equal(restMinutes(report.after), restMinutes(report.before), event?.id);
  }
});
