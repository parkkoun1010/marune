// 시간 잡기 (P10, P12, P76–P78, W53, A52, W24, W43, D38, D39): the request sheet, the ways into it, and the cards it
// puts at the top of Plan. The session lives in memory, as iOS's PlanningInteractionSession: a reload forgets a request
// that was not applied. Its steps and words are logic/request-session.js; the engine is core/planning/request.js.

import { dateKey, mondayOf } from '../../core/time.js';
import { now } from '../clock.js';
import { durationWheel } from '../manage/common.js';
import { go, refresh } from '../shell.js';
import { store } from '../store.js';
import { button, closeAllSheets, dateInput, field, h, openSheet, popPushed, section } from '../ui.js';
import * as S from './logic/request-session.js';
import { weekValues } from './logic/weekly-list.js';

document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL('./request.css', import.meta.url).href }));

let session = S.IDLE;
let sheet = null;
// What the sheet shows open (직접 설정, 직접's days), as iOS's @State of the request view.
const local = { direct: false, minutes: 0, custom: false, from: null, to: null };

/** iOS's SF Symbols as strokes: sparkles, hourglass, exclamationmark.triangle, and the rest. */
const PATHS = {
  sparkles: 'M12 3l1.8 4.9L19 9.5l-5.2 1.6L12 16l-1.8-4.9L5 9.5l5.2-1.6z M18.5 15l.7 1.8 1.8.7-1.8.7-.7 1.8-.7-1.8-1.8-.7 1.8-.7z',
  hourglass: 'M7 3h10 M7 21h10 M8 3c0 4 4 6 4 9s-4 5-4 9 M16 3c0 4-4 6-4 9s4 5 4 9',
  warning: 'M12 4 2.5 20h19z M12 10v4 M12 17h.01',
  done: 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z M8 12l3 3 5-6',
  calendar: 'M4 6h16v14H4z M4 10h16 M8 3v4 M16 3v4 M9 15l2 2 4-4',
  clock: 'M4 6h16v14H4z M4 10h16 M8 3v4 M16 3v4 M12 13v3l2 1',
  branch: 'M6 3v5a6 6 0 0 0 6 6 6 6 0 0 0 6-6V3 M12 14v7 M3 6l3-3 3 3 M15 6l3-3 3 3',
  short: 'M19 12a7 7 0 1 1-7-7 M12 8v4l3 2 M19 3v4 M19 10h.01',
  shield: 'M12 3 5 6v5c0 4 3 7 7 10 4-3 7-6 7-10V6z M9 12l2 2 4-4',
  arrow: 'M5 12h14 M13 6l6 6-6 6',
  down: 'M6 9l6 6 6-6',
  up: 'M6 15l6-6 6 6',
};

function mark(name, size = 18) {
  const ns = 'http://www.w3.org/2000/svg';
  const node = document.createElementNS(ns, 'svg');
  for (const [k, v] of Object.entries({ viewBox: '0 0 24 24', width: size, height: size, 'aria-hidden': 'true', class: 'req-icon' })) node.setAttribute(k, v);
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', PATHS[name]);
  node.append(path);
  return node;
}

/** The session moves on: the sheet and the tab shown draw it again. */
function set(next) {
  if (next === session) return;
  session = next;
  sheet?.refresh();
  refresh();
}

/** A step that asks the engine: "시간을 잡는 중…" shows first, then the answer, unless the request changed meanwhile. */
function run(next) {
  set(next);
  if (next.phase !== 'generating') return;
  requestAnimationFrame(() => setTimeout(() => {
    if (session !== next) return;
    // This week's stored Plan list counts, as iOS reads the stored list into every planning snapshot.
    const answered = S.ask(next, store.data, { values: weekValues(store.data, mondayOf(next.requestedAt)) });
    set(answered);
    // onProposalReady: the proposal waits on Plan's first screen, as iOS goes to Plan and builds its tabs again.
    if (answered.phase === 'proposal') toPlan();
  }, 0));
}

function toPlan() {
  closeAllSheets();
  go('plan');
  popPushed();
}

// ---- the ways in

/** 시간 잡기 for a 할 일: 할 일 상세 and the screens that added one. `bare` is + 할 일's target, without estimate or deadline. */
export function openFindTime(taskId, { bare = false } = {}) {
  const target = S.targetOf(store.data, taskId, { bare });
  if (!target || session.phase === 'applying') return;
  set(S.begin(session, target, now()));
  openRequest();
}

