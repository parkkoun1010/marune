// 계획 세우기 on the Plan tab (P13, P14, P18–P29, T71, R42): iOS u1's PlanningCommandView at Plan's root, under the
// root cards, with the state its coordinators keep (PlanningCommandCoordinator, ExecutionFeedbackCoordinator). The
// engine reads and plans (core/planning/weekly.js, logic/weekly-*.js); this module keeps the screen's state between
// draws and makes its writes: this week's values of the list at 계획 세우기, a proposal at 이대로 적용, a task's 예상
// 시간, and a 실행 확인 answer. It also has 겹치는 계획 (P11) and 옮길 계획 보기 (A40, P30, T12).
//
// renderPlanning(root)          appends the 이번 주 list, the planning state, 주의가 필요한 것, 실행 확인, 지난주 돌아보기,
//                               and Iru에게 말하기, in iOS's order
// adjustmentCard() → Node|null  겹치는 계획이 있어요, while the review it opens is not the screen's
// openPlanAdjustment()          옮길 계획 보기: 이번 주 맞추기 with a 보통 주, else the review of plans that overlap
// planReturned()                Plan shown again after another tab or the app: 실행 확인 is read again
// overlapHead(minutes, move)    the 겹친 시간 line of Today's overlap regions (app/reflect/today.js)
//
// Writes: weeks[].values (log 'target', 변경 N개), a proposal's week documents (log 'apply', 새 일정 N개, 이동 N개), a
// task's 예상 시간 as 관리's 할 일 saves it, and a record (log 'record').
//
// Web differences: planning runs in the page, so 계획 상태 shows for a moment and 진행 상황을 확인하는 중 not at all; the
// review 옮길 계획 보기 opens keeps the list's unsaved changes, where iOS opens Plan's screen anew without them.

import { dateKey, mondayOf } from '../../core/time.js';
import { stampWeek } from '../../core/week.js';
import { revisionOf } from '../../core/planning/request.js';
import { applyWeek, planWeek, weekAttention } from '../../core/planning/weekly.js';
import { now } from '../clock.js';
import { currentTab, go, openItem, refresh } from '../shell.js';
import { store } from '../store.js';
import { button, h } from '../ui.js';
import { openCategories } from '../manage/categories.js';
import { save, said } from '../manage/common.js';
import { openProjects } from '../manage/projects.js';
import { openRoutines } from '../manage/routines.js';
import { ANSWERS, WORDS, executionFeedback, outcomePatch, planAdjustmentNeed } from './logic/weekly-feedback.js';
import { interpretIru, iruCatalog } from './logic/weekly-iru.js';
import { applyEdit, durationText, fillFromIru, weekValues, weeklyList } from './logic/weekly-list.js';
import { openBalance } from './replan.js';
import { weeklyListView } from './weekly-list.js';

// iOS's symbols, drawn on 24 × 24.
const PATHS = {
  calendar: 'M4 6h16v14H4z M4 10h16 M8 3v4 M16 3v4',
  calendarClock: 'M4 6h16v14H4z M4 10h16 M8 3v4 M16 3v4 M12 13v3l2 1',
  calendarPlus: 'M4 6h16v14H4z M4 10h16 M8 3v4 M16 3v4 M12 12.5v5 M9.5 15h5',
  hourglass: 'M6 3h12 M6 21h12 M7 3v3a5 5 0 0 0 10 0V3 M7 21v-3a5 5 0 0 1 10 0v3',
  question: 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z M9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.6.3-1 .9-1 1.6v.6 M12 17h.01',
  signpost: 'M12 3v18 M5 6h11l3 3-3 3H5z',
  branch: 'M6 3v5a6 6 0 0 0 6 6 6 6 0 0 0 6-6V3 M12 14v7 M3 6l3-3 3 3 M15 6l3-3 3 3',
  checkFill: 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z M8 12l3 3 5-6',
  check: 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z M8 12l3 3 5-6',
  cycle: 'M20 12a8 8 0 0 1-14 5.3 M4 12a8 8 0 0 1 14-5.3 M18 3v4h-4 M6 21v-4h4',
  replan: 'M20 12a8 8 0 0 1-14 5.3 M4 12a8 8 0 0 1 14-5.3 M18 3v4h-4 M6 21v-4h4 M12 8.5v4 M12 15.5h.01',
  warning: 'M12 4 2.5 20h19z M12 10v4 M12 17h.01',
  alert: 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z M12 7.5v5 M12 16h.01',
  checkMessage: 'M20 5H4v11h4v4l5-4h7z M8.5 10.5l2 2 4-4',
  timer: 'M12 21a8 8 0 1 0 0-16 8 8 0 0 0 0 16Z M12 9v4l2.5 1.5 M10 2h4',
  review: 'M6 3h9l4 4v14H6z M9 17h6 M9 13.5h4 M9 10h2',
  pencilLine: 'M4 20h4L19 9l-4-4L4 16v4Z M13 20h7',
  overlap: 'M8 8h12v12H8z M16 8V4H4v12h4',
  plusCircle: 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z M12 8v8 M8 12h8',
  minusCircle: 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z M8 12h8',
  toCircle: 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z M8 12h8 M13 9l3 3-3 3',
  arrowRight: 'M5 12h14 M13 6l6 6-6 6',
};

