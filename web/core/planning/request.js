// 시간 잡기 (P77, P78, P12, W53, A52, D38, D39): the iOS PlanningInteractionSession, PlanningInteractionInput.makeRequest,
// and the words of PlanningInteractionRequestEditorContent and MarunePlanView, over the engine in core/planning.
// findTime, requestPeriod, and existingCoverage write nothing; applyFoundTime returns a patch for store.write.
//
// findTime({ data, now: Date, task: id, minutes, period: { start: Date, end: Date }, mode?, placement?, purpose?,
//            values?, choice? })
//   mode       'completion' 완료형 (default) | 'allocation' 할당형, counts the task's plans already in the period
//              | 'buffer' 여유형, as much as fits up to `minutes`
//   placement  'single' 한 번에 (default) | 'split' 나눠서, pieces of 30 minutes or more
//   purpose    'general' (default) | { kind: 'repair', plan } 다시 잡기 of a plan's unused time
//   values     이번 주 values of the Plan list, as context.js takes them
//   choice     prefer.choice or keep.choice of a 'choice' result; ask again with the same `now`
// → { kind: 'proposal', proposal, choices }   proposal { id, revision, task, minutes, adds, summary, option }
//       adds [{ date, week, day, start, end, item, task }] by time; summary { label, detail } is the amount line;
//       choices holds at most two proposals of different blocks (가능한 구성), the first being `proposal`.
//   | { kind: 'choice', title, message, prefer: { label, choice }, keep: { label, choice }, note, conflicts }
//       conflicts [{ id, title, minutes }]: the goals the request would leave short, and by how much
//   | { kind: 'shortage', title, message, split? }   split: the button that asks again with placement 'split'
//   | { kind: 'preserved', title, conflicts } | { kind: 'noAdditionalTime', title, message }
//   | { kind: 'failed', reason, title, message }
// applyFoundTime(data, proposal, now) → { patch: { put: { weeks } }, toast } | { error, title }
// requestPeriod(preset, { now, due?, projectDue?, from?, to? }) → { start, end } | { error }
//   preset 'today' | 'threeDays' | 'sevenDays' | 'beforeDeadline' | 'custom'; due is the task's, projectDue its
//   project's; from and to are the inclusive date keys of 'custom'.
// existingCoverage({ data, now, task, minutes, period }) → { minutes, additional, text }, what 할당형 already has.

import { buildContext, axisOf, coverageInPeriod } from './context.js';
import { planFromContext, digest } from './propose.js';
import { stampWeek } from '../week.js';
import { newId } from '../model.js';
import { addDays, dateKey, keyDate, parseStamp, duration } from '../time.js';

const MESSAGES = {
  periodRequired: '시작 날짜와 마지막 날짜를 선택해 주세요.',
  invalidDuration: '0보다 큰 시간을 선택해 주세요.',
  invalidPeriod: '요청 시간과 기간을 다시 확인해 주세요.',
  needsAllocation: '같은 할 일의 기존 일정이 있어요. 그 시간을 포함한 총량이라면 할당형을 선택해 주세요.',
  onHold: '보류인 할 일이에요. 상태를 바꾼 뒤 시간을 잡아 주세요.',
  stale: '일정이나 보호 일정이 달라졌어요. 같은 조건으로 새 제안이 필요해요.',
  proposalUnavailable: '현재 조건과 보호 일정을 함께 지키는 제안을 만들지 못했어요.',
  approvalRejected: '일정이 바뀌었어요. 같은 조건으로 다시 검토해 주세요.',
  operationFailed: '일정과 보호 일정을 불러오지 못했어요. 조건은 그대로 두고 다시 시도해 주세요.',
};

const failed = (reason) => ({ kind: 'failed', reason, title: '지금 조건으로 제안을 만들지 못했어요', message: MESSAGES[reason] });
const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const minutesOf = (list) => list.reduce((n, a) => n + a.end - a.start, 0);

/** What a proposal was made on; applying it needs the same. */
export function revisionOf(data) {
  return digest([JSON.stringify([data.categories, data.routines, data.projects, data.tasks, data.life, data.slots, data.events,
    data.records, (data.weeks ?? []).map((w) => [w.week, w.plans])])]);
}

/** The request on the minute axis: from now at the earliest, as makeRequest clamps it. */
function requestOf({ data, now, task, minutes, period, mode, placement, purpose, choice }) {
  if (!(minutes > 0)) return { error: 'invalidDuration' };
  if (!period?.start || !period?.end) return { error: 'periodRequired' };
  const axis = axisOf(now);
  const t = axis.ofDate(now);
  const start = Math.max(axis.ofDate(period.start), t), end = axis.ofDate(period.end);
  if (!(start < end)) return { error: 'invalidPeriod' };
  const repair = purpose === 'repair' || purpose?.kind === 'repair';
  return { horizon: { start: Math.min(t, start), end }, request: { task, minutes, mode, placement, purpose: repair ? 'repair' : 'general',
    period: { start, end }, choice, revision: revisionOf(data) } };
}