/** 할 일 상세's 시간 잡기: for a task still to be done; one on hold says why it has none, a finished one has none. */
export function findingTime(task) {
  if (task.status === 'todo' || task.status === 'doing') {
    return section(null, h('button', { type: 'button', class: 'row row--tap req-find', onclick: () => openFindTime(task.id) },
      mark('clock', 20), h('span', { class: 'row__title' }, '시간 잡기')));
  }
  return task.status === 'hold' ? section(null, h('p', { class: 'row req-hold' }, S.ON_HOLD)) : null;
}

/** Whether 다시 잡기 and 다시 계획하기 have a 할 일 to plan for: a routine's block or a bare project block has none. */
export const retakeOffered = (planId) => Boolean(S.repairTarget(store.data, planId));

/** 다시 잡기 under a block of Today: Plan, with a request fixed to the minutes the block left unused. */
export function retakeBlock(planId, minutes) {
  const found = S.repairTarget(store.data, planId);
  if (!found || session.phase === 'applying') return;
  set(S.beginRepair(session, found.target, found.plan, minutes, now()));
  toPlan();
  openRequest();
}

/** 다시 계획하기: Plan, with a new request for the block's 할 일. */
export function replanBlock(planId) {
  const found = S.repairTarget(store.data, planId);
  if (!found || session.phase === 'applying') return;
  set(S.begin(session, found.target, now()));
  toPlan();
  openRequest();
}

// ---- the request sheet

function openRequest() {
  if (!session.target) return;
  if (sheet) { sheet.refresh(); return; }
  Object.assign(local, { direct: false, minutes: 0, custom: false, from: null, to: null });
  let dock = null;
  let off = () => {};
  // Not `full`, which would take the bar of a 관리 screen under it with its +; iOS's request view has neither.
  sheet = openSheet({
    title: '시간 잡기', className: 'sheet--full sheet--request',
    render(body) {
      dock?.remove();
      dock = renderRequest(body);
      if (dock) body.after(dock);
    },
    onClose() {
      off();
      sheet = null;
      set(S.leave(session));
    },
  });
  off = store.subscribe(() => sheet?.refresh());
}

const choice = (label, selected, onClick, extra = null) => h('button', { type: 'button', class: 'req-choice', 'aria-pressed': String(selected), onclick: onClick }, label, extra);
const eyebrow = (text) => h('p', { class: 'req-eyebrow' }, text);
const pair = (...buttons) => h('div', { class: 'req-pair' }, buttons);

/** Draws the sheet into `body` and returns its bottom bar, if any. */
function renderRequest(body) {
  if (!session.target) return null;
  const e = S.editorOf(session, store.data, now());
  body.classList.add('req');
  // The DOM's own append writes a null as the text "null", so the parts that may be missing are left out first.
  body.append(...[
    h('header', { class: 'req-identity' }, h('p', { class: 'req-area' }, e.area), h('h3', { class: 'req-title' }, e.title)),
    amountSection(e), periodSection(e),
    e.existing ? existingSection(e.existing) : null,
    e.status ? statusSection(e.status) : null].filter(Boolean));
  return e.submit.shown ? h('div', { class: 'req-dock' },
    button('시간 제안 보기', () => run(S.generating(session, now())), { kind: 'primary', wide: true, disabled: !e.submit.enabled })) : null;
}

function amountSection(e) {
  return h('section', { class: 'req-section', 'aria-labelledby': 'req-amount' },
    eyebrow('시간'), h('h4', { class: 'req-question', id: 'req-amount' }, '시간을 얼마나 잡을까요?'),
    e.modes ? h('div', { class: 'req-choices req-modes', role: 'group', 'aria-label': '방식' },
      e.modes.map((m) => choice(m.title, m.selected, () => set(S.setMode(session, m.mode))))) : null,
    h('p', { class: 'req-amount' }, h('span', null, e.amountLabel), h('strong', null, e.amountText)),
    e.presets ? [
      h('div', { class: 'req-choices req-lengths', role: 'group', 'aria-label': '시간' },
        e.presets.map((p) => choice(p.label, p.selected, () => { local.direct = false; set(S.setMinutes(session, p.minutes)); }))),
      h('button', { type: 'button', class: 'req-toggle', 'aria-expanded': String(local.direct), onclick: toggleDirect },
        h('span', null, '직접 설정'), mark(local.direct ? 'up' : 'down', 16)),
      local.direct ? directPicker() : null,
    ] : null,
    h('p', { class: 'req-note' }, e.note));
}

