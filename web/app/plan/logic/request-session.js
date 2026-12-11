// 시간 잡기 (P10, P12, P77, P78, W53, A52, D38, D39): iOS's PlanningInteractionSession as steps over a session value,
// and what its sheet (PlanningInteractionRequestEditorContent) and Plan's cards (MarunePlanView) say. Pure: the engine
// (core/planning/request.js) finds the time, app/plan/request.js keeps the session in memory, as iOS does, and draws it.
//
// session { target, input, phase, failure, outcome, proposal, requestedAt, choice }
//   target  { task, project, title, area, estimate, due, projectDue } (PlanningInteractionTarget)
//   input   { mode 'completion'|'allocation'|'buffer', purpose 'general'|{ kind: 'repair', plan }, minutes, chosen,
//             source 'estimate'|'draft'|null, preset, from, to (inclusive date keys), end (Date, 마감 전 only),
//             placement 'single'|'split' }
//   phase   'idle'|'editing'|'generating'|'proposal'|'choice'|'shortage'|'preserved'|'noAdditionalTime'|'applying'
//           |'applied'|'failed'; outcome is the engine's answer, proposal the 구성 picked from it.

import { applyFoundTime, findTime, requestPeriod, revisionOf } from '../../../core/planning/request.js';
import { DAY_NAMES, addDays, dateKey, daysBetween, duration, keyDate, mondayOf, monthDay } from '../../../core/time.js';
import { findPlan } from '../../../core/week.js';
import { categoryLook, taskCategory } from '../../manage/logic.js';

export const IDLE = Object.freeze({ target: null, input: null, phase: 'idle', failure: null, outcome: null, proposal: null, requestedAt: null, choice: null });

/** What 시간 잡기 plans for: a 할 일 with its 카테고리. `bare` leaves out the estimate and deadlines, as + 할 일 does. */
export function targetOf(data, id, { bare = false } = {}) {
  const task = data.tasks.find((t) => t.id === id);
  if (!task) return null;
  const project = task.project ? data.projects.find((p) => p.key === task.project) ?? null : null;
  return { task: task.id, project: task.project ?? null, title: task.title, area: categoryLook(data, taskCategory(data, task)).name ?? '미지정',
    estimate: bare ? null : task.estimate ?? null, due: bare ? null : task.due ?? null, projectDue: bare ? null : project?.due ?? null };
}

/** The 할 일 a block of Today was for, which 다시 잡기 and 다시 계획하기 plan for; none for a routine or a bare project block. */
export function repairTarget(data, planId) {
  const plan = findPlan(data, planId)?.plan;
  const id = plan && (plan.task ?? (data.tasks.some((t) => t.id === plan.item) ? plan.item : null));
  const target = id ? targetOf(data, id) : null;
  return target ? { target, plan } : null;
}

export function begin(state, target, now) {
  if (state.phase === 'applying') return state;
  const today = dateKey(now);
  const estimate = target.estimate > 0 ? target.estimate : null;
  return { ...IDLE, target, phase: 'editing', input: { mode: 'completion', purpose: 'general', minutes: estimate ?? 60,
    chosen: estimate != null, source: estimate != null ? 'estimate' : null, preset: 'today', from: today, to: today, end: null,
    placement: 'single' } };
}

/** 다시 잡기: the unused minutes of `plan`, fixed, as 완수형. */
export function beginRepair(state, target, plan, minutes, now) {
  const next = begin(state, target, now);
  if (next === state) return state;
  return { ...next, input: { ...next.input, mode: 'completion', purpose: { kind: 'repair', plan: plan.id }, minutes, chosen: true, source: 'draft' } };
}

/** invalidateReview: a change of the request drops what was found for it. */
function invalidate(state) {
  return state.phase === 'idle' ? state : { ...state, phase: 'editing', failure: null, outcome: null, proposal: null };
}

const editable = (state) => state.input && state.phase !== 'applying';
const general = (state) => state.input.purpose === 'general';

export function setMinutes(state, minutes) {
  if (!editable(state) || !general(state)) return state;
  const next = invalidate(state);
  return { ...next, input: { ...next.input, minutes, chosen: minutes > 0, source: 'draft' } };
}

export function setMode(state, mode) {
  if (!editable(state) || !general(state)) return state;
  const next = invalidate(state);
  return { ...next, input: { ...next.input, mode } };
}