export function findTime({ data, now, task, minutes, period, mode = 'completion', placement = 'single', purpose = 'general',
  values = {}, choice = null }) {
  const asked = requestOf({ data, now, task, minutes, period, mode, placement, purpose, choice });
  if (asked.error) return failed(asked.error);
  const ctx = buildContext({ data, now, horizon: asked.horizon, values, request: asked.request });
  if (ctx.error) return failed(ctx.error === 'invalid' ? 'operationFailed' : ctx.error);
  return outcomeOf(ctx, planFromContext(ctx));
}

function outcomeOf(ctx, out) {
  const r = ctx.request;
  if (out.kind === 'noAdditionalTime') {
    const allocation = r.mode === 'allocation';
    return { kind: 'noAdditionalTime', title: allocation ? '이미 필요한 만큼 잡혀 있어요' : '이번에는 추가할 수 있는 시간이 없어요',
      message: allocation ? '선택한 기간에 이미 할당 시간만큼 일정이 있어요.' : '최대 시간은 상한이라 0분일 수 있어요.' };
  }
  if (out.kind === 'resolutions') return resolutionOutcome(ctx, out.options);
  const own = (p) => p.candidates.filter((c) => c.item === r.item).sort((a, b) => a.interval.start - b.interval.start);
  const all = [out.primary, ...out.alternatives].filter(Boolean);
  const chosen = r.placement === 'split' ? all.find((p) => own(p).length > 1) : out.primary;
  if (!chosen || !own(chosen).length) return failed('proposalUnavailable');
  // 가능한 구성: the chosen one, then others whose blocks differ (proposalChoices).
  const ids = new Set(), structures = new Set(), choices = [];
  for (const p of [chosen, ...all]) {
    const blocks = own(p);
    const structure = blocks.map((c) => `${c.interval.start}|${c.interval.end - c.interval.start}`).join(';');
    if (ids.has(p.id) || !blocks.length || structures.has(structure)) continue;
    ids.add(p.id);
    structures.add(structure);
    choices.push(proposalOf(ctx, p.id, blocks, choices.length));
    if (choices.length === 2) break;
  }
  return { kind: 'proposal', proposal: choices[0], choices };
}

function proposalOf(ctx, id, blocks, index) {
  const r = ctx.request;
  const adds = blocks.map((c) => ({ ...ctx.axis.placeOf(c.interval), item: r.task, task: r.task }));
  const minutes = minutesOf(adds);
  const summary = r.mode === 'allocation'
    ? { label: `할당 시간 · ${duration(r.minutes)}`, detail: `기존 일정 ${duration(r.existing?.minutes ?? 0)} + 새 제안 ${duration(minutes)}` }
    : r.mode === 'buffer' ? { label: `최대 시간 · ${duration(r.minutes)}`, detail: `실제로 확보한 시간 · ${duration(minutes)}` }
      : { label: `필요 시간 · ${duration(r.minutes)}`, detail: `제안된 시간 · ${duration(minutes)}` };
  return { id, revision: r.revision, task: r.task, minutes, adds, summary,
    option: { name: `안 ${index + 1}`, detail: `${adds.length}회 · ${duration(minutes)}` } };
}

/** The goals a choice or a kept goal names, by title (PlanningInteractionConflictPresentationMapper). */
function conflictsOf(ctx, options) {
  const option = options.find((o) => o.kind === 'chooseWorkItemRequestTradeoff' || o.kind === 'preserveExistingDesired');
  if (!option?.commitments.length) return [];
  const impacts = new Map((option.impacts ?? []).map((i) => [i.commitment, i.minutes]));
  const list = option.commitments.map((id) => {
    const c = ctx.commitments.get(id);
    return c && ['routine', 'project', 'workItem'].includes(c.kind) ? { id, title: c.title, minutes: impacts.get(id) ?? null } : null;
  });
  if (list.some((c) => !c)) return [];
  return list.sort((a, b) => a.title.localeCompare(b.title, 'ko', { numeric: true }) || cmp(a.id, b.id));
}

function resolutionOutcome(ctx, options) {
  const r = ctx.request;
  if (!options.length) return failed('proposalUnavailable');
  const conflicts = conflictsOf(ctx, options);
  const option = options.find((o) => o.kind === 'chooseWorkItemRequestTradeoff');
  const named = new Set(conflicts.map((c) => c.id));
  if (option?.commitments.length && named.size === option.commitments.length && option.commitments.every((id) => named.has(id))
    && conflicts.every((c) => c.minutes != null)) {
    const title = r.taskDoc.title;
    const answer = (kind) => ({ kind, commitments: option.commitments, resolution: option.id });
    return {
      kind: 'choice', title: '희망 목표가 겹쳐요',
      message: `${title}을 잡으면 ${conflicts.map((c) => `${c.title} ${duration(c.minutes)}`).join(', ')}을 확보하기 어려워요.`,
      prefer: { label: `${title} 먼저`, choice: answer('prefer') },
      keep: { label: `${conflicts.map((c) => c.title).join(', ') || '기존 희망 목표'} 유지`, choice: answer('preserve') },
      note: '고른 뒤에도 일정은 바뀌지 않아요. 새 제안이 나오면 따로 적용해 주세요.', conflicts,
    };
  }
  if (options.some((o) => o.kind === 'preserveExistingDesired')) return { kind: 'preserved', title: '기존 목표를 유지했어요', conflicts };
  return { kind: 'shortage', title: '함께 지킬 시간이 부족해요', message: shortageMessage(options),
    ...(r.placement === 'split' ? {} : { split: '나눠서 가능한 안 보기' }) };
}