function toggleDirect() {
  const { input } = session;
  const seed = input.chosen ? input.minutes : 0;
  Object.assign(local, local.direct ? { direct: false } : { direct: true, minutes: Math.min(Math.floor(seed / 60), 24) * 60 + (seed % 60) });
  sheet?.refresh();
}

/** 직접 설정: hours 0 to 24 and quarter hours; 완료 needs more than 0분. */
function directPicker() {
  const done = button('완료', () => {
    if (!(local.minutes > 0)) return;
    local.direct = false;
    set(S.setMinutes(session, local.minutes));
  }, { kind: 'quiet', small: true, disabled: !(local.minutes > 0) });
  return h('div', { class: 'req-panel' },
    durationWheel(local.minutes, (m) => { local.minutes = m; done.disabled = !(m > 0); }, 24, 0),
    pair(button('취소', () => { local.direct = false; sheet?.refresh(); }, { kind: 'quiet', small: true }), done));
}

function periodSection(e) {
  const [first, last] = e.points;
  const point = (p, end = false) => h('span', { class: `req-point${end ? ' req-point--end' : ''}` }, h('strong', null, p.day), h('small', null, p.weekday));
  return h('section', { class: 'req-section', 'aria-labelledby': 'req-period' },
    eyebrow('기간'), h('h4', { class: 'req-question', id: 'req-period' }, '언제 안에 잡을까요?'),
    h('div', { class: 'req-choices req-periods', role: 'group', 'aria-label': '기간' }, e.periods.map((p) => (p.preset === 'custom'
      ? choice(p.label, p.selected, toggleCustom)
      : choice(p.label, p.selected, () => { local.custom = false; set(S.selectPreset(session, p.preset, now())); })))),
    h('div', { class: 'req-span' }, point(first), h('span', { class: 'req-span__line' }, mark('arrow', 14)), point(last, true)),
    local.custom ? customPeriod() : null,
    h('p', { class: 'req-note' }, e.periodNote));
}

function toggleCustom() {
  const today = dateKey(now());
  const { input } = session;
  Object.assign(local, local.custom ? { custom: false } : { custom: true, from: input.from ?? today, to: input.to ?? input.from ?? today });
  sheet?.refresh();
}

/** 직접: 시작 날짜 from today and 마지막 날짜 (포함) from it; 완료 sets both. */
function customPeriod() {
  const ready = () => Boolean(local.from && local.to && local.to >= local.from);
  const done = button('완료', () => {
    if (!ready()) return;
    local.custom = false;
    set(S.setDates(session, local.from, local.to));
  }, { kind: 'quiet', small: true, disabled: !ready() });
  const last = dateInput({ value: local.to, min: local.from, onChange: (v) => { local.to = v; done.disabled = !ready(); } });
  const first = dateInput({ value: local.from, min: dateKey(now()), onChange: (v) => {
    local.from = v;
    last.min = v ?? '';
    done.disabled = !ready();
  } });
  return h('div', { class: 'req-panel req-custom' }, field('시작 날짜', first), field('마지막 날짜 (포함)', last),
    pair(button('취소', () => { local.custom = false; sheet?.refresh(); }, { kind: 'quiet', small: true }), done));
}

function existingSection(existing) {
  return h('section', { class: 'req-surface req-existing', 'aria-labelledby': 'req-existing' },
    h('h4', { id: 'req-existing' }, mark('calendar'), '이미 잡힌 시간'),
    existing.rows.map((r) => h('p', { class: 'req-existing__row' }, h('span', null, r.title), h('small', null, r.time))),
    h('p', { class: `req-existing__line${existing.strong ? ' is-strong' : ''}` }, existing.line));
}

const STATUS_ICONS = { generating: 'sparkles', failed: 'warning', choice: 'branch', shortage: 'short', preserved: 'shield', noAdditionalTime: 'done' };

/** What the request came to, under the period: a choice to make, a shortage, a refusal, or the wait. */
function statusSection(st) {
  const change = (part) => {
    set(S.resume(session));
    sheet?.body.querySelector(`#req-${part}`)?.scrollIntoView({ block: 'start', behavior: 'smooth' });
  };
  return h('section', { class: `req-surface req-status req-status--${st.kind}`, role: 'status' },
    h('h4', null, mark(STATUS_ICONS[st.kind]), st.title),
    st.message ? h('p', null, st.message) : null,
    st.kind === 'choice' ? [
      button(st.prefer, () => run(S.prefer(session)), { kind: 'primary', wide: true }),
      button(st.keep, () => run(S.keep(session)), { kind: 'quiet', wide: true }),
      h('p', { class: 'req-note' }, st.note),
    ] : null,
    st.split ? button(st.split, () => run(S.split(session, now())), { kind: 'primary', wide: true }) : null,
    st.change ? pair(button('시간 바꾸기', () => change('amount'), { kind: 'quiet', small: true }),
      button('기간 바꾸기', () => change('period'), { kind: 'quiet', small: true })) : null);
}