function mark(name, size = 18) {
  const ns = 'http://www.w3.org/2000/svg';
  const node = document.createElementNS(ns, 'svg');
  for (const [k, v] of Object.entries({ viewBox: '0 0 24 24', width: size, height: size, 'aria-hidden': 'true', class: 'pw-icon' })) node.setAttribute(k, v);
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', PATHS[name]);
  node.append(path);
  return node;
}

// ---- the screen's state

const IDLE = { kind: 'idle' };
const QUIET = { kind: 'quiet' };
const STALE = {
  list: { caption: '바꾼 내용은 아직 저장되지 않았어요.', message: '검토하는 동안 일정이 바뀌었어요. 계획을 다시 세워 주세요.' },
  newWeek: { caption: '새 주가 시작됐어요.', message: '이번 주 목록을 다시 확인해 주세요.' },
  proposal: { caption: '이전 제안은 적용할 수 없어요.', message: '검토하는 동안 일정이 바뀌었어요. 계획을 다시 세워 주세요.' },
};
const UNAVAILABLE = '계획을 세우지 못했어요. 다시 시도해 주세요.';
const APPLY_FAILED = '계획을 적용하지 못했어요. 다시 시도해 주세요.';
const PROGRESS_FAILED = { kind: 'failed', title: '진행 상황을 확인하지 못했어요', detail: '다시 확인해 주세요.' };
const IRU_PLACEHOLDER = '예: 운동은 이번 주 3번, 취업 준비에 집중';

const S = {
  week: null, // the week `draft` was made in
  draft: {}, // the list's changes 계획 세우기 has not stored
  // idle | planning | interpreting | clarification | resolutions | tradeoff | review | applying | applied | stale | failed
  phase: IDLE,
  reasons: [], // 다시 검토하게 된 이유 of a review 실행 확인 or 옮길 계획 보기 opened
  adjusting: false, // the review 옮길 계획 보기 opened is the screen's (iOS's rootAdjustmentDestination)
  feedback: null, // the 실행 확인 card; null until Plan first shows
  feedbackRevision: null,
  savingEstimate: false,
  recording: false, // a 실행 확인 answer is being written
  serial: 0, // the operation that runs; one started later makes an earlier one's result go unused
};

const busy = () => S.savingEstimate || ['planning', 'interpreting', 'applying'].includes(S.phase.kind);

// A record changed while Plan shows, as 돌아보기 opened from here corrects one, checks again as asked, as iOS's
// ReviewView onExecutionCorrection does; this screen's own answer reads again by itself.
store.subscribe(({ collections }) => {
  if (S.feedback == null || S.recording || busy() || currentTab() !== 'plan' || !collections?.includes('records')) return;
  checkProgress(true);
});

/** Whether the list takes changes: not while something runs, not once applied, and not after a refused approval. */
function canChangeList() {
  if (S.savingEstimate) return false;
  if (S.phase.kind === 'stale') return S.phase.reason !== 'proposal';
  return !['planning', 'interpreting', 'applying', 'applied'].includes(S.phase.kind);
}