/** 오늘, 3일, 7일, 마감 전 (through the day before the deadline's moment, and up to it), or 직접. */
export function selectPreset(state, preset, now) {
  if (!editable(state)) return state;
  const next = invalidate(state);
  const today = dateKey(now);
  const input = { ...next.input, preset, end: null };
  if (preset === 'today') Object.assign(input, { from: today, to: today });
  if (preset === 'threeDays') Object.assign(input, { from: today, to: addDays(today, 2) });
  if (preset === 'sevenDays') Object.assign(input, { from: today, to: addDays(today, 6) });
  if (preset === 'beforeDeadline') {
    const period = requestPeriod('beforeDeadline', { now, due: state.target.due, projectDue: state.target.projectDue });
    Object.assign(input, period.error ? { from: null, to: null }
      : { from: today, to: dateKey(new Date(period.end.getTime() - 1000)), end: period.end });
  }
  return { ...next, input };
}

/** 직접's 완료: the first and the last day, the last one included. */
export function setDates(state, from, to) {
  if (!editable(state)) return state;
  const next = invalidate(state);
  return { ...next, input: { ...next.input, preset: 'custom', end: null, from, to: from && to && to < from ? from : to } };
}

const canRequest = (s) => Boolean(s.target && s.input.chosen && s.input.minutes > 0 && s.input.from && s.input.to
  && s.phase !== 'generating' && s.phase !== 'applying');

/** 시간 제안 보기: the request at `now`, waiting for ask. `choice` answers a choice, asked again with its first `now`. */
export function generating(state, now, choice = null) {
  if (!state.target || state.phase === 'applying') return state;
  return { ...state, phase: 'generating', failure: null, outcome: null, proposal: null, requestedAt: now, choice };
}

/** Asks the engine what `generating` set up. `values` are this week's values of the Plan list. */
export function ask(state, data, { values = {} } = {}) {
  if (state.phase !== 'generating') return state;
  const { input, target } = state;
  const period = input.from && input.to ? { start: keyDate(input.from), end: input.end ?? keyDate(addDays(input.to, 1)) } : null;
  return settle(state, findTime({ data, now: state.requestedAt, task: target.task, minutes: input.chosen ? input.minutes : 0, period,
    mode: input.mode, placement: input.placement, purpose: input.purpose, values, choice: state.choice }));
}

/** The session once the engine answered: its kinds are the phases. */
export function settle(state, out) {
  if (state.phase !== 'generating') return state;
  return { ...state, phase: out.kind, outcome: out, proposal: out.kind === 'proposal' ? out.proposal : null,
    failure: out.kind === 'failed' ? out.reason : null };
}

/** "… 먼저" and "… 유지" of a choice: the same request asked again at its first moment with that answer. */
export const prefer = (state) => (state.phase === 'choice' ? generating(state, state.requestedAt, state.outcome.prefer.choice) : state);
export const keep = (state) => (state.phase === 'choice' ? generating(state, state.requestedAt, state.outcome.keep.choice) : state);

/** 나눠서 가능한 안 보기: pieces of 30 minutes or more, kept for the rest of the request. */
export function split(state, now) {
  if (!editable(state)) return state;
  const next = invalidate(state);
  return generating({ ...next, input: { ...next.input, placement: 'split' } }, now);
}

/** 가능한 구성: picks the `index`th proposal of the answer. */
export function pick(state, index) {
  const chosen = state.phase === 'proposal' ? state.outcome.choices[index] : null;
  return chosen && chosen.id !== state.proposal.id ? { ...state, proposal: chosen } : state;
}

export const approve = (state) => (state.phase === 'proposal' && state.proposal ? { ...state, phase: 'applying' } : state);

/**
 * 이대로 적용 on `data`: the patch to write and its 변경 기록 line, or the session refused, as stale when the data
 * changed since the proposal and else as approvalRejected (a block that no longer starts after now).
 */
export function approval(state, data, now) {
  if (state.phase !== 'applying') return { state };
  const out = applyFoundTime(data, state.proposal, now);
  if (out.error) return { state: failApply(state, revisionOf(data) !== state.proposal.revision ? 'stale' : 'approvalRejected') };
  return { state, patch: out.patch, summary: `새 일정 ${state.proposal.adds.length}개, 이동 0개` };
}

export const applied = (state) => ({ ...state, phase: 'applied', outcome: null, proposal: null });
export const failApply = (state, reason) => ({ ...state, phase: 'failed', failure: reason, outcome: null, proposal: null });

/** 시간 바꾸기, 기간 바꾸기, and 같은 조건 다시 검토: back to the request as it was. */
export function resume(state) {
  if (state.phase === 'applying') return state;
  return { ...state, phase: state.target ? 'editing' : 'idle', failure: null, outcome: null, proposal: null };
}

/** 제안 취소 and 요청 끝내기. */
export const cancel = (state) => (state.phase === 'applying' ? state : IDLE);

/** The request sheet closed: the request ends unless a proposal, its applying, or its result waits on Plan. */
const ENDS_WITH_SHEET = new Set(['editing', 'generating', 'choice', 'shortage', 'preserved', 'noAdditionalTime', 'failed']);
export const leave = (state) => (ENDS_WITH_SHEET.has(state.phase) ? cancel(state) : state);

