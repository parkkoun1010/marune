// 실행 확인 (P14) and 겹치는 계획 (P11, A40, T12): iOS u1's ExecutionFeedbackCoordinator and what it runs
// (CurrentPlanHealthEvaluator, ReplanNeedEvaluator, AdaptiveReplanner, ExecutionClarificationSelector,
// ExecutionFeedbackPresentationMapper) over the web's stored model and planning engine. Pure: it reads `data` and writes
// nothing; outcomePatch returns a patch for store.write.
//
// executionFeedback({ data, now: Date, values?, userInitiated?, candidateTime? }) → the Plan tab's 실행 확인 card
//   { kind: 'quiet' }
//   | { kind: 'clarification', outcomeRequired: true, title, detail, target: { plan, week, revision } }
//   | { kind: 'suggestion' | 'replan', title, detail, action, reasons, outcome }   outcome is planWeek's (weekly.js);
//       reasons [{ text, shownByRows }] are 다시 검토하게 된 이유, of which the review lists those not shownByRows
//   | { kind: 'noChange', title }   only when userInitiated (진행 상황 다시 확인)
//   | { kind: 'failed', title, detail }   a replan iOS's AdaptiveReplanner cannot make; WORDS.retry asks again
//   values         this week's values of the Plan list, as context.js takes them
//   candidateTime  false on entering the tab and on 진행 상황 다시 확인 (iOS's explicitFactsOnly: no free time is known,
//                  so nothing can be added or moved); true behind 옮길 계획 보기 (userRequestedCandidateTime), where a
//                  suggestion or replan opens its review and a clarification shows on the Plan tab's card instead
// planAdjustmentNeed(data, now, values?) → { needed, reasons }   겹치는 계획이 있어요 (hasPlanAdjustmentNeed): a plan
//   overlaps another block or a 보호 일정
// ANSWERS    what each answer of a clarification needs; with no timer on the web, 완료 and 일부 always ask for minutes
// outcomePatch(data, target, outcome 'done'|'partial'|'missed', minutes|null, now: Date) → { patch, summary }
//   | { stale: true } once the data has changed since the card; bad minutes throw a RangeError
// WORDS      the card words the results do not carry
//
// The web's model in iOS's terms: a plan is a block the planner approved, user-locked when the user put it ('user', which
// the web always pins) or pinned it; an 일정 is a fixed block; a fixed 보호 일정 with its travel time is a blocking
// recurring constraint; a record is the block's evidence (완료, 일부, 못 함). The web has no timer, no conflicting
// records, no work graph, and no ongoing execution, so their reasons and the deferred card never occur.

import { buildContext, axisOf, evaluatePressure, deficitOf } from '../../../core/planning/context.js';
import { contains, iv, overlaps } from '../../../core/planning/geometry.js';
import { validIntervals } from '../../../core/planning/place.js';
import { planFromContext } from '../../../core/planning/propose.js';
import { revisionOf } from '../../../core/planning/request.js';
import { planWeek } from '../../../core/planning/weekly.js';
import { MISSING_DEMAND, resolutionRows } from '../../../core/planning/words.js';
import { makeRecord } from '../../../core/week.js';
import { itemOf, recordId } from '../../../core/model.js';
import { DAY, addDays, dateKey } from '../../../core/time.js';

export const ANSWERS = {
  done: { label: '완료', asksMinutes: true, prompt: '완료한 실제 시간을 입력해 주세요.' },
  partial: { label: '일부', asksMinutes: true, prompt: '실제로 진행한 시간을 입력해 주세요.' },
  missed: { label: '못 함', asksMinutes: false, prompt: null },
};

export const WORDS = {
  checking: '진행 상황을 확인하는 중', refresh: '진행 상황 다시 확인', retry: '다시 확인',
  // A clarification: this title over the block's, then the ANSWERS, then 나중에 답하기 (writes nothing).
  outcome: '결과를 기록해 주세요', later: '나중에 답하기',
  duration: '실제 진행 시간을 알려 주세요', minutes: '분', cancel: '취소', save: '기록',
  reasons: '다시 검토하게 된 이유',
  overlap: { title: '겹치는 계획이 있어요', detail: '새 일정이나 보호 일정과 겹쳐요.', action: '옮길 계획 보기' },
};

// ReplanNeedLevel: none 0, refreshOnly 1, suggested 2, replanRequired 3.
const REFRESH = 1, SUGGESTED = 2, REQUIRED = 3;
const QUIET = { kind: 'quiet' };
const RECORDED = { done: '완료로', partial: '일부로', missed: '못 함으로' };
const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const allows = (c, i) => (c.kind === 'none' ? true : c.kind === 'window' ? i.start >= c.start && i.end <= c.end : i.end <= c.end);

