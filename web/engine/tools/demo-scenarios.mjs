// The demo's own week as oracle scenarios: the example week of demo/preset.js with the quick picks, a few edge
// cases, and random events on the 15-minute grid.
//   on:  exactly what the page gives the engine (demo/week.js readWeek, app order), with the app's flags.
//   off: the same week as one Python template (every minute covered) and the event as model.py's add_event.
//   node demo-scenarios.mjs <off|on>   prints a JSON array of scenarios
import { pathToFileURL } from 'node:url';
import * as PRESET from '../../demo/preset.js';
import { engineItems, lifeBlocks, readWeek, usualWeek } from '../../demo/week.js';

function mulberry32(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

export function demoEvents() {
  const t = (hhmm) => { const [h, m] = hhmm.split(':').map(Number); return h * 60 + m; };
  const events = [null, ...PRESET.QUICK_EVENTS,
    { id: 'night', title: '밤 통화', day: 4, start: t('23:15'), end: t('24:00') },
    { id: 'early', title: '새벽 비행', day: 2, start: t('04:00'), end: t('07:00') },
    { id: 'meeting', title: '동아리 회의', day: 3, start: t('13:00'), end: t('18:00') },
    { id: 'allday', title: '여행', day: 6, start: t('00:00'), end: t('24:00') }];
  const rnd = mulberry32(20261208);
  for (let i = 0; i < 40; i++) {
    const day = Math.floor(rnd() * 7);
    const start = Math.floor(rnd() * 96) * 15;
    const end = Math.min(1440, start + (1 + Math.floor(rnd() * 48)) * 15);
    events.push({ id: `random${i}`, title: `일정 ${i}`, day, start, end });
  }
  return events;
}

const tasksOf = (preset) => preset.TASKS.map((t) => ({ pool: t.pool, name: t.id, estimate: t.estimate, due: t.due }));

function pythonTemplate(preset) {
  const blocks = usualWeek(preset).map((b) => ({ ...b }));
  for (const f of lifeBlocks(preset)) blocks.push({ day: f.day, start: f.start, end: f.end, kind: 'life', key: f.title, source: 'other', protected: false });
  return blocks.map((b, i) => ({ ...b, id: i }));
}

export function demoScenarios(mode, preset = PRESET) {
  return demoEvents().map((ev) => {
    const id = `demo-${ev ? ev.id : 'none'}`;
    const categories = preset.CATEGORIES.map((c) => c.key);
    if (mode === 'on') {
      const read = readWeek(ev, preset);
      return {
        id, flags: { deadlinesFromNow: true, coverOnce: true }, categories, items: read.items,
        usualWeek: read.usualWeek, blocks: read.blocks, tasks: read.tasks, steps: [{ now: read.now, op: 'none' }],
      };
    }
    const step = ev ? { now: preset.NOW, op: 'event', day: ev.day, start: ev.start, end: ev.end, name: ev.title } : { now: preset.NOW, op: 'none' };
    return {
      id, flags: { deadlinesFromNow: false, coverOnce: false }, categories, items: engineItems(preset),
      usualWeek: pythonTemplate(preset), tasks: tasksOf(preset), steps: [step],
    };
  });
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.stdout.write(JSON.stringify(demoScenarios(process.argv[2])));
}