// ---- Plan's cards

/**
 * The 시간 잡기 cards for the top of Plan, in iOS's order: Iru's line while a choice waits (P10), then the proposal,
 * its refusal, or its result (P12). iOS puts the card of plans that overlap between the two (data-request-card).
 */
export function requestCards() {
  const line = S.iruLine(session);
  const card = session.target ? S.cardOf(session) : null;
  return [
    line ? h('div', { class: 'req-iru', data: { requestCard: 'iru' } }, h('img', { src: '../assets/iru.png', width: 34, height: 34, alt: '' }), h('p', null, line)) : null,
    card ? cardNode(card) : null,
  ].filter(Boolean);
}

function cardNode(card) {
  const again = () => { set(S.resume(session)); openRequest(); };
  const end = () => set(S.cancel(session));
  const changes = (disabled) => pair(button('시간 바꾸기', again, { kind: 'quiet', small: true, disabled }),
    button('기간 바꾸기', again, { kind: 'quiet', small: true, disabled }));
  if (card.kind === 'applied') {
    return h('section', { class: 'req-card', data: { requestCard: 'applied' } },
      h('h2', { class: 'req-card__label req-card__label--done' }, mark('done'), card.title),
      button('요청 끝내기', end, { kind: 'quiet', small: true }));
  }
  if (card.kind === 'failed') {
    return h('section', { class: 'req-card', data: { requestCard: 'failed' } },
      h('h2', { class: 'req-card__label req-card__label--failed' }, mark('warning'), card.title),
      h('p', { class: 'req-card__text' }, card.message),
      button('같은 조건 다시 검토', again, { kind: 'primary', wide: true }), changes(false),
      button('요청 끝내기', end, { kind: 'plain', small: true }));
  }
  return h('section', { class: 'req-card', 'aria-labelledby': 'req-card-label', data: { requestCard: 'proposal' } },
    h('p', { class: 'req-card__label', id: 'req-card-label' }, mark('sparkles'), card.label),
    h('h2', { class: 'req-card__title' }, card.title),
    h('p', { class: 'req-card__area' }, card.area),
    h('div', { class: 'req-card__amount' }, h('p', null, mark('hourglass', 16), card.amount[0]), h('p', null, card.amount[1])),
    card.options.length ? h('div', { class: 'req-card__group' }, h('p', { class: 'req-card__heading' }, '가능한 구성'),
      h('div', { class: 'req-choices', role: 'group', 'aria-label': '가능한 구성' }, card.options.map((o, i) =>
        choice(o.name, o.selected, () => set(S.pick(session, i)), h('small', null, o.detail))))) : null,
    h('div', { class: 'req-card__group' }, h('p', { class: 'req-card__heading' }, card.heading),
      h('ol', { class: 'req-card__rows' }, card.rows.map((r, i) => h('li', null, h('span', { class: 'req-card__n', 'aria-hidden': 'true' }, String(i + 1)),
        h('span', { class: 'req-card__when' }, h('span', null, r.interval), h('small', null, r.length)))))),
    button('이대로 적용', apply, { kind: 'primary', wide: true, disabled: card.busy }),
    changes(card.busy),
    button('제안 취소', end, { kind: 'plain', small: true, disabled: card.busy }));
}

/**
 * 이대로 적용: one write of the proposal's blocks, refused when the data changed since it was made. The undo label is
 * what makes a saved write resolve to an id (a refused one resolves to nothing), as 이번 주 맞추기's apply does.
 */
async function apply() {
  const waiting = S.approve(session);
  if (waiting === session) return;
  set(waiting);
  const data = store.data;
  const out = S.approval(waiting, data, now());
  if (!out.patch) { set(out.state); return; }
  let id;
  try {
    id = await store.write(out.patch, { expectedData: data, undo: '제안 적용', log: { kind: 'apply', summary: out.summary } });
  } catch {
    set(S.failApply(session, 'operationFailed'));
    return;
  }
  set(id ? S.applied(session) : S.failApply(session, 'stale'));
}