/** A ReplanNeedReason with iOS's canonicalOrderKey, by which reasons are ordered and kept once. */
function reason(kind, level, code, fields, refs = {}) {
  return { kind, level, key: [9 - level, code, ...fields.map((f) => f ?? '')].join('|'), ...refs };
}
const observed = (block) => reason('observed', REFRESH, '00', [block]);
const minimumLost = (c, feasibility) =>
  reason('minimumLost', feasibility === 'recoverable' ? SUGGESTED : REQUIRED, '02', [feasibility, c], { commitment: c });
const recovery = (p) => (p.incomplete ? 'incomplete' : p.shortfalls.length || p.level === 'infeasible' ? 'infeasible' : 'recoverable');

export function executionFeedback({ data, now, values = {}, userInitiated = false, candidateTime = false }) {
  const assessment = evaluate(data, now, values, candidateTime);
  const { ctx, reasons, level } = assessment;
  if (level < SUGGESTED) return QUIET;
  const asks = reasons.filter((r) => r.kind === 'confirm');
  if (asks.length) return clarification(ctx, asks);
  const outcome = candidateTime ? planWeek({ data, now, values }) : explicitOutcome(assessment);
  if (!outcome || unchanged(outcome)) {
    if (level === SUGGESTED) return userInitiated ? { kind: 'noChange', title: '현재 계획을 유지해도 괜찮아요' } : QUIET;
    // A 최소 nothing can be added to stays quiet (minimumCoverageUnplaceable); any other replan the planner cannot
    // make throws in AdaptiveReplanner, which the coordinator shows as its failure.
    if (reasons.every((r) => r.level < REQUIRED || r.kind === 'minimumLost')) return QUIET;
    return { kind: 'failed', title: '진행 상황을 확인하지 못했어요', detail: '다시 확인해 주세요.' };
  }
  return {
    kind: level === REQUIRED ? 'replan' : 'suggestion',
    title: level === REQUIRED ? '계획을 조정해야 해요' : '계획을 다시 세울 수 있어요',
    detail: cardDetail(outcome),
    action: outcome.kind === 'resolutions' ? '할 수 있는 일 보기' : '옮길 계획 보기',
    reasons: triggerReasons(assessment),
    outcome,
  };
}

export function planAdjustmentNeed(data, now, values = {}) {
  const assessment = evaluate(data, now, values, true);
  return { needed: assessment.reasons.some((r) => r.kind === 'conflict' || r.kind === 'recurring'), reasons: triggerReasons(assessment) };
}

export function outcomePatch(data, target, outcome, minutes, now) {
  const answer = ANSWERS[outcome];
  if (!answer || (answer.asksMinutes ? !(Number.isInteger(minutes) && minutes > 0) : minutes != null)) {
    throw new RangeError(`${outcome} takes ${answer?.asksMinutes ? 'whole minutes above 0' : 'no minutes'}`);
  }
  // Any change since the card may have recorded, moved, or removed its block.
  if (revisionOf(data) !== target.revision) return { stale: true };
  const record = makeRecord(data, { kind: 'block', id: target.plan }, outcome, minutes, now.toISOString());
  return { patch: { put: { records: [record] } }, summary: `${record.title || '예정했던 일정'} 결과를 ${RECORDED[outcome]} 기록했어요.` };
}

// ---- the assessment (ReplanNeedEvaluator)

/** The week's reasons in iOS's order, each once, and the highest level among them. */
function evaluate(data, now, values, candidateTime) {
  const ctx = buildContext({ data, now, horizon: { start: axisOf(now).ofKey(dateKey(now)), end: 7 * DAY }, values });
  // explicitFactsOnly knows no free time, so whatever demand is left cannot fit.
  const pressure = candidateTime ? ctx.pressure : evaluatePressure(ctx, { allocatable: [] });
  const found = [...planHealth(ctx), ...periodSurplus(ctx), ...evidenceGaps(pressure), ...minimumGaps(ctx, pressure),
    ...observations(ctx, pressure)];
  const reasons = [...new Map(found.map((r) => [r.key, r])).values()].sort((a, b) => cmp(a.key, b.key));
  return { ctx, pressure, reasons, level: Math.max(0, ...reasons.map((r) => r.level)) };
}