// ---- words

const MODES = [['completion', '완수형'], ['allocation', '할당형'], ['buffer', '여유형']];
const AMOUNT = { completion: '필요 시간', allocation: '할당 시간', buffer: '최대 시간' };
const MODE_NOTES = { completion: '필요한 시간을 모두 잡아요.', allocation: '이미 잡힌 같은 할 일의 시간을 포함한 총 시간이에요.',
  buffer: '정한 시간 안에서 가능한 만큼만 잡아요. 0분일 수도 있어요.' };
const LENGTHS = [[30, '30분'], [60, '1시간'], [90, '1시간 30분'], [120, '2시간']];
const PERIOD_NOTES = {
  today: '오늘은 지금부터 오늘이 끝날 때까지예요.', threeDays: '오늘을 포함한 3일 안에서 살펴봐요.', sevenDays: '오늘을 포함한 7일 안에서 살펴봐요.',
  beforeDeadline: '날짜 마감은 그날 끝까지, 정확한 마감은 해당 시각까지 살펴봐요.', custom: '선택한 마지막 날짜를 포함해 살펴봐요.',
};
/** What the sheet says of a failure (failureMessage); the card says less (planningFailureMessage). */
export const ON_HOLD = '보류인 할 일이에요. 상태를 바꾼 뒤 시간을 잡아 주세요.';
const FAILURES = {
  periodRequired: '시작 날짜와 마지막 날짜를 선택해 주세요.', invalidDuration: '0보다 큰 시간을 선택해 주세요.',
  invalidPeriod: '요청 시간과 기간을 다시 확인해 주세요.',
  needsAllocation: '같은 할 일의 기존 일정이 있어요. 그 시간을 포함한 총량이라면 할당형을 선택해 주세요.', onHold: ON_HOLD,
  stale: '일정이나 보호 일정이 달라졌어요. 같은 조건으로 새 제안이 필요해요.',
  proposalUnavailable: '현재 조건과 보호 일정을 함께 지키는 제안을 만들지 못했어요.',
  approvalRejected: '일정이 바뀌었어요. 같은 조건으로 다시 검토해 주세요.',
  operationFailed: '일정과 보호 일정을 불러오지 못했어요. 조건은 그대로 두고 다시 시도해 주세요.',
};
const CARD_FAILURES = { stale: '일정이나 보호 일정이 바뀌었어요. 같은 조건으로 다시 검토해 주세요.',
  approvalRejected: '현재 일정에 적용할 수 없었어요. 같은 조건으로 다시 검토해 주세요.', onHold: ON_HOLD };

const point = (key) => (key ? { day: monthDay(key), weekday: DAY_NAMES[daysBetween(mondayOf(key), key)] } : { day: '미선택', weekday: '' });
const at = (key, minute) => { const d = keyDate(key); d.setMinutes(minute); return d; };

// iOS's DateIntervalFormatter (medium date, short time, ko_KR): the day once, then the times as one range.
const DATE = new Intl.DateTimeFormat('ko-KR', { dateStyle: 'medium' });
const TIME = new Intl.DateTimeFormat('ko-KR', { timeStyle: 'short' });
const intervalText = (start, end) => (dateKey(start) === dateKey(end) ? `${DATE.format(start)} ${TIME.formatRange(start, end)}`
  : `${DATE.format(start)} ${TIME.format(start)} ~ ${DATE.format(end)} ${TIME.format(end)}`);

/** The sheet: what each part says and which choices are on. */
export function editorOf(state, data, now) {
  const { target, input, phase } = state;
  const open = general(state);
  return {
    area: target.area, title: target.title,
    modes: open ? MODES.map(([mode, title]) => ({ mode, title, selected: input.mode === mode })) : null,
    amountLabel: AMOUNT[input.mode],
    amountText: input.chosen ? duration(input.minutes) : '미선택',
    presets: open ? LENGTHS.map(([minutes, label]) => ({ minutes, label, selected: input.chosen && input.minutes === minutes })) : null,
    note: input.source === 'estimate' ? '저장된 예상 시간을 가져왔어요. 남은 시간과 다를 수 있어요.'
      : open ? MODE_NOTES[input.mode] : '쓰지 않은 예정 시간만 다시 잡아요.',
    periods: [['today', '오늘'], target.due != null || target.projectDue != null ? ['beforeDeadline', '마감 전'] : ['threeDays', '3일'],
      ['sevenDays', '7일'], ['custom', '직접']].map(([preset, label]) => ({ preset, label, selected: input.preset === preset })),
    points: [input.from, input.to].map(point),
    periodNote: PERIOD_NOTES[input.preset],
    existing: existingOf(state, data, now),
    status: statusOf(state),
    submit: { shown: phase === 'editing' || phase === 'failed', enabled: canRequest(state) },
  };
}

