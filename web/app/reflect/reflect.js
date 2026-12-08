// The Reflect tab (RF-01, RF-02, RF-03): a week, month, quarter, half, or year; 카테고리별 시간 against the 보통 주 and the
// plan; the 루틴, 프로젝트, and 할 일 cards; and 기록, which opens how blocks ended, 항목별 with 예상 시간 고치기, and
// 일정별 기록, where a record is corrected. The unit is not kept: leaving Reflect brings it back to this week.

import { monthDay } from '../../core/time.js';
import { refresh } from '../shell.js';
import { store } from '../store.js';
import { button, h, iconButton, openSheet, row, section, segmented, toast } from '../ui.js';
import { applyPatch, calibrations } from './logic/calibration.js';
import { UNITS, isFuture, label, periodOf, previousWith, shift, span } from './logic/period.js';
import { blocksIn, review } from './logic/review.js';
import { openRecord } from './record.js';
import { STATE_NAMES, duration, nowStamp, recordText, when } from './words.js';

const view = { unit: 'week', start: null };
const ROWS = 5;
const DONE_NOTE = '시간을 적지 않은 완료는 계획한 길이로 셈';

/** Back to this week, as when Reflect is left. */
export function resetReflect() {
  view.unit = 'week';
  view.start = null;
}

const today = () => nowStamp().slice(0, 10);
const periodNow = () => (view.start ? periodOf(view.unit, view.start) : periodOf(view.unit, today()));

// ---- colors on the card (DESIGN.md "On Reflect's card"): a mark under 3:1 on #141733 gets a lighter edge