/** The goal a plan serves (commitmentID(for:)): its task's own, else its project's; its routine's; its project's. */
function commitmentOf(ctx, plan) {
  const found = itemOf(ctx.data, plan.task ?? plan.item);
  if (!found) return null;
  const ids = found.kind === 'task' ? [`work-item:${found.item.id}`, `project:${found.item.project}`] : [`${found.kind}:${found.item.key}`];
  return ids.find((id) => ctx.commitments.has(id)) ?? null;
}

/**
 * CurrentPlanHealthEvaluator: each overlap of a block still ahead with a later one, unless neither may move; each 보호
 * 일정 a plan the planner may move meets; and each plan whose work is gone or outside where it may be done.
 */
function planHealth(ctx) {
  const { now } = ctx;
  const times = recurringTimes(ctx);
  const ahead = ctx.resources.blocks.filter((b) => b.whole.end > now)
    .sort((a, b) => a.whole.start - b.whole.start || a.whole.end - b.whole.end || cmp(a.id, b.id));
  return ahead.flatMap((block, i) => {
    const overlap = (other) => [Math.max(block.whole.start, other.start, now), Math.min(block.whole.end, other.end)];
    const out = ahead.slice(i + 1)
      .filter((other) => overlaps(block.whole, other.whole) && (block.policy !== 'immutable' || other.policy !== 'immutable'))
      .map((other) => reason('conflict', REQUIRED, '05',
        [block.id, other.id, ...overlap(other.whole), block.plan && commitmentOf(ctx, block.plan)], { block: block.id, other: other.id }));
    if (block.policy === 'movable') {
      for (const t of times.filter((t) => overlaps(block.whole, t.interval))) {
        out.push(reason('recurring', REQUIRED, '05a', [block.id, t.pattern, ...overlap(t.interval)], { block: block.id, pattern: t.pattern }));
      }
    }
    return block.plan ? [...out, ...sourceHealth(ctx, block)] : out;
  });
}

/** Each fixed 보호 일정 around the horizon with its travel time, as context.js blocks it, and its pattern. */
function recurringTimes({ data, axis, horizon }) {
  const out = [];
  for (const f of data.life ?? []) {
    if (f.need != null) continue;
    for (let index = Math.floor(horizon.start / DAY) - 1; index <= Math.ceil(horizon.end / DAY) + 1; index++) {
      const date = addDays(axis.anchor, index);
      if (!f.days.includes(((index % 7) + 7) % 7) || (f.from != null && date < f.from) || (f.to != null && f.to < date)) continue;
      out.push({ pattern: f.id, interval: iv(index * DAY + f.start - (f.travelBefore || 0), index * DAY + f.end + (f.travelAfter || 0)) });
    }
  }
  return out;
}

/**
 * A plan of a task or routine: its work gone (sourceNoLongerExecutable), or the block outside every interval its work may
 * take (outsideValidExecutionWindow); a task its plans already cover keeps its deadline.
 */
function sourceHealth(ctx, block) {
  const { plan } = block;
  const kind = plan.task != null ? 'task' : itemOf(ctx.data, plan.item)?.kind;
  if (kind !== 'task' && kind !== 'routine') return [];
  const ref = plan.task ?? plan.item;
  const commitment = commitmentOf(ctx, plan);
  const outside = (item) => reason('outsideWindow', REQUIRED, '06', [block.id, item, commitment], { block: block.id });
  const items = ctx.items.filter((i) => (kind === 'task' ? i.task === ref : i.routine === ref));
  if (!items.length) {
    if (!(kind === 'task' ? ctx.levels.tasks.has(ref) : ctx.routines.has(ref))) {
      return [reason('lostSource', REQUIRED, '09', [block.id, commitment], { block: block.id })];
    }
    return kind === 'task' && !allows(block.constraint, block.whole) ? [outside(ref)] : [];
  }
  return items.some((i) => validIntervals(i, ctx.horizon).some((v) => contains(v, block.whole))) ? [] : [outside(items[0].id)];
}

/** RoutinePeriodTargetEvidence: a routine this week's value sets below what is done and still planned. */
function periodSurplus(ctx) {
  return [...ctx.commitments.values()]
    .filter((c) => c.kind === 'routine' && c.intentSource === 'thisWeek' && c.target?.unit === 'occurrences'
      && c.coverage.scheduled > Math.max(0, c.target.desired - c.coverage.realized))
    .map((c) => reason('surplus', SUGGESTED, '00a', [c.ref, c.target.desired, c.coverage.realized, c.coverage.scheduled], { routine: c.ref }));
}

