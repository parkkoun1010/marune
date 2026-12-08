// The Today tab (NW-02, NW-03, NW-04, RP-05): what runs now or comes next, earlier blocks with no record, the day's 메모,
// and the day by time with 지금 among its rows. A block's circle records 완료 at once; its row opens the record sheet.
// Under a 할 일 or 프로젝트 block that a record left short, 다시 잡기 opens Plan's 이번 주 맞추기.

import { mondayOf } from '../../core/time.js';
import { currentTab, go, openItem, refresh } from '../shell.js';
import { store } from '../store.js';
import { ensureWeek } from '../weeks.js';
import { button, emptyState, h, openSheet, svg } from '../ui.js';
import { dayModel, waiting } from './logic/today.js';
import { openRecord, saveRecord } from './record.js';
import { categoryColor, dayShort, duration, nowStamp, range, recordText } from './words.js';

const minutesUntil = (from, to) => Math.max(0, Math.ceil((Date.parse(to) - Date.parse(from)) / 60000));

/** The record mark at a row's end: a circle to tap for 완료, the record once there is one, a faint ring before. */
function control(row) {
  if (row.record) {
    const icon = row.record.status === 'done' ? 'check' : null;
    return h('button', {
      type: 'button', class: `mark mark--${row.record.status}`, onclick: () => openRecord(row),
      'aria-label': `기록 ${recordText(row.record)}, 바꾸기`,
    }, icon ? svg(icon, 16) : h('span', { class: 'mark__dot' }), h('span', null, recordText(row.record)));
  }
  if (!row.recordable) return h('span', { class: 'circle circle--later', 'aria-hidden': 'true' });
  return h('button', { type: 'button', class: 'circle', onclick: () => saveRecord(row, 'done'), 'aria-label': `${row.title} 완료로 기록` });
}

/** One block or 보호 일정 of the day. */
function flowRow(row, nowS) {
  if (row.type === 'pushed') {
    const why = row.by ? `${row.by} 일정과 겹침` : '계획에서 빠짐';
    return h('div', { class: 'flow__row flow__row--pushed' },
      h('span', { class: 'flow__bar' }),
      h('button', { type: 'button', class: 'flow__body', onclick: () => openItem('plan', row.id), 'aria-label': `${row.title}, ${range(row.start, row.end)}, ${why}` },
        h('span', { class: 'flow__title' }, row.title),
        h('span', { class: 'flow__time' }, range(row.start, row.end), h('span', { class: 'flow__why' }, why))));
  }
  if (row.type === 'life') {
    return h('div', { class: 'flow__row flow__row--life' },
      h('button', { type: 'button', class: 'flow__body', onclick: () => openItem('life', row.id), 'aria-label': `${row.title}, ${range(row.start, row.end)}, 보호 일정 편집` },
        h('span', { class: 'flow__title' }, row.title), h('span', { class: 'flow__time' }, range(row.start, row.end))));
  }
  const color = categoryColor(store.data, row.category) ?? (row.type === 'event' ? 'var(--slate)' : 'var(--indigo)');
  const left = row.running ? minutesUntil(nowS, row.end) : 0;
  const open = () => (row.recordable || row.record ? openRecord(row) : openItem(row.type === 'event' ? 'event' : 'plan', row.id));
  return h('div', { class: `flow__row${row.running ? ' is-running' : ''}` },
    h('span', { class: 'flow__bar', style: { background: color } }),
    h('button', { type: 'button', class: 'flow__body', onclick: open, 'aria-label': [row.title, range(row.start, row.end), left ? `${duration(left)} 남음` : null].filter(Boolean).join(', ') },
      h('span', { class: 'flow__title' }, row.title),
      h('span', { class: 'flow__time' }, range(row.start, row.end), left ? h('span', { class: 'flow__left' }, `${duration(left)} 남음`) : null)),
    control(row));
}

/** 다시 잡기 under a row a record left short (RP-05): Plan's 이번 주 맞추기 places what is left. */
function unusedLine(row) {
  return h('div', { class: 'flow__change' },
    h('span', null, `${duration(row.unused)} 남음`),
    button('다시 잡기', () => { if (!openItem('balance', mondayOf(row.start.slice(0, 10)))) go('plan'); }, { kind: 'plain', small: true }));
}