/** 이미 잡힌 시간: the target's planned blocks in the period from now, and the line under them. */
function existingOf({ target, input }, data, now) {
  if (!input.from || !input.to) return null;
  const start = Math.max(keyDate(input.from).getTime(), now.getTime());
  const end = (input.end ?? keyDate(addDays(input.to, 1))).getTime();
  const tasks = new Set(data.tasks.map((t) => t.id));
  const blocks = [];
  for (const doc of data.weeks) {
    for (const plan of doc.plans) {
      if (plan.state !== 'planned' || (plan.task ?? (tasks.has(plan.item) ? plan.item : null)) !== target.task) continue;
      const day = addDays(doc.week, plan.day);
      const from = at(day, plan.start), to = at(day, plan.end);
      if (to.getTime() > start && from.getTime() < end) blocks.push({ from, to });
    }
  }
  if (!(start < end) || !blocks.length) return null;
  blocks.sort((a, b) => a.from - b.from);
  // What the blocks cover inside the period, overlaps once, in whole minutes (existingCoverageMinutes).
  let covered = 0, run = null;
  for (const b of blocks) {
    const from = Math.max(b.from.getTime(), start), to = Math.min(b.to.getTime(), end);
    if (run && from <= run.to) run.to = Math.max(run.to, to);
    else { if (run) covered += run.to - run.from; run = { from, to }; }
  }
  covered = Math.floor((covered + run.to - run.from) / 60000);
  const rows = blocks.map((b) => ({ title: target.title, time: intervalText(b.from, b.to) }));
  if (input.mode === 'allocation') {
    const more = input.chosen ? Math.max(input.minutes - covered, 0) : 0;
    return { rows, line: `기존 ${duration(covered)} 포함 · 새로 필요한 시간 ${duration(more)}`, strong: true };
  }
  return input.purpose === 'general' ? { rows, line: '기존 일정은 그대로 두고 새 시간을 잡아요.', strong: false }
    : { rows, line: `이미 잡힌 시간과 별개로 ${duration(input.minutes)}을 더 잡아요.`, strong: true };
}

function statusOf({ phase, failure, outcome }) {
  if (phase === 'generating') return { kind: 'generating', title: '시간을 잡는 중…' };
  if (phase === 'failed') return { kind: 'failed', title: '지금 조건으로 제안을 만들지 못했어요', message: FAILURES[failure] ?? FAILURES.operationFailed, change: true };
  if (phase === 'choice') {
    return { kind: 'choice', title: outcome.title, message: outcome.message, prefer: outcome.prefer.label, keep: outcome.keep.label, note: outcome.note };
  }
  if (phase === 'shortage') return { kind: 'shortage', title: outcome.title, message: outcome.message, split: outcome.split ?? null, change: true };
  if (phase === 'preserved') return { kind: 'preserved', title: outcome.title };
  if (phase === 'noAdditionalTime') return { kind: 'noAdditionalTime', title: outcome.title, message: outcome.message, change: true };
  return null;
}

/** The card at the top of Plan: the proposal, a refused one, or the result; none otherwise. */
export function cardOf(state) {
  const { phase, proposal, outcome, target } = state;
  if ((phase === 'proposal' || phase === 'applying') && proposal) {
    const adds = proposal.adds;
    return {
      kind: 'proposal', label: '제안 · 적용 전', title: target.title, area: target.area,
      amount: [proposal.summary.label, proposal.summary.detail],
      options: outcome.choices.length > 1
        ? outcome.choices.map((c) => ({ name: c.option.name, detail: c.option.detail, selected: c.id === proposal.id })) : [],
      heading: adds.length === 1 ? '제안 시간' : `나눠서 제안 · ${adds.length}회`,
      rows: adds.map((a) => ({ interval: intervalText(at(a.date, a.start), at(a.date, a.end)), length: duration(a.end - a.start) })),
      busy: phase === 'applying',
    };
  }
  if (phase === 'failed') return { kind: 'failed', title: '제안을 적용하지 못했어요', message: CARD_FAILURES[state.failure] ?? '같은 조건으로 다시 검토하거나 시간과 기간을 바꿔 주세요.' };
  if (phase === 'applied') return { kind: 'applied', title: '요청한 시간을 일정에 넣었어요' };
  return null;
}

/** Iru's line on Plan, only while the request waits for a choice. */
export const iruLine = (state) => (state.target && state.phase === 'choice' ? '함께 지킬 수 없는 목표가 있어요. 먼저 지킬 것을 골라 주세요.' : null);