/** A 반드시 or 최소 goal whose demand or target is unknown. */
function evidenceGaps(pressure) {
  return ['requiredOnly', 'committedMinimums'].flatMap((scope) => {
    const p = pressure.profiles[scope];
    if (!p.incomplete) return [];
    return (p.unknown.length ? p.unknown : [null]).map((c) => reason('incomplete', REQUIRED, '12', [c], { commitment: c }));
  });
}

/** Each 최소 the plans and records still leave short. */
function minimumGaps(ctx, pressure) {
  return [...ctx.commitments.values()]
    .filter((c) => c.strength === 'intended' && c.target?.minimum != null && deficitOf(c, 'minimum') > 0)
    .map((c) => minimumLost(c.id, recovery(pressure.profiles.committedMinimums)));
}

/**
 * Each stored plan that ended since the start of today, read by its record and the goal it serves. context.js also reads
 * the 보통 주 of a week not stored yet, but such a plan is no block a result could be recorded for.
 */
function observations(ctx, pressure) {
  const { requiredOnly, committedMinimums } = pressure.profiles;
  const stored = new Set((ctx.data.weeks ?? []).map((w) => w.week));
  const ended = ctx.plans.filter((p) => stored.has(p.week) && p.interval.end > ctx.horizon.start && p.interval.end <= ctx.now);
  return ended.flatMap(({ plan }) => {
    const block = plan.id;
    const status = ctx.records.find((r) => r.id === recordId({ kind: 'block', id: block }))?.status;
    const c = ctx.commitments.get(commitmentOf(ctx, plan));
    const short = c?.target?.minimum != null && deficitOf(c, 'minimum') > 0;
    if (!status) {
      // Without a record, the result is asked only for a 반드시 or 최소 goal that depends on it.
      const asks = c && ((c.strength === 'required' && requiredOnly.level !== 'normal') || short);
      return asks ? [reason('confirm', REQUIRED, '10', [block, c.id], { block, commitment: c.id })] : [];
    }
    if (status === 'done' || !c) return [observed(block)];
    if (c.strength === 'required') {
      const lost = requiredOnly.level === 'infeasible';
      return [reason(lost ? 'requiredInfeasible' : 'requiredAtRisk', lost ? REQUIRED : SUGGESTED, lost ? '04' : '03', [c.id, block], { commitment: c.id })];
    }
    if (short) return [minimumLost(c.id, recovery(committedMinimums))];
    return deficitOf(c, 'desired') > 0 ? [reason('desiredLost', SUGGESTED, '01', [c.id], { commitment: c.id })] : [observed(block)];
  });
}

// ---- the outcome (AdaptiveReplanner)

/**
 * The plan with no free time known: nothing can be added or moved, so only an answer the user has to give is an outcome.
 * iOS rests a plan for want of a place only with candidate time (ProposalCancellationEligibilityValidator); the engine
 * reads a block's routine only to rest it or to fit its day, and no day fits without free time, so blocks lose theirs.
 */
function explicitOutcome({ ctx, pressure }) {
  const resources = { ...ctx.resources, allocatable: [], baseAllocatable: [], blocks: ctx.resources.blocks.map((b) => ({ ...b, routine: null })) };
  const out = planFromContext({ ...ctx, resources, pressure });
  if (out.kind !== 'resolutions') return null;
  return { kind: 'resolutions', title: '지금은 계획을 만들지 못했어요', caption: '할 수 있는 일',
    options: resolutionRows(out.options, (o) => missingInformation(ctx, o)), retry: '계획 다시 세우기' };
}

/** weekly.js's own, which it does not export: the tasks a 필요한 정보 입력 is about. */
function missingInformation(ctx, option) {
  const tasks = ctx.items.filter((i) => !option.items || option.items.includes(i.id))
    .map((i) => ({ title: i.title, reason: ctx.estimates.get(i.id)?.minutes == null ? ctx.estimates.get(i.id)?.missing : null }))
    .filter((t) => MISSING_DEMAND[t.reason]);
  if (!tasks.length) return null;
  const next = tasks.every((t) => t.reason === 'noEstimate') ? '예상 시간을 넣으면 계획을 다시 세울 수 있어요.'
    : '반드시 지킬 할 일은 남은 시간을 알아야 계획할 수 있어요.';
  return [...tasks.map((t) => `${t.title} · ${MISSING_DEMAND[t.reason]}.`), next].join('\n');
}

const reviewsOf = (outcome) => (outcome.kind === 'review' ? [outcome.review] : outcome.kind === 'tradeoff' ? outcome.options : []);
const most = (reviews, key) => Math.max(0, ...reviews.map((r) => r.changes[key].length));