function marker(nowS) {
  return h('div', { class: 'flow__now', role: 'separator', 'aria-label': `지금 ${nowS.slice(11, 16)}` },
    h('span', { class: 'flow__now-dot' }), h('span', null, `지금 ${nowS.slice(11, 16)}`), h('span', { class: 'flow__now-line' }));
}

/** What runs now, or what comes next today, at the top. */
function nowCard(model, nowS) {
  const current = model.current[0];
  const item = current ?? model.next;
  if (!item) return null;
  const tail = current
    ? h('p', { class: 'now__left' }, `${duration(minutesUntil(nowS, current.end))} 남음`)
    : h('p', { class: 'now__left' }, `${duration(minutesUntil(nowS, item.start))} 뒤`);
  const following = current ? model.next : null;
  return h('button', { type: 'button', class: 'now', onclick: () => (current ? openRecord(current) : openItem(item.type === 'event' ? 'event' : 'plan', item.id)) },
    h('span', { class: 'now__body' },
      h('span', { class: 'now__label' }, h('span', { class: 'now__dot', style: { background: categoryColor(store.data, item.category) ?? 'var(--slate)' } }),
        current ? '진행 중' : '다음 일정'),
      h('span', { class: 'now__title' }, item.title),
      h('span', { class: 'now__time' }, range(item.start, item.end)),
      tail,
      following ? h('span', { class: 'now__also' }, `다음 ${following.start.slice(11, 16)} ${following.title}`) : null));
}

/** Earlier days' blocks with no record, a day to a group, in a sheet that redraws as they are recorded. */
function openWaiting() {
  let off = null;
  const sheet = openSheet({
    title: '기록하지 않은 일정',
    full: true,
    onClose: () => off?.(),
    render(body) {
      const nowS = nowStamp();
      const days = waiting(store.data, nowS.slice(0, 10), nowS);
      if (!days.length) { body.append(emptyState('모든 일정 기록 완료')); return; }
      for (const day of days) {
        body.append(h('section', { class: 'group' }, h('h2', { class: 'group__title' }, dayShort(day.date, nowS)),
          h('div', { class: 'group__body flow flow--plain' }, ...day.rows.map((r) => flowRow(r, nowS)))));
      }
    },
  });
  off = store.subscribe(() => sheet.refresh());
}

export function renderDayList(root, date) {
  const nowS = nowStamp();
  const data = store.data;
  const model = dayModel(data, date, nowS);
  const focus = h('div', { class: 'today-focus' }, nowCard(model, nowS));

  const earlier = model.isToday ? waiting(data, date, nowS) : [];
  const count = earlier.reduce((a, d) => a + d.rows.length, 0);
  if (count) {
    focus.append(h('button', { type: 'button', class: 'waiting', onclick: openWaiting },
      h('span', null, `기록하지 않은 일정 ${count}개`), h('span', { class: 'waiting__go', 'aria-hidden': 'true' }, '›')));
  }

  if (model.memos.length) {
    focus.append(h('div', { class: 'today-memos' }, ...model.memos.map((m) => h('button', {
      type: 'button', class: 'today-memo', onclick: () => openItem('memo', m.id),
      style: { '--memo': categoryColor(data, m.category) ?? 'var(--slate)' },
    }, m.title))));
  }

  const timeline = h('section', { class: 'today-timeline', 'aria-labelledby': 'today-schedule' },
    h('h2', { class: 'today-timeline__title', id: 'today-schedule' }, model.isToday ? '오늘 일정' : '일정'));
  const hasFocus = focus.hasChildNodes();
  root.append(h('div', { class: `today-layout${hasFocus ? ' today-layout--split' : ''}` }, hasFocus ? focus : null, timeline));
  if (!model.rows.length) {
    timeline.append(h('div', { class: 'today-timeline__empty' }, emptyState(data.slots.length ? '등록된 일정 없음' : '아직 등록된 일정 없음',
      data.slots.length ? null : button('일정 계획하기', () => { if (!openItem('usualWeek')) go('plan'); }, { kind: 'quiet', small: true }))));
    return;
  }
  const flow = h('div', { class: 'flow', 'aria-label': '오늘의 흐름' });
  model.rows.forEach((row, i) => {
    if (row.gapBefore) flow.append(h('p', { class: 'flow__gap' }, `빈 시간 ${duration(row.gapBefore)}`));
    if (i === model.marker) flow.append(marker(nowS));
    flow.append(flowRow(row, nowS));
    if (row.unused > 0 && model.isToday) flow.append(unusedLine(row));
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