const draftOf = (week) => (S.week === week ? S.draft : {});
const stale = (reason) => ({ kind: 'stale', reason, ...STALE[reason] });
const failed = (message) => ({ kind: 'failed', message });

function begin(phase) {
  S.serial += 1;
  S.phase = phase;
  refresh();
  return S.serial;
}

/** Once the screen has drawn, so 계획 상태 shows before the plan is made in the page. */
const drawn = () => new Promise((resolve) => requestAnimationFrame(() => setTimeout(resolve, 0)));

let reads = { data: null, minute: null, values: new Map() };
/** What a draw reads of the engine, made again only when the data or the minute changed. */
function read(name, at, make) {
  const minute = Math.floor(at.getTime() / 60000);
  if (reads.data !== store.data || reads.minute !== minute) reads = { data: store.data, minute, values: new Map() };
  if (!reads.values.has(name)) reads.values.set(name, make());
  return reads.values.get(name);
}

// ---- the planning state (PlanningCommandCoordinator)

/** 계획 세우기: the list's changes are stored for this week, then the week is planned; with no change it only plans. */
async function planNow() {
  if (busy()) return;
  const at = now();
  const week = mondayOf(at);
  const data = store.data;
  if (S.week !== week && Object.keys(S.draft).length) {
    // The list was changed in the week before: none of it is for this week, so nothing is stored.
    S.draft = {};
    S.reasons = [];
    S.phase = stale('newWeek');
    checkProgress();
    return refresh();
  }
  const changes = weeklyList(data, at, draftOf(week)).changes;
  if (!changes) return plan();
  const serial = begin({ kind: 'planning' });
  const stored = await storeValues(data, at, changes.values, changes.count);
  if (serial !== S.serial) return;
  // A refused write keeps the list's changes for 계획 다시 세우기.
  if (stored !== 'stored') {
    S.phase = stored === 'stale' ? stale('list') : failed(UNAVAILABLE);
    return refresh();
  }
  S.draft = {};
  checkProgress();
  plan();
}

/** Stores `values` as this week's; 'stale' when the data changed under it. */
async function storeValues(data, at, values, count) {
  const week = mondayOf(at);
  const doc = data.weeks.find((w) => w.week === week) ?? stampWeek(data, week, at.toISOString());
  try {
    await store.write({ put: { weeks: [{ ...doc, values }] } }, { expectedData: data, log: { kind: 'target', summary: `변경 ${count}개` } });
  } catch (err) {
    console.error(err);
    return 'failed';
  }
  return store.find('weeks', week)?.values === values ? 'stored' : 'stale';
}

/** The rest of the week planned on this week's stored values. */
async function plan() {
  const serial = begin({ kind: 'planning' });
  S.reasons = [];
  await drawn();
  if (serial !== S.serial) return;
  const at = now();
  try {
    accept(planWeek({ data: store.data, now: at, values: weekValues(store.data, mondayOf(at)) }));
  } catch (err) {
    console.error(err);
    S.phase = failed(UNAVAILABLE);
  }
  refresh();
}

function accept(outcome, adaptive = false) {
  if (!adaptive) S.reasons = [];
  S.phase = outcome.kind === 'review' ? { kind: 'review', review: outcome.review } : { kind: outcome.kind, outcome };
}

/** 이 계획으로 다시 세우기: the picked plan's first goal is stored at 집중 for this week, then the week is planned again. */
async function chooseTradeoff(option) {
  if (S.phase.kind !== 'tradeoff' || !option.values) return;
  const data = store.data;
  const serial = begin({ kind: 'planning' });
  const stored = await storeValues(data, now(), option.values, 1);
  if (serial !== S.serial) return;
  if (stored !== 'stored') {
    S.phase = stored === 'stale' ? stale('list') : failed(UNAVAILABLE);
    return refresh();
  }
  checkProgress();
  plan();
}

function requestChange() {
  if (S.phase.kind !== 'review') return;
  S.reasons = [];
  S.phase = IDLE;
  refresh();
}