/** The first failure the editor can say in words, in option order. */
function shortageMessage(options) {
  for (const f of options.flatMap((o) => o.failures ?? [])) {
    if (f.kind === 'insufficientTime') return `${duration(f.required)}이 필요하지만 ${duration(f.available)}만 사용할 수 있어요.`;
    if (f.kind === 'insufficientContiguousTime') return `${duration(f.required)}을 한 번에 넣을 수 있는 연속 시간이 없어요.`;
    if (f.kind === 'atomicWorkCannotFit') return '요청한 시간을 한 번에 넣을 연속 구간이 없어요.';
    if (f.kind === 'protectedTimeRequired') return `보호 일정 ${duration(f.minutes)}을 유지하면 요청한 시간을 넣을 수 없어요.`;
  }
  return '이 기간에는 필수 시간과 요청 조건을 함께 맞출 수 없어요.';
}

/**
 * 이대로 적용: the proposal's blocks as planned plans of their weeks, stamping a week first as the app would.
 * They are the engine's (source 'balance', not pinned), so a later 계획 세우기 may move them, as iOS moves an
 * applied proposal's blocks.
 */
export function applyFoundTime(data, proposal, now) {
  const refuse = (reason) => ({ error: MESSAGES[reason], title: '제안을 적용하지 못했어요' });
  if (revisionOf(data) !== proposal.revision) return refuse('stale');
  const axis = axisOf(now);
  if (proposal.adds.some((a) => axis.ofKey(a.date) + a.start <= axis.ofDate(now))) return refuse('approvalRejected');
  const docs = new Map();
  for (const add of proposal.adds) {
    const doc = docs.get(add.week) ?? data.weeks.find((w) => w.week === add.week) ?? stampWeek(data, add.week, now.toISOString());
    docs.set(add.week, { ...doc, plans: [...doc.plans, { id: `${add.week}:${newId('b')}`, item: add.item, day: add.day,
      start: add.start, end: add.end, source: 'balance', slot: null, task: add.task, state: 'planned', by: null, pinned: false }] });
  }
  return { patch: { put: { weeks: [...docs.values()] } }, toast: '요청한 시간을 일정에 넣었어요' };
}

const stampDate = (value) => { const { date, minute } = parseStamp(value); const d = keyDate(date); d.setMinutes(minute); return d; };

/** executionBoundary: the earlier of the task's and its project's deadline, each the end of its day unless timed. */
function boundaryOf(due, projectDue) {
  const list = [due && stampDate(due), projectDue && stampDate(projectDue)].filter(Boolean);
  return list.length ? new Date(Math.min(...list.map((d) => d.getTime()))) : null;
}

/** The period of a preset (selectPeriodPreset, then makeRequest's checks). */
export function requestPeriod(preset, { now, due = null, projectDue = null, from = null, to = null } = {}) {
  const today = dateKey(now);
  const span = (first, last, end = null) => {
    if (!first || !last) return { error: MESSAGES.periodRequired };
    if (first > last) return { error: MESSAGES.invalidPeriod };
    const start = new Date(Math.max(keyDate(first).getTime(), now.getTime()));
    const stop = end ?? keyDate(addDays(last, 1));
    return start < stop && now < stop ? { start, end: stop } : { error: MESSAGES.invalidPeriod };
  };
  if (preset === 'today') return span(today, today);
  if (preset === 'threeDays') return span(today, addDays(today, 2));
  if (preset === 'sevenDays') return span(today, addDays(today, 6));
  if (preset === 'beforeDeadline') {
    const boundary = boundaryOf(due, projectDue);
    if (!boundary || boundary <= now) return { error: MESSAGES.periodRequired };
    return span(today, dateKey(new Date(boundary.getTime() - 1000)), boundary);
  }
  return span(from, to);
}

/** 할당형's line under the amount: the task's plans in the period that have not ended, and what is still needed. */
export function existingCoverage({ data, now, task, minutes, period }) {
  const asked = requestOf({ data, now, task, minutes, period, mode: 'allocation', placement: 'single', purpose: 'general', choice: null });
  if (asked.error) return { minutes: 0, additional: Math.max(0, minutes || 0), text: null };
  const ctx = buildContext({ data, now, horizon: asked.horizon });
  const found = coverageInPeriod(ctx, task, asked.request.period, minutes);
  return { ...found, text: `기존 ${duration(found.minutes)} 포함 · 새로 필요한 시간 ${duration(found.additional)}` };
}