function luminance(hex) {
  const c = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255).map((v) => (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
  return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}
const CARD = luminance('#141733');
const lowContrast = (hex) => /^#[0-9a-f]{6}$/i.test(hex) && (luminance(hex) + 0.05) / (CARD + 0.05) < 3;
function swatchStyle(color) {
  return lowContrast(color) ? { background: color, boxShadow: 'inset 0 0 0 1px rgba(255, 255, 255, 0.38)' } : { background: color };
}

// ---- the period controls

function controls(period, nowS, spans) {
  const back = previousWith(period, spans);
  const current = span(period, nowS).current;
  const name = UNITS.find((u) => u[0] === view.unit)[1];
  const unit = segmented({
    options: UNITS, value: view.unit, label: '기간',
    onChange: (u) => {
      // The new unit's period that holds the start of the one shown, or its own current one from the current.
      view.start = current ? null : periodOf(u, period.start).start;
      view.unit = u;
      refresh();
    },
  });
  const prev = iconButton('back', `이전 ${name}`, () => { view.start = back.start; refresh(); });
  const next = iconButton('next', `다음 ${name}`, () => {
    const forward = shift(period, 1);
    view.start = span(forward, nowS).current ? null : forward.start;
    refresh();
  });
  prev.disabled = !back;
  next.disabled = current;
  return h('div', { class: 'period' }, unit,
    h('div', { class: 'period__step' }, prev,
      h('p', { class: 'period__label' }, label(period, nowS), current ? h('span', { class: 'period__now' }, '진행 중') : null),
      next));
}

// ---- 카테고리별 시간

const BASIS_NAMES = { usual: '보통 주', plan: '계획', done: '한 것' };

function shareCard(cat) {
  const max = Math.max(...cat.bases.map((b) => cat.totals[b]));
  if (!cat.totals.plan && !cat.totals.usual) {
    return section('카테고리별 시간', h('p', { class: 'card-empty' }, '이 기간에 계획한 시간 없음'));
  }
  const bars = cat.bases.map((b) => h('div', { class: 'share' },
    h('div', { class: 'share__head' }, h('span', null, BASIS_NAMES[b]), h('span', { class: 'share__total' }, duration(cat.totals[b]))),
    h('div', { class: 'share__track', role: 'img', 'aria-label': `${BASIS_NAMES[b]} ${duration(cat.totals[b])}` },
      h('div', { class: 'share__fill', style: { width: `${max ? (cat.totals[b] / max) * 100 : 0}%` } },
        ...cat.bars[b].map((s) => h('span', { class: 'share__part', style: { flexGrow: String(s.minutes), ...swatchStyle(s.color) } }))))));
  const head = h('div', { class: 'shares__row shares__row--head', style: { '--cols': String(cat.bases.length) } },
    h('span'), ...cat.bases.map((b) => h('span', null, BASIS_NAMES[b])));
  const rows = cat.rows.map((r) => h('div', { class: `shares__row${r.empty ? ' is-empty' : ''}`, style: { '--cols': String(cat.bases.length) } },
    h('span', { class: 'shares__name' }, h('span', { class: 'swatch', style: r.empty ? { boxShadow: `inset 0 0 0 1.5px ${r.color}` } : swatchStyle(r.color) }), r.name),
    ...cat.bases.map((b) => h('span', { class: 'shares__pct' }, `${r.percent[b]}%`))));
  return section('카테고리별 시간', h('div', { class: 'card' }, ...bars, h('div', { class: 'shares' }, head, ...rows), h('p', { class: 'note card-note' }, DONE_NOTE)));
}

// ---- 루틴, 프로젝트, 할 일

function routineRow(e) {
  if (!e.planned) return row({ title: e.title, detail: e.resting ? '쉬는 중' : '이 기간에 계획 없음', muted: true });
  const extra = [e.resting ? '지금 쉬는 중' : null, e.partial ? `일부 ${e.partial}회` : null].filter(Boolean);
  return row({ title: e.title, detail: extra.length ? extra.join(', ') : null, trailing: `${e.planned}회 중 ${e.done}회` });
}

const dueText = (due, nowS) => {
  const year = due.slice(0, 4) === nowS.slice(0, 4) ? '' : `${Number(due.slice(0, 4))}년 `;
  return `${year}${monthDay(due.slice(0, 10))}${due.length > 10 ? ` ${due.slice(11, 16)}` : ''}`;
};

function projectRow(e, nowS) {
  const facts = [
    e.steps ? `할 일 ${e.steps}개 중 ${e.stepsDone}개 끝` : '할 일 없음',
    e.due ? `마감 ${dueText(e.due, nowS)}` : null,
    e.stepsOnHold ? `보류 ${e.stepsOnHold}개` : null,
    e.onHold ? '지금 보류' : null,
  ].filter(Boolean);
  return row({ title: e.title, detail: facts.join(', '), trailing: e.hasBlocks ? duration(e.minutes) : null, muted: !e.hasBlocks });
}

function listCard(title, entries, draw, note = null) {
  if (!entries.length) return null;
  const shown = entries.slice(0, ROWS).map(draw);
  const more = entries.length > ROWS
    ? row({ title: '모두 보기', trailing: `${entries.length}개`, onClick: () => openSheet({ title, full: true, render: (body) => body.append(section(null, ...entries.map(draw))) }) })
    : null;
  const card = section(title, ...shown, more);
  if (note) card.append(h('p', { class: 'note card-note' }, note));
  return card;
}

function taskCard(t, nowS) {
  const nearest = t.nearest
    ? `${t.nearest.titles[0]}${t.nearest.titles.length > 1 ? ` 외 ${t.nearest.titles.length - 1}개` : ''}, ${dueText(t.nearest.due, nowS)}`
    : '없음';
  return section('할 일',
    row({ title: '이 기간에 끝낸 할 일', trailing: `${t.done}개` }),
    row({ title: '지금 남은 할 일', trailing: `${t.left}개` }),
    row({ title: '마감 가까운 것', detail: nearest }),
    h('p', { class: 'note card-note' }, '상태를 완료로 바꾼 할 일만 셈'));
}

// ---- 기록, 항목별, 일정별

const KINDS = ['done', 'partial', 'missed', 'unknown'];

function recordBar(counts) {
  const total = KINDS.reduce((a, k) => a + counts[k], 0);
  return h('div', { class: 'card' },
    total ? h('div', { class: 'outcome', role: 'img', 'aria-label': KINDS.map((k) => `${STATE_NAMES[k]} ${counts[k]}`).join(', ') },
      ...KINDS.filter((k) => counts[k]).map((k) => h('span', { class: `outcome__part outcome__part--${k}`, style: { flexGrow: String(counts[k]) } }))) : null,
    h('div', { class: 'legend' }, ...KINDS.map((k) => h('span', { class: 'legend__item' },
      h('span', { class: `legend__mark outcome__part--${k}` }), STATE_NAMES[k], h('strong', null, String(counts[k]))))),
    counts.ongoing ? h('p', { class: 'note' }, `진행 중 ${counts.ongoing}`) : null);
}

function itemFigures(it) {
  if (it.kind === 'routine') return KINDS.concat('ongoing').filter((k) => it.counts[k]).map((k) => `${STATE_NAMES[k]} ${it.counts[k]}회`).join(', ');
  return KINDS.concat('ongoing').filter((k) => it.minutes[k]).map((k) => {
    if (k === 'partial') return it.partialMinutes ? `일부 ${duration(it.partialMinutes)}` : '일부';
    return `${STATE_NAMES[k]} ${duration(it.minutes[k])}`;
  }).join(', ');
}

function itemRow(it, unit) {
  const amount = it.kind === 'routine' ? (it.target != null && unit === 'week' ? `목표 ${it.target}회` : `계획 ${it.count}회`) : `계획 ${duration(it.planned)}`;
  const visual = it.kind === 'routine' && unit === 'week'
    ? h('div', { class: 'dots', role: 'img', 'aria-label': itemFigures(it) }, ...it.states.map((s) => h('span', { class: `dot outcome__part--${s}` })))
    : h('div', { class: 'outcome outcome--thin', role: 'img', 'aria-label': itemFigures(it) },
      ...KINDS.concat('ongoing').filter((k) => it.minutes[k]).map((k) => h('span', { class: `outcome__part outcome__part--${k}`, style: { flexGrow: String(it.minutes[k]) } })));
  return h('div', { class: 'item' },
    h('div', { class: 'item__head' }, h('span', { class: 'item__title' }, it.title), h('span', { class: 'item__amount' }, amount)),
    visual,
    h('p', { class: 'item__figures' }, itemFigures(it)));
}

const REASONS = { more: '기록 부족', uneven: '기록마다 걸린 시간이 다름', same: '현재 예상 시간과 같음' };

function calibrationRow(c) {
  const samples = c.samples.length ? `최근 완료 ${c.samples.length}건: ${c.samples.slice(0, 6).map(duration).join(', ')}${c.samples.length > 6 ? ' …' : ''}` : null;
  const apply = async () => {
    const routine = store.data.routines.find((r) => r.key === c.key);
    if (!routine) return;
    const out = applyPatch(store.data, routine, c.current, c.suggested);
    await store.write(out.patch, { undo: '예상 시간 고치기', log: { kind: 'estimate', summary: out.summary } });
    toast(out.slotsKept ? `${duration(c.suggested)}으로 바꿨어요. 자리가 부족한 보통 주 칸은 그대로 뒀어요.` : `${duration(c.suggested)}으로 바꿨어요.`, {
      label: '되돌리기', run: async () => { const r = await store.undo(); if (!r.ok) toast('되돌릴 수 없어요.'); },
    });
  };
  return h('div', { class: 'calib' },
    h('div', { class: 'item__head' }, h('span', { class: 'item__title' }, c.title), h('span', { class: 'item__amount' }, `지금 ${duration(c.current)}`)),
    samples ? h('p', { class: 'item__figures' }, samples) : null,
    c.status === 'suggest' && !c.archived
      ? button(`${duration(c.suggested)}으로 바꾸기`, apply, { kind: 'decide', small: true })
      : h('p', { class: 'calib__reason' }, c.archived ? '현재 변경할 수 없는 항목' : REASONS[c.status]));
}

/** A full sheet that reads `period` again whenever the data changes. */
function periodSheet(title, period, draw) {
  let off = null;
  const sheet = openSheet({
    title, full: true, onClose: () => off?.(),
    render(body) {
      const nowS = nowStamp();
      draw(body, review(store.data, period, nowS), nowS);
    },
  });
  off = store.subscribe(() => sheet.refresh());
}

function openItems(period) {
  periodSheet('항목별', period, (body, r) => {
    body.append(r.items.length
      ? h('div', { class: 'card items' }, ...r.items.map((it) => itemRow(it, period.unit)))
      : h('p', { class: 'card-empty' }, '이 기간에 계획한 항목 없음'));
    const cals = calibrations(store.data, r.items.filter((it) => it.kind === 'routine').map((it) => it.key));
    if (cals.length) body.append(section('예상 시간 고치기', h('div', { class: 'card items' }, ...cals.map(calibrationRow))));
  });
}

function factRow(b, nowS) {
  const stateText = b.record ? recordText(b.record) : STATE_NAMES[b.state];
  const recordable = b.start <= nowS;
  const rowData = { type: b.kind === 'event' ? 'event' : 'plan', id: b.ref.id, ref: b.ref, title: b.title, start: b.start, end: b.end, minutes: b.minutes, record: b.record };
  return h(recordable ? 'button' : 'div', { type: recordable ? 'button' : null, class: 'result', onclick: recordable ? () => openRecord(rowData) : null },
    h('span', { class: `result__mark outcome__part--${b.state}` }),
    h('span', { class: 'result__body' }, h('span', { class: 'result__title' }, b.title), h('span', { class: 'result__detail' }, when(b.start, b.end, nowS))),
    h('span', { class: `result__trailing state--${b.state}` }, stateText));
}

function openFacts(period) {
  periodSheet('일정별 기록', period, (body, r, nowS) => {
    body.append(r.blocks.length
      ? h('div', { class: 'group__body' }, ...r.blocks.map((b) => factRow(b, nowS)))
      : h('p', { class: 'card-empty' }, '이 기간에 일정 없음'));
  });
}

/** 기록: how the period's blocks ended, with 항목별 and 일정별 기록. 지난주 돌아보기 is this for last week (RF-02). */
export function openRecords(period, title = '기록') {
  periodSheet(title, period, (body, r, nowS) => {
    body.append(
      h('p', { class: 'note' }, label(period, nowS)),
      recordBar(r.records),
      section(null,
        row({ title: '항목별로 보기', trailing: '›', onClick: () => openItems(period) }),
        row({ title: '일정별 기록', trailing: `${r.blocks.length}건 ›`, onClick: () => openFacts(period) })));
  });
}

export function openLastWeek() {
  openRecords(shift(periodOf('week', today()), -1), '지난주 돌아보기');
}

// ---- the tab

export function renderReflect({ root }) {
  const nowS = nowStamp();
  const data = store.data;
  let period = periodNow();
  if (isFuture(period, nowS)) { view.start = null; period = periodNow(); }
  const r = review(data, period, nowS);
  const thisWeek = period.unit === 'week' && span(period, nowS).current;
  root.append(...[
    h('h1', { class: 'display-title reflect-title' }, 'Reflect'),
    controls(period, nowS, blocksIn(data, '0000-01-01T00:00', nowS, nowS)),
    shareCard(r.categories),
    listCard('루틴', r.routines, routineRow),
    listCard('프로젝트', r.projects, (e) => projectRow(e, nowS), DONE_NOTE),
    taskCard(r.tasks, nowS),
    section(null,
      row({ title: '기록', detail: '항목별, 일정별', trailing: '›', onClick: () => openRecords(period) }),
      thisWeek ? row({ title: '지난주 돌아보기', trailing: '›', onClick: openLastWeek }) : null),
  ].filter(Boolean));
}