/** 이대로 적용: the proposal in one write, refused when the data changed since it was made. */
async function approve() {
  const p = S.phase;
  if (p.kind !== 'review') return;
  const data = store.data;
  const at = now();
  const serial = begin({ kind: 'applying', review: p.review });
  const out = applyWeek(data, p.review, at);
  if (out.kind !== 'applied') {
    S.phase = out.kind === 'stale'
      ? { kind: 'stale', reason: mondayOf(at) === p.review.week ? 'proposal' : 'newWeek', caption: out.caption, message: out.message }
      : failed(out.message);
    return refresh();
  }
  const { adds, moves } = p.review.changes;
  let id;
  try {
    id = await store.write(out.patch, { expectedData: data, undo: '계획 적용',
      log: { kind: 'apply', summary: `새 일정 ${adds.length}개, 이동 ${moves.length}개` } });
  } catch (err) {
    console.error(err);
    if (serial === S.serial) { S.phase = failed(APPLY_FAILED); refresh(); }
    return;
  }
  if (serial !== S.serial) return;
  if (!id) {
    S.phase = stale('proposal');
    return refresh();
  }
  S.phase = { kind: 'applied' };
  S.reasons = [];
  S.adjusting = false;
  checkProgress();
  refresh();
}

/** 다시 시도, and back from a screen 할 수 있는 일 opened: the screen is read again. */
function retry() {
  S.serial += 1;
  S.phase = IDLE;
  S.reasons = [];
  checkProgress();
  refresh();
}

/** 계획 다시 세우기 after a stale write: read again, then 계획 세우기 stores the list's kept changes and plans. */
function replanAfterStale() {
  if (S.phase.kind !== 'stale') return;
  retry();
  planNow();
}

/** 닫기 at Plan's root: Plan's screen opens again as it now is, at its top. */
function closeRoot() {
  S.adjusting = false;
  retry();
  scrollTo(0, 0);
}

/** A change in the list: a proposal, question, or result shown no longer answers it, so 계획 세우기 shows again. */
function changeList(list, edit) {
  if (!canChangeList()) return;
  const before = draftOf(list.week);
  const draft = applyEdit(list, before, edit);
  if (draft === before) return;
  S.week = list.week;
  S.draft = draft;
  dropResult();
  refresh();
}

function dropResult() {
  if (S.phase.kind === 'idle') return;
  S.phase = IDLE;
  S.reasons = [];
}

/** A task's 예상 시간 from the list, saved at once as its 할 일 saves it. */
async function saveEstimate(row, minutes) {
  if (!canChangeList() || row.kind !== 'task' || row.isBegun || row.placedStart != null || minutes === row.estimate) return;
  const task = store.find('tasks', row.ref);
  if (!task) return;
  dropResult();
  S.savingEstimate = true;
  refresh();
  await save({ put: { tasks: [{ ...task, estimate: minutes }] } }, { label: '할 일 편집', summary: said(task.title, '할 일', '수정') });
  S.savingEstimate = false;
  refresh();
}

/** 목록에 적기: Iru's text fills the list and stores nothing; 계획 세우기 stores it. */
function submitIntent() {
  const text = iruField?.value ?? '';
  if (!text.trim() || busy()) return;
  const at = now();
  const data = store.data;
  const week = mondayOf(at);
  const result = interpretIru(text, iruCatalog(data, at, weekValues(data, week)));
  if (result.kind === 'planningRequest') {
    S.phase = IDLE;
    return planNow();
  }
  if (result.kind === 'clarification') {
    S.phase = { kind: 'clarification', question: result.question };
    return refresh();
  }
  S.phase = IDLE;
  const draft = draftOf(week);
  const filled = canChangeList() ? fillFromIru(weeklyList(data, at, draft), draft, result.items) : { changed: false };
  if (!filled.changed) {
    S.phase = { kind: 'clarification', question: '이번 주 목록에서 무엇을 바꿀까요?' };
    return refresh();
  }
  S.week = week;
  S.draft = filled.draft;
  iruField.value = '';
  refresh();
  // The row the text changed first comes into view once drawn.
  requestAnimationFrame(() => document.querySelector(`#weekly-list [data-row="${CSS.escape(filled.first)}"]`)
    ?.scrollIntoView({ behavior: 'smooth', block: 'center' }));
}