/** Proposals that add, move, and rest nothing (AdaptiveReplanner's zero delta). */
function unchanged(outcome) {
  const reviews = reviewsOf(outcome);
  return reviews.length > 0 && ['adds', 'moves', 'cancels'].every((key) => most(reviews, key) === 0);
}

// ---- the card (ExecutionFeedbackPresentationMapper)

function cardDetail(outcome) {
  if (outcome.kind === 'resolutions') return '지금 조건으로는 계획을 만들지 못했어요.';
  const [adds, moves, rests] = ['adds', 'moves', 'cancels'].map((key) => most(reviewsOf(outcome), key));
  return rests > 0 ? `새 일정 최대 ${adds}개, 이동 최대 ${moves}개, 쉬는 회차 최대 ${rests}개를 검토할 수 있어요.`
    : `새 일정 최대 ${adds}개와 이동 최대 ${moves}개를 검토할 수 있어요.`;
}

/** ExecutionClarificationSelector: a 반드시 goal's block first, then a 최소's, then the one that ended first. */
function clarification(ctx, asks) {
  const plans = new Map(ctx.plans.map((p) => [p.plan.id, p]));
  const safety = (r) => {
    const c = ctx.commitments.get(r.commitment);
    return c.strength === 'required' ? 0 : c.target?.minimum != null ? 1 : 2;
  };
  const [ask] = [...asks].sort((a, b) => safety(a) - safety(b)
    || plans.get(a.block).interval.end - plans.get(b.block).interval.end || cmp(a.block, b.block));
  return {
    kind: 'clarification', outcomeRequired: true, title: blockTitle(ctx, ask.block) ?? '예정했던 일정',
    detail: '남은 계획을 살펴보는 데 필요해요.', target: { plan: ask.block, week: plans.get(ask.block).week, revision: revisionOf(ctx.data) },
  };
}

/** A block's name: its routine's, task's, or project's, or its 일정's. */
function blockTitle(ctx, id) {
  const plan = ctx.plans.find((p) => p.plan.id === id)?.plan;
  return (plan ? itemOf(ctx.data, plan.task ?? plan.item)?.item.title : ctx.data.events.find((e) => e.id === id)?.title) || null;
}

/** One line per reason, each once; an overlap of two blocks is shown by the review's rows (isShownByRows). */
function triggerReasons({ ctx, reasons }) {
  const lead = (name) => (name ? `${name} ` : '');
  const goal = (id) => lead(ctx.commitments.get(id)?.title);
  const block = (id) => lead(blockTitle(ctx, id));
  const label = (pattern) => (ctx.data.life ?? []).find((f) => f.id === pattern)?.title;
  const line = (r) => {
    switch (r.kind) {
      case 'surplus': return `${lead(ctx.routines.get(r.routine)?.title)}일정이 목표보다 많아요.`;
      case 'desiredLost': case 'requiredAtRisk': return `${goal(r.commitment)}기록이 계획보다 적어요.`;
      case 'minimumLost': return `${goal(r.commitment)}일정이 이번 주 최소보다 적어요.`;
      case 'requiredInfeasible': return `지금 일정으로는 ${goal(r.commitment)}시간을 다 넣기 어려워요.`;
      case 'conflict': {
        // Either block may come first, so the line names them as a pair.
        const names = [blockTitle(ctx, r.block), blockTitle(ctx, r.other)].filter(Boolean);
        return names.length === 2 ? `${names[0]} 일정과 ${names[1]} 일정이 겹쳐요.` : `${lead(names[0])}일정이 다른 일정과 겹쳐요.`;
      }
      case 'recurring': return `${block(r.block)}일정이 ${label(r.pattern) ? `${label(r.pattern)} 시간과` : '보호 일정과'} 겹쳐요.`;
      case 'outsideWindow': return `${block(r.block)}일정이 할 수 있는 기간을 벗어났어요.`;
      case 'lostSource': return `${block(r.block)}일정을 더 할 수 없어요.`;
      case 'confirm': return `${block(r.block)}결과를 기록해야 계획을 세울 수 있어요.`;
      case 'incomplete': return `${goal(r.commitment)}계획에 필요한 정보가 부족해요.`;
      default: return null;
    }
  };
  const seen = new Set();
  return reasons.flatMap((r) => {
    const text = line(r);
    if (!text || seen.has(text)) return [];
    seen.add(text);
    return [{ text, shownByRows: r.kind === 'conflict' }];
  });
}
