// The Today tab's list (NW-02, NW-03, RP-05), as iOS's MaruneNowView flow: the day's 메모, then its blocks and 보호 일정
// by time on one line of icons, with the free time between them and, on today, 지금 before the first that has not
// ended. A row opens its block or 보호 일정, and its mark at the end records it (mark.js). Under the block of a 할 일
// that a record left short, 다시 잡기 and 다시 계획하기 open 시간 잡기 on Plan. Rows whose times overlap show as one
// region under 겹친 시간, with 옮길 계획 보기 when Plan can move one of them (T12). Pulling the list down reads it again.

import { mondayOf } from '../../core/time.js';
import { offersMove, overlapRuns, sharedMinutes } from '../plan/logic/weekly-overlap.js';
import { overlapHead } from '../plan/weekly.js';
import { currentTab, openItem, refresh } from '../shell.js';
import { store } from '../store.js';
import { ensureWeek } from '../weeks.js';
import { button, h, svg } from '../ui.js';
import { dayModel, rowIcon, rowTime } from './logic/today.js';
import { recordMark, recoverable, replan, retake } from './mark.js';
import { STATE_NAMES, categoryColor, duration, nowStamp } from './words.js';

const minutesUntil = (from, to) => Math.max(0, Math.ceil((Date.parse(to) - Date.parse(from)) / 60000));
const GLYPH = { light: 'var(--text)', dark: 'var(--midnight)', slate: 'var(--slate)' };

/** One block or 보호 일정: its icon on the line, its time over its title, then what is left or done, and its mark. */
function flowRow(row, nowS, isToday) {
  const current = isToday && row.start <= nowS && nowS < row.end;
  const life = row.type === 'life';
  const time = rowTime(row);
  // While it runs, what is left of it; else what a 일부 did, as iOS's 'N분 함' (박건, 2026-12-03).
  const end = current ? `${duration(minutesUntil(nowS, row.end))} 남음`
    : row.record?.status === 'partial' && row.record.minutes >= 1 ? `${duration(row.record.minutes)} 함` : null;
  const look = rowIcon(row, categoryColor(store.data, row.category));
  const open = () => openItem(life ? 'life' : row.type === 'event' ? 'event' : 'plan', row.id);
  return h('div', { class: `flow__row${current ? ' is-running' : ''}` },
    h('button', { type: 'button', class: 'flow__body', onclick: open,
      'aria-label': [row.title, time, current ? end : null, life ? null : STATE_NAMES[row.state], current ? null : end].filter(Boolean).join(', ') },
    h('span', { class: 'flow__icon', style: { background: look.fill, color: GLYPH[look.glyph] } }, svg(look.icon, 17)),
    h('span', { class: 'flow__text' }, h('span', { class: 'flow__time' }, time), h('span', { class: 'flow__title' }, row.title))),
    end ? h('span', { class: 'flow__end' }, end) : null,
    life ? null : recordMark(row));
}

/** 다시 잡기 and 다시 계획하기 under a row a record left short (D38, D39), as iOS's two bordered buttons. */
function unusedLine(row) {
  return h('div', { class: 'flow__change' },
    button('다시 잡기', () => retake(row), { kind: 'quiet', small: true }),
    button('다시 계획하기', () => replan(row), { kind: 'quiet', small: true }));
}

function marker(nowS) {
  return h('div', { class: 'flow__now', role: 'separator', 'aria-label': `지금 ${nowS.slice(11, 16)}` },
    h('span', { class: 'flow__now-dot' }), h('span', null, `지금 ${nowS.slice(11, 16)}`), h('span', { class: 'flow__now-line' }));
}

/** Rows whose times overlap, on one surface under the time they share, as iOS's overlapGroup; 지금 may fall inside. */
function overlapRegion(data, model, run, nowS, rowTo) {
  const move = offersMove(data, model.rows, run, nowS) ? () => openItem('planAdjustment') : null;
  const region = h('div', { class: 'flow__overlap' }, overlapHead(sharedMinutes(model.rows, run), move));
  for (let i = run.start; i < run.end; i++) {
    if (i > run.start && i === model.marker) region.append(marker(nowS));
    rowTo(region, model.rows[i]);
  }
  return region;
}