// ---- 실행 확인 (ExecutionFeedbackCoordinator) and 옮길 계획 보기

/** 실행 확인 read again on this week's stored values. */
function checkProgress(userInitiated = false) {
  const at = now();
  const data = store.data;
  try {
    S.feedback = executionFeedback({ data, now: at, values: weekValues(data, mondayOf(at)), userInitiated });
  } catch (err) {
    console.error(err);
    S.feedback = PROGRESS_FAILED;
  }
  S.feedbackRevision = revisionOf(data);
}

export function planReturned() {
  // Nothing is read while a plan is made or applied.
  if (!busy()) checkProgress();
}

function chooseOutcome(answer) {
  const f = S.feedback;
  if (f?.kind !== 'clarification') return;
  if (!ANSWERS[answer].asksMinutes) return recordOutcome(f, answer, null);
  if (minutesField) minutesField.value = '';
  S.feedback = { kind: 'duration', answer, prompt: ANSWERS[answer].prompt, clarification: f };
  refresh();
}

const minutesOf = (text) => (/^\s*\d+\s*$/.test(text) && Number(text) > 0 ? Number(text) : null);

function submitDuration() {
  const f = S.feedback;
  const minutes = minutesOf(minutesField?.value ?? '');
  if (f?.kind !== 'duration' || !minutes) return;
  minutesField.value = '';
  recordOutcome(f.clarification, f.answer, minutes);
}

function cancelDuration() {
  if (S.feedback?.kind !== 'duration') return;
  minutesField.value = '';
  S.feedback = S.feedback.clarification;
  refresh();
}

function answerLater() {
  if (S.feedback?.kind !== 'clarification' && S.feedback?.kind !== 'duration') return;
  S.feedback = QUIET;
  refresh();
}

async function recordOutcome(clarification, outcome, minutes) {
  const data = store.data;
  const out = outcomePatch(data, clarification.target, outcome, minutes, now());
  // A card the data changed under is read again instead.
  if (!out.stale) {
    S.recording = true;
    try {
      await store.write(out.patch, { expectedData: data, log: { kind: 'record', summary: out.summary } });
    } catch (err) {
      console.error(err);
      S.feedback = PROGRESS_FAILED;
      return refresh();
    } finally {
      S.recording = false;
    }
  }
  checkProgress();
  refresh();
}

/** The review a 실행 확인 card or 옮길 계획 보기 opens, under 다시 검토하게 된 이유. */
function present(f) {
  S.serial += 1;
  S.reasons = f.reasons;
  accept(f.outcome, true);
}

/** The card's 옮길 계획 보기 or 할 수 있는 일 보기; a card the data changed under is read again instead. */
function openReview() {
  const f = S.feedback;
  if (f?.kind !== 'suggestion' && f?.kind !== 'replan') return;
  if (revisionOf(store.data) !== S.feedbackRevision) {
    checkProgress();
    return refresh();
  }
  S.feedback = QUIET;
  present(f);
  refresh();
}

export function openPlanAdjustment() {
  go('plan');
  // With a 보통 주, the plans an 일정 pushed out are met in 이번 주 맞추기.
  if (store.data.slots.length) openBalance();
  else openFreshAdjustment();
}

/** 옮길 계획 보기 without a 보통 주: the review of plans that overlap, or the record it waits for; else nothing. */
function openFreshAdjustment() {
  const at = now();
  const data = store.data;
  const values = weekValues(data, mondayOf(at));
  let f;
  try {
    if (!planAdjustmentNeed(data, at, values).needed) return;
    f = executionFeedback({ data, now: at, values, candidateTime: true });
  } catch (err) {
    console.error(err);
    S.feedback = PROGRESS_FAILED;
    return refresh();
  }
  if (f.kind !== 'suggestion' && f.kind !== 'replan' && f.kind !== 'clarification') return;
  S.adjusting = true;
  S.feedbackRevision = revisionOf(data);
  if (f.kind === 'clarification') {
    S.serial += 1;
    S.phase = IDLE;
    S.reasons = [];
    S.feedback = f;
  } else {
    S.feedback = QUIET;
    present(f);
  }
  // As iOS opens Plan's screen anew with it, at its top.
  scrollTo(0, 0);
  refresh();
}

