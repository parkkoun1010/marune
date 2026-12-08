// Runs a scenario the way the Python model (U0 model.py) and the Swift test driver do: a week, then steps that
// each set `now`, change the week (an event, a late start, work that ran over, a new estimate) and take the
// proposal. Shared by the equivalence tests and the oracles' input format (tools/generate-scenarios.mjs).

import { AWAKE, UsualWeekEngine, WeekState, makeBlock } from './usual-week-engine.js';

/** model.py's add_event, late and overrun: each plan pushed out leaves whole and its span becomes 빈 시간, then `b` takes its span. */
export function occupy(s, b, pushing) {
  for (const x of s.blocks.filter((y) => y.day === b.day && y.kind === 'item' && pushing(y))) {
    s.take(x.id);
    s.add(makeBlock({ day: x.day, start: x.start, end: x.end, kind: 'empty', key: '빈 시간' }));
  }
  s.carve(b.day, b.start, b.end);
  s.add(b);
}

export function runStep(s, step) {
  switch (step.op) {
    case 'event':
      occupy(s, makeBlock({ day: step.day, start: step.start, end: step.end, kind: 'event', key: step.name }),
        (x) => x.start < step.end && step.start < x.end);
      break;
    case 'late':
      occupy(s, makeBlock({ day: step.day, start: AWAKE[0], end: step.wake, kind: 'missed', key: '늦잠' }),
        (x) => AWAKE[0] <= x.start && x.start < step.wake);
      break;
    case 'overrun':
      occupy(s, makeBlock({ day: step.day, start: step.start, end: step.end, kind: 'item', key: step.key }),
        (x) => x.start < step.end && step.start < x.end);
      break;
    case 'estimate':
      for (const t of s.tasks) if (t.pool === step.pool && t.name === step.name) t.estimate = step.minutes;
      break;
    default:
      break;
  }
}

export function engineFor(sc) {
  return new UsualWeekEngine({
    items: sc.items, categories: sc.categories, usualWeek: sc.usualWeek,
    deadlinesFromNow: !!sc.flags.deadlinesFromNow, coverOnce: !!sc.flags.coverOnce,
  });
}

const hex = (x) => {
  const f = new Float64Array([x]);
  return new BigUint64Array(f.buffer)[0].toString(16).padStart(16, '0');
};

export function moveOut(m) {
  return {
    phase: m.phase, day: m.day, item: m.item, start: m.start, end: m.end, travel: m.travel,
    cut: m.cut ? { block: m.cut.block, item: m.cut.item, start: m.cut.start, end: m.cut.end, length: m.cut.length } : null,
    removed: m.removed, buffer: m.buffer, empty: m.empty, free: m.free, gain: hex(m.gain),
  };
}

export function reportOut(p) {
  return {
    extra: Object.fromEntries(Object.entries(p.extra).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))),
    cover: p.cover.map((c) => ({ pool: c.pool, task: c.task, short: c.short, protected: c.protected })),
    short: p.short.map((x) => ({ item: x.item, minutes: x.minutes })),
    deadlines: p.deadlines.map((t) => ({ pool: t.pool, task: t.task, due: t.due, minutes: t.minutes })),
    free: p.free,
    protectedFree: p.protectedFree,
  };
}

export function blocksOut(blocks) {
  return [...blocks].sort((a, b) => a.day - b.day || a.start - b.start || a.id - b.id)
    .map((x) => [x.day, x.start, x.end, x.id, x.kind, x.key, x.source, !!x.protected]);
}

/** Every step's proposal (or assessment) and the final week, in the oracles' output format. */
export function runScenario(sc) {
  const engine = engineFor(sc);
  const s = new WeekState(sc.blocks ?? sc.usualWeek, sc.tasks, 0);
  const steps = [];
  for (const step of sc.steps) {
    s.now = step.now;
    runStep(s, step);
    const p = step.assess ? engine.assess(s) : engine.propose(s);
    steps.push({ moves: p.moves.map(moveOut), report: reportOut(p) });
  }
  return { steps, nextID: s.nextID, blocks: blocksOut(s.blocks) };
}