export function renderDayList(root, date) {
  const nowS = nowStamp();
  const data = store.data;
  const model = dayModel(data, date, nowS);
  const memos = model.memos.length ? h('div', { class: 'today-focus' }, h('div', { class: 'today-memos' }, ...model.memos.map((m) => h('button', {
    type: 'button', class: 'today-memo', onclick: () => openItem('memo', m.id),
    style: { '--memo': categoryColor(data, m.category) ?? 'var(--slate)' },
  }, m.title)))) : null;

  const timeline = h('section', { class: 'today-timeline', 'aria-labelledby': 'today-schedule' },
    h('h2', { class: 'today-timeline__title', id: 'today-schedule' }, model.isToday ? '오늘 일정' : '일정'));
  root.append(h('div', { class: `today-layout${memos ? ' today-layout--split' : ''}` }, memos, timeline));
  if (!model.rows.length) {
    timeline.append(h('p', { class: 'today-empty' }, model.isToday ? '오늘은 일정이 없어요.' : '일정이 없어요.'));
    return;
  }
  const flow = h('div', { class: 'flow', 'aria-label': '오늘의 흐름' });
  const runs = overlapRuns(model.rows);
  const rowTo = (parent, row) => {
    parent.append(flowRow(row, nowS, model.isToday));
    if (model.isToday && recoverable(row)) parent.append(unusedLine(row));
  };
  model.rows.forEach((row, i) => {
    // A run of rows that overlap shows once, as one region, where it begins.
    const run = runs.find((r) => r.start <= i && i < r.end);
    if (run && i > run.start) return;
    if (row.gapBefore) flow.append(h('p', { class: 'flow__gap' }, `빈 시간 ${duration(row.gapBefore)}`));
    if (i === model.marker) flow.append(marker(nowS));
    if (run) flow.append(overlapRegion(data, model, run, nowS, rowTo));
    else rowTo(flow, row);
  });
  if (model.marker === model.rows.length) flow.append(marker(nowS));
  timeline.append(flow);
}

/** Keeps Today's 지금 on the minute; a new week that starts while the app is open is stamped as at start. */
export function startTodayClock() {
  let minute = nowStamp();
  const tick = () => {
    const s = nowStamp();
    if (s === minute) return;
    if (mondayOf(s.slice(0, 10)) !== mondayOf(minute.slice(0, 10))) ensureWeek(mondayOf(s.slice(0, 10)));
    minute = s;
    if (currentTab() === 'today' || currentTab() === 'plan') refresh();
  };
  setInterval(tick, 10000);
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') tick(); });
}

/**
 * Pulling the list down from the top of the page reads the day again, with a spinner, as iOS's .refreshable (T18).
 * Touch only, as on the phone; the browser's own pull to reload is off while the list shows (reflect.css).
 */
export function startPullToRead() {
  const PULL = 64;
  const spinner = h('div', { class: 'pull', 'aria-hidden': 'true' }, h('span', { class: 'pull__spin' }));
  let from = null;
  let pulled = 0;
  addEventListener('touchstart', (e) => {
    // Reflect (R9) and Plan (P15) are read again the same way.
    const list = document.querySelector('#view > .today-layout, #view > .reflect, #view > .plan-title');
    from = list && e.touches.length === 1 && scrollY <= 0 && !document.body.classList.contains('has-sheet') ? e.touches[0].clientY : null;
    pulled = 0;
  }, { passive: true });
  addEventListener('touchmove', (e) => {
    if (from == null) return;
    pulled = Math.max(0, e.touches[0].clientY - from);
    if (!spinner.isConnected) document.body.append(spinner);
    spinner.style.setProperty('--pull', String(Math.min(pulled, PULL + 16)));
    spinner.classList.toggle('is-ready', pulled >= PULL);
  }, { passive: true });
  const release = () => {
    if (from == null) return;
    from = null;
    if (pulled < PULL) { spinner.remove(); return; }
    spinner.classList.add('is-reading');
    refresh();
    setTimeout(() => spinner.remove(), 600);
  };
  addEventListener('touchend', release);
  addEventListener('touchcancel', release);
}