export function adjustmentCard() {
  if (S.adjusting) return null;
  const at = now();
  const need = read('need', at, () => planAdjustmentNeed(store.data, at, weekValues(store.data, mondayOf(at))));
  if (!need.needed) return null;
  return h('section', { class: 'pw-card pw-adjust' },
    h('h3', { class: 'pw-card__title' }, mark('cycle'), h('span', null, WORDS.overlap.title)),
    h('p', { class: 'pw-adjust__detail' }, WORDS.overlap.detail),
    button(WORDS.overlap.action, openFreshAdjustment, { kind: 'primary', wide: true }));
}

export function overlapHead(minutes, move) {
  return h('div', { class: 'flow__overlap-head' },
    h('span', { class: 'flow__overlap-label' }, mark('overlap', 15), `겹친 시간 ${durationText(minutes)}`),
    move ? button('옮길 계획 보기', move, { kind: 'quiet', small: true }) : null);
}

// ---- drawing

export function renderPlanning(root) {
  if (S.feedback == null) checkProgress();
  const at = now();
  const data = store.data;
  const week = mondayOf(at);
  const list = weeklyList(data, at, draftOf(week));
  const attention = read('attention', at, () => weekAttention({ data, now: at, values: weekValues(data, week) }));
  root.append(h('div', { class: 'pw' },
    list.rows.length ? weeklyListView(list, { canChange: canChangeList(), canSaveEstimates: true,
      onEdit: (edit) => changeList(list, edit), onEstimate: saveEstimate }) : null,
    stateSection(list),
    attention.length ? card('주의가 필요한 것', 'alert', attention.map((a) => h('div', { class: 'pw-item' },
      h('strong', null, a.title), h('p', { class: 'pw-secondary' }, a.detail)))) : null,
    feedbackSection(),
    card('지난주 돌아보기', 'review', secondary('자세히 보기', () => openItem('lastWeek'))),
    iruSection()));
  iruField.restore();
  minutesField?.restore();
}

function card(title, icon, ...content) {
  return h('section', { class: 'pw-card' }, h('h3', { class: 'pw-card__title' }, mark(icon), h('span', null, title)), ...content);
}
const primary = (label, onClick, options = {}) => button(label, onClick, { kind: 'primary', wide: true, ...options });
const secondary = (label, onClick, options = {}) => button(label, onClick, { kind: 'quiet', ...options });
const lines = (texts, cls = null) => texts.map((text) => h('p', { class: cls }, text));
const divider = () => h('div', { class: 'pw-divider', role: 'presentation' });

function stateSection(list) {
  const p = S.phase;
  switch (p.kind) {
    case 'planning':
    case 'interpreting':
      return card('계획 상태', 'hourglass', h('div', { class: 'pw-progress', role: 'status' }, h('span', { class: 'pw-spin', 'aria-hidden': 'true' }),
        p.kind === 'interpreting' ? '입력한 내용을 읽는 중…' : '계획을 세우는 중…'));
    case 'clarification':
      return card('한 가지만 더 알려 주세요', 'question', h('p', null, p.question), secondary('입력 다시 보기', () => { S.phase = IDLE; refresh(); }));
    case 'resolutions':
      return resolutionCard(p.outcome, list);
    case 'tradeoff':
      return tradeoffCard(p.outcome);
    case 'review':
    case 'applying':
      return p.review.changesSchedule ? changesCard(p.review, p.kind === 'applying') : summaryCard(p.review);
    case 'applied':
      return card('적용 완료', 'checkFill', primary('닫기', closeRoot));
    case 'stale':
      return card('계획 상태가 바뀌었어요', 'cycle', h('p', { class: 'pw-small' }, p.caption), h('p', { class: 'pw-secondary' }, p.message),
        primary('계획 다시 세우기', replanAfterStale));
    case 'failed':
      return card('계획을 계속하지 못했어요', 'warning', h('p', { class: 'pw-secondary' }, p.message), secondary('다시 시도', retry));
    default: {
      const start = primary('계획 세우기', planNow, { disabled: busy() });
      start.prepend(mark('calendarClock'));
      return start;
    }
  }
}

