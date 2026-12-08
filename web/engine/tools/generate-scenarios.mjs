// Random weeks for the engine's equivalence tests: a usual week on the app's 15-minute grid (every minute of every
// day covered, as the Python model requires), items of the three kinds with the three kinds of availability,
// tasks with deadlines, and one to three steps (an event, a late start, work that ran over, a new estimate).
// The same seed always gives the same scenario. Nothing here comes from a real person's week.
//
//   node generate-scenarios.mjs <first seed> <count> <off|on>   prints a JSON array of scenarios

import { pathToFileURL } from 'node:url';

const DAY = 1440;
const AWAKE = [450, 1380];
const ROUTINE_LENGTHS = [30, 45, 60, 75, 90, 105, 120];
const LIFE = ['식사', '이동', '수업', '정리'];

function mulberry32(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

export function generateScenario(seed, flags) {
  const rnd = mulberry32(seed * 2654435761);
  const int = (lo, hi) => lo + Math.floor(rnd() * (hi - lo + 1));
  const pick = (list) => list[Math.floor(rnd() * list.length)];
  const step15 = (lo, hi) => int(lo / 15, hi / 15) * 15;

  const categories = Array.from({ length: int(2, 5) }, (_, i) => `c${i}`);
  const availability = () => {
    const r = rnd();
    if (r < 0.4) return { kind: 'usualSlots' };
    if (r < 0.7) return { kind: 'anytime' };
    const byDay = {};
    for (let d = 0; d < 7; d++) {
      const list = [];
      for (let w = int(0, 2); w > 0; w--) {
        const a = step15(420, 1200);
        list.push([a, Math.min(DAY, a + step15(60, 360))]);
      }
      if (list.length) byDay[d] = list;
    }
    return { kind: 'windows', byDay };
  };
  const items = [];
  const lengths = {};
  for (let i = int(3, 7); i > 0; i--) {
    const key = `r${items.length}`;
    items.push({ key, category: pick(categories), target: 'routine', shortenable: rnd() < 0.2, availability: availability(), travelAfter: rnd() < 0.15 ? pick([15, 30]) : 0 });
    lengths[key] = [...new Set([pick(ROUTINE_LENGTHS), pick(ROUTINE_LENGTHS)])].slice(0, int(1, 2));
  }
  for (let i = int(1, 3); i > 0; i--) {
    items.push({ key: `p${items.length}`, category: pick(categories), target: 'project', shortenable: rnd() < 0.35, availability: availability(), travelAfter: 0 });
  }
  for (let i = int(0, 2); i > 0; i--) {
    items.push({ key: `t${items.length}`, category: pick(categories), target: 'task', shortenable: rnd() < 0.2, availability: availability(), travelAfter: 0 });
  }
  const routines = items.filter((it) => it.target === 'routine');
  const pools = items.filter((it) => it.target !== 'routine');

  const usualWeek = [];
  const push = (day, start, end, kind, key, isProtected = false) => {
    usualWeek.push({ id: usualWeek.length, day, start, end, kind, key, source: 'other', protected: isProtected });
  };
  for (let d = 0; d < 7; d++) {
    push(d, 0, AWAKE[0], 'life', '잠');
    const today = new Set();
    let t = AWAKE[0];
    while (t < AWAKE[1]) {
      const room = AWAKE[1] - t;
      const r = rnd();
      let placed = false;
      if (r < 0.4) {
        const free = routines.filter((it) => !today.has(it.key));
        if (free.length) {
          const it = pick(free);
          const len = pick(lengths[it.key]);
          if (len <= room) { push(d, t, t + len, 'item', it.key); today.add(it.key); t += len; placed = true; }
        }
      } else if (r < 0.65) {
        const len = step15(60, 240);
        if (len <= room) { push(d, t, t + len, 'item', pick(pools).key); t += len; placed = true; }
      } else if (r < 0.8) {
        const len = step15(30, 240);
        if (len <= room) { push(d, t, t + len, 'free', '자유', rnd() < 0.35); t += len; placed = true; }
      } else if (r < 0.87) {
        const len = step15(30, 90);
        if (len <= room) { push(d, t, t + len, 'buffer', '완충'); t += len; placed = true; }
      }
      if (!placed) {
        const len = Math.min(room, step15(15, 90));
        push(d, t, t + len, 'life', pick(LIFE));
        t += len;
      }
    }
    push(d, AWAKE[1], DAY, 'life', '잠');
  }

  const tasks = [];
  for (const it of pools) {
    if (rnd() > 0.85) continue;
    for (let j = it.target === 'project' ? int(1, 3) : 1; j > 0; j--) {
      const due = it.target === 'project' && rnd() < 0.15 ? null : int(0, 6) * DAY + pick([720, 1080, 1260, 1439]);
      const before = usualWeek.filter((b) => b.kind === 'item' && b.key === it.key)
        .reduce((a, b) => a + Math.max(0, Math.min(b.day * DAY + b.end, due ?? 7 * DAY) - (b.day * DAY + b.start)), 0);
      const estimate = before > 0 ? Math.max(30, Math.round(before * (0.4 + rnd() * 0.9) / 15) * 15) : step15(30, 240);
      tasks.push({ pool: it.key, name: `${it.key}-${tasks.length}`, estimate, due });
    }
  }

  const steps = [];
  let now = int(0, 2) * DAY + step15(360, 1200);
  const assess = rnd() < 0.1;
  for (let i = int(1, 3); i > 0; i--) {
    const nowDay = Math.floor(now / DAY), nowTime = now % DAY;
    const r = rnd();
    let step = null;
    if (r < 0.1 && nowTime < 690) {
      const wake = step15(Math.max(480, Math.ceil((nowTime + 15) / 15) * 15), 720);
      now = nowDay * DAY + wake;
      step = { now, op: 'late', day: nowDay, wake };
    } else if (r < 0.2) {
      const later = usualWeek.filter((b) => b.kind === 'item' && b.key[0] !== 'r' && b.day * DAY + b.end > now && b.end + 30 <= AWAKE[1]);
      if (later.length) {
        const b = pick(later);
        const end = b.end + pick([30, 60, 90].filter((len) => b.end + len <= AWAKE[1]));
        now = Math.max(now, b.day * DAY + end);
        step = { now, op: 'overrun', day: b.day, key: b.key, start: b.end, end };
      }
    } else if (r < 0.35 && tasks.length) {
      const t = pick(tasks);
      step = { now, op: 'estimate', pool: t.pool, name: t.name, minutes: Math.max(30, t.estimate + pick([-1, 1]) * step15(60, 240)) };
    }
    if (!step) {
      const day = int(nowDay, 6);
      let start, end;
      if (rnd() < 0.07) {
        start = pick([step15(0, 360), step15(1380, 1410)]);
        end = Math.min(DAY, start + step15(15, 60));
      } else {
        const lo = day === nowDay ? Math.ceil(nowTime / 15) * 15 : 360;
        if (lo >= 1380) { start = step15(1380, 1410); end = DAY; } else {
          start = step15(lo, Math.max(lo, 1320));
          end = Math.min(DAY, start + step15(30, 840));
        }
      }
      step = { now, op: 'event', day, start, end, name: `e${steps.length}` };
    }
    if (assess) step.assess = true;
    steps.push(step);
    now = Math.min(6 * DAY + 1200, now + step15(0, 1800));
  }
  // Each step's `now` never goes back.
  for (let i = 1; i < steps.length; i++) steps[i].now = Math.max(steps[i].now, steps[i - 1].now);

  return { id: `g${seed}`, seed, flags, categories, items, usualWeek, tasks, steps };
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [first, count, mode] = process.argv.slice(2);
  const flags = mode === 'on' ? { deadlinesFromNow: true, coverOnce: true } : { deadlinesFromNow: false, coverOnce: false };
  const out = [];
  for (let i = 0; i < Number(count); i++) out.push(generateScenario(Number(first) + i, flags));
  process.stdout.write(JSON.stringify(out));
}