/** 다시 검토하게 된 이유, over a review 실행 확인 or 옮길 계획 보기 opened. */
function reviewReasons() {
  if (!S.reasons.length) return [];
  return [h('div', { class: 'pw-lines' }, h('h4', null, WORDS.reasons), lines(S.reasons.map((r) => `• ${r.text}`))), divider()];
}

// Where an answer of 할 수 있는 일 can be made; coming back reads the screen again. The web's calendar is Today's, opened
// on today's 일 as iOS's ScheduleCalendarView opens.
const DESTINATIONS = {
  routineList: (back) => openRoutines({ onClose: back }),
  projectList: (back) => openProjects({ onClose: back }),
  lifeArea: (back) => openCategories({ onClose: back }),
  calendar: (back) => { back(); openItem('calendarDate', dateKey(now())); },
};

function resolutionCard(outcome, list) {
  return card(outcome.title, 'signpost', ...reviewReasons(), h('p', { class: 'pw-caption' }, outcome.caption),
    outcome.options.map((option) => resolutionRow(option, list)), secondary(outcome.retry, planNow));
}

function resolutionRow(option, list) {
  const label = [h('strong', null, option.title), h('span', null, option.detail)];
  const row = (onClick) => h('button', { type: 'button', class: 'btn btn--quiet pw-option', onclick: onClick }, label);
  // The week is set in the list, so 이번 주 목표 줄이기 brings the list into view.
  if (option.action === 'weeklyDirection' && list.rows.length) {
    return row(() => document.getElementById('weekly-list')?.scrollIntoView({ behavior: 'smooth', block: 'start' }));
  }
  const open = DESTINATIONS[option.action];
  return open ? row(() => open(retry)) : h('div', { class: 'pw-option' }, label);
}

function tradeoffCard(outcome) {
  return card(outcome.title, 'branch', ...reviewReasons(), h('p', { class: 'pw-caption' }, outcome.caption),
    h('p', { class: 'pw-secondary' }, outcome.question),
    outcome.options.map((option) => h('div', { class: 'pw-choice' }, h('strong', null, option.title),
      h('p', { class: 'pw-secondary' }, option.summary), secondary(outcome.choose, () => chooseTradeoff(option)))));
}

function summaryCard(review) {
  return card(review.title, 'calendar', ...reviewReasons(), h('p', null, review.summary), primary('닫기', closeRoot),
    review.reasons.length ? [divider(), h('h4', null, '제안한 이유'), lines(review.reasons.map((r) => `• ${r}`))] : null,
    review.tradeoffs.length ? [divider(), h('h4', null, '아직 남는 점'), lines(review.tradeoffs.map((t) => `• ${t}`))] : null);
}

/** 계획 제안 for a proposal that changes the schedule: why it opened unless its rows show it, its rows, what it leaves out. */
function changesCard(review, applying) {
  const why = S.reasons.filter((r) => !r.shownByRows);
  const apply = applying
    ? h('button', { type: 'button', class: 'btn btn--primary', disabled: true, 'aria-label': '이대로 적용' }, h('span', { class: 'pw-spin' }))
    : button('이대로 적용', approve, { kind: 'primary' });
  return card(review.title, 'calendarPlus',
    why.length ? h('div', { class: 'pw-why' }, lines(why.map((r) => r.text))) : null,
    h('div', { class: 'pw-rows' }, review.rows.map(proposalRow)),
    review.leftOut.length ? h('div', { class: 'pw-left' }, lines(review.leftOut)) : null,
    h('div', { class: 'pw-approve' }, secondary('수정 요청', requestChange, { disabled: applying }), apply));
}

const ROW_ICONS = { actual: 'calendar', draftAdded: 'plusCircle', draftMovedTo: 'toCircle', draftCancelled: 'minusCircle' };

/** One line to a row: the kind's icon, the title, which gives way when long, 쉼 for a plan left to rest, and the time. */
function proposalRow(row) {
  const time = row.from != null ? [row.from, mark('arrowRight', 12), row.to] : [row.time];
  return h('div', { class: `pw-row pw-row--${row.kind}`, role: 'group', 'aria-label': row.label },
    h('span', { class: 'pw-row__icon', 'aria-hidden': 'true' }, mark(ROW_ICONS[row.kind], 17)),
    h('span', { class: 'pw-row__title', 'aria-hidden': 'true' }, row.title),
    row.word ? h('span', { class: 'pw-row__word', 'aria-hidden': 'true' }, row.word) : null,
    h('span', { class: 'pw-row__time', 'aria-hidden': 'true' }, time));
}

function feedbackSection() {
  const f = S.feedback;
  switch (f?.kind) {
    case 'clarification':
      return card(WORDS.outcome, 'checkMessage', h('strong', { class: 'pw-headline' }, f.title), h('p', { class: 'pw-secondary' }, f.detail),
        h('div', { class: 'pw-answers' }, Object.entries(ANSWERS).map(([answer, a]) => secondary(a.label, () => chooseOutcome(answer)))),
        button(WORDS.later, answerLater, { kind: 'plain' }));
    case 'duration': {
      const field = minutesInput();
      minutesSave = primary(WORDS.save, submitDuration, { disabled: !minutesOf(field.value) });
      return card(WORDS.duration, 'timer', h('p', { class: 'pw-secondary' }, f.prompt), field,
        h('div', { class: 'pw-pair' }, secondary(WORDS.cancel, cancelDuration), minutesSave));
    }
    case 'suggestion':
    case 'replan':
      return card(f.title, f.kind === 'replan' ? 'replan' : 'calendarClock', h('p', { class: 'pw-secondary' }, f.detail),
        primary(f.action, openReview));
    case 'noChange':
      return card(f.title, 'check');
    case 'failed':
      return card(f.title, 'warning', h('p', { class: 'pw-secondary' }, f.detail),
        secondary(WORDS.retry, () => { checkProgress(true); refresh(); }));
    default:
      return null;
  }
}

/**
 * A field kept across draws, so typing survives the minute's draw: the draw takes the field out, which blurs it, and
 * gives the focus back when it puts the field in again in the same task.
 */
function keptField(field, onInput) {
  let blurred = false;
  field.addEventListener('blur', () => {
    blurred = true;
    queueMicrotask(() => { blurred = false; });
  });
  field.addEventListener('input', onInput);
  field.restore = () => { if (blurred && field.isConnected) field.focus({ preventScroll: true }); };
  return field;
}

let minutesField = null;
let minutesSave = null;
function minutesInput() {
  minutesField ??= keptField(h('input', { type: 'text', inputmode: 'numeric', class: 'pw-field', placeholder: WORDS.minutes,
    'aria-label': WORDS.minutes, autocomplete: 'off' }), () => { minutesSave.disabled = !minutesOf(minutesField.value); });
  return minutesField;
}

let iruField = null;
let iruSubmit = null;
function iruSection() {
  iruField ??= keptField(h('textarea', { class: 'pw-field pw-iru__field', rows: 2, placeholder: IRU_PLACEHOLDER, 'aria-label': 'Iru에게 말하기' }),
    () => { iruSubmit.disabled = !iruField.value.trim() || busy(); });
  iruField.disabled = busy();
  iruSubmit = button('목록에 적기', submitIntent, { kind: 'quiet', wide: true, disabled: !iruField.value.trim() || busy() });
  iruSubmit.prepend(mark('pencilLine'));
  return h('section', { class: 'pw-card pw-iru' },
    h('div', { class: 'pw-iru__head' }, h('img', { src: '../assets/iru.png', width: 32, height: 32, alt: '' }), h('h3', null, 'Iru에게 말하기')),
    iruField, iruSubmit);
}
