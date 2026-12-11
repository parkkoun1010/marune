// 계획 세우기 (P23–P28, P14, T71, and 주의 of the Plan tab): the iOS PlanningCommandCoordinator's weekly plan, its
// tradeoff question and its apply, in the words of PlanningCommandPresentationMapper, over the engine in core/planning.
// planWeek, weekAttention, and proposalRows write nothing; applyWeek returns a patch for store.write.
//
// planWeek({ data, now: Date, values? }) plans from the start of today to next Monday (PlanningWeek.horizon)
//   values  이번 주 values of the Plan list, as context.js takes them; the caller keeps them
// → { kind: 'review', review }
//   | { kind: 'tradeoff', title, caption, question, options, choose }   options are reviews, each with `values`: plan
//       again with them once it is picked (chooseTradeoff, its first goal at 집중), or null when it gives no goal time
//   | { kind: 'resolutions', title, caption, options, retry }   options [{ id, title, detail, action }]; action is the
//       screen that can change the outcome: 'weeklyDirection' (the Plan list) | 'calendar' | 'projectList' |
//       'routineList' | 'lifeArea' | 'explanationOnly' (nothing to press)
//   review { id, revision, week, title, summary, changesSchedule, reasons, tradeoffs, leftOut, rows, overlayMessage, changes }
//     reasons, tradeoffs  the lines under 제안한 이유 and 아직 남는 점; leftOut, the first of the tradeoffs, is all a card
//                         that changes the schedule keeps
//     rows       계획 제안 (ProposalRow): [{ id, kind, title, word, time | from and to, label }]; word '쉼' marks a plan
//                left to rest, label is what VoiceOver reads
//     overlayMessage  the Plan tab's line while the proposal waits, or null
//     changes { adds [{ date, week, day, start, end, item, task, title }], moves [{ plan, week, title, from, to }]
//               (from and to as { date, week, day, start, end }), cancels [{ plan, week, title, date, day, start, end }] }
// applyWeek(data, review, now) → { kind: 'applied', patch, title, close }
//   | { kind: 'stale', title, caption, message, button } | { kind: 'failed', title, message, retry }
// weekAttention({ data, now, values? }) → [{ id, title, detail }], 주의가 필요한 것
// proposalRows(overlay) → [{ item, movedFrom? }], ProposalRow.rows over { id, title, kind, interval, block, blocksPlanning }
//
// Web differences: a picked plan's goal is not stored here; its `values` go back to the caller, who keeps them as this
// week's and plans again, where iOS stores a 집중 override itself. A plan left to rest is written 'removed' (taken back
// by a proposal), where iOS writes cancelled. A proposal of last week is stale once the week turns.

import { buildContext, axisOf, BOUNDARY_RANK } from './context.js';
import { planFromContext } from './propose.js';
import { revisionOf } from './request.js';
import { iv, overlaps } from './geometry.js';
import { REASONS, TRADEOFFS, OVERLAY, MISSING_DEMAND, durationText, amountText, dateText, rowTimeText, moveTimeTexts,
  resolutionRows } from './words.js';
import { stampWeek } from '../week.js';
import { itemOf, newId } from '../model.js';
import { DAY, dateKey } from '../time.js';

const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

const STALE = {
  proposal: { caption: '이전 제안은 적용할 수 없어요.', message: '검토하는 동안 일정이 바뀌었어요. 계획을 다시 세워 주세요.' },
  newWeek: { caption: '새 주가 시작됐어요.', message: '이번 주 목록을 다시 확인해 주세요.' },
};
const stale = (reason) => ({ kind: 'stale', title: '계획 상태가 바뀌었어요', ...STALE[reason], button: '계획 다시 세우기' });

/** The rest of this week, from the start of today (PlanningWeek.horizon). */
function weekContext(data, now, values) {
  return buildContext({ data, now, horizon: { start: axisOf(now).ofKey(dateKey(now)), end: 7 * DAY }, values });
}

export function planWeek({ data, now, values = {} }) {
  const ctx = weekContext(data, now, values);
  const out = planFromContext(ctx);
  if (out.kind === 'resolutions') {
    return { kind: 'resolutions', title: '지금은 계획을 만들지 못했어요', caption: '할 수 있는 일',
      options: resolutionRows(out.options, (o) => missingInformation(ctx, o)), retry: '계획 다시 세우기' };
  }
  const revision = revisionOf(data);
  if (out.primary) return { kind: 'review', review: reviewOf(ctx, out.primary, 0, revision) };
  const named = new Set(out.alternatives.flatMap((p) => p.tradeoffs.flatMap((t) => t.commitments)));
  return {
    kind: 'tradeoff', title: '어느 목표를 더 지킬까요?', caption: '계획 비교',
    question: named.size > 1 ? '이번 주에 더 지키고 싶은 목표를 골라 주세요. 고르면 계획을 다시 세워요.'
      : '두 계획의 차이를 보고, 다시 세울 계획을 골라 주세요.',
    options: out.alternatives.map((p, i) => ({ ...reviewOf(ctx, p, i, revision), values: chosen(ctx, values, p) })),
    choose: '이 계획으로 다시 세우기',
  };
}

/** chooseTradeoff: the first goal the picked plan gives time to, by id, at 집중 this week with its strength kept. */
function chosen(ctx, values, proposal) {
  const id = proposal.plan.grants.map((g) => g.commitment).sort()[0];
  if (!id) return null;
  const c = ctx.commitments.get(id);
  // 여유 at 집중 has no level of its own and plans as 여유 does, in iOS too.
  const level = c.strength === 'required' ? 'required' : c.strength === 'optional' ? 'optional' : 'focus';
  const group = { routine: 'routines', project: 'projects', workItem: 'tasks' }[c.kind];
  return { ...values, [group]: { ...values[group], [c.ref]: { ...values[group]?.[c.ref], level } } };
}

// ---- a proposal in words (PlanningCommandPresentationMapper.proposal)

function reviewOf(ctx, proposal, index, revision) {
  const { axis, data, horizon } = ctx;
  const planTitle = (plan) => itemOf(data, plan.task ?? plan.item)?.item.title ?? '기존 계획';
  const items = new Map(ctx.items.map((i) => [i.id, i]));
  const entry = (id, title, interval, kind, block) => ({ id, title, interval, kind, block, blocksPlanning: true });
  const actual = [
    ...data.events.map((e) => entry(`actual:${e.id}`, e.title, iv(axis.ofStamp(e.start), axis.ofStamp(e.end)), 'actual', e.id)),
    ...ctx.plans.map((p) => entry(`actual:${p.plan.id}`, planTitle(p.plan), p.interval, 'actual', p.plan.id)),
  ].filter((e) => overlaps(e.interval, horizon));
  const added = proposal.candidates.map((c) => entry(`added:${c.item}:${c.interval.start}`, items.get(c.item).title, c.interval,
    'draftAdded', null));
  const moved = proposal.changes.flatMap((c) => [entry(`moved-from:${c.block}`, planTitle(c.plan), c.before, 'draftMovedFrom', c.block),
    entry(`moved-to:${c.block}`, planTitle(c.plan), c.after, 'draftMovedTo', c.block)]);
  const cancelled = proposal.cancellations.map((c) => entry(`cancelled:${c.block}`, planTitle(c.plan), c.before, 'draftCancelled', c.block));
  const overlay = [...actual, ...moved, ...cancelled, ...added]
    .sort((a, b) => a.interval.start - b.interval.start || cmp(a.kind, b.kind) || cmp(a.id, b.id));

  const amounts = leftOutAmounts(proposal);
  const leftOut = [...amountTexts(ctx, amounts).map((t) => `${t} 못 넣음`),
    ...tasksWithoutDemand(ctx).map((t) => `${t.title} 못 넣음 · ${MISSING_DEMAND[t.reason]}.`)];
  // A named amount says more than the generic line it would repeat, and the line about moves would be false for a
  // proposal that only rests plans.
  const others = proposal.tradeoffs.filter((t) => (t.kind !== 'leavesDesiredUnmet' || !t.commitments.every((id) => amounts.has(id)))
    && (t.kind !== 'usesSystemMovableBlock' || proposal.changes.length > 0));
  const changesSchedule = added.length > 0 || proposal.changes.length > 0 || cancelled.length > 0;
  const moves = proposal.changes.length;
  const summary = !changesSchedule ? '지금은 더 넣거나 옮길 일정이 없어요.'
    : !cancelled.length ? `새 계획 ${added.length}개와 이동 ${moves}개를 검토해 주세요.`
      : `새 계획 ${added.length}개, 이동 ${moves}개, 쉬는 회차 ${cancelled.length}개를 검토해 주세요.`;
  const waiting = added.length + moves;
  const place = (interval) => axis.placeOf(interval);
  return {
    id: proposal.id, revision, week: axis.anchor,
    title: changesSchedule ? (index === 0 ? '계획 제안' : `계획 ${index + 1}`) : '바꿀 일정 없음',
    summary, changesSchedule,
    reasons: proposal.reasons.map((r) => REASONS[r]),
    tradeoffs: [...leftOut, ...others.map((t) => TRADEOFFS[t.kind])],
    leftOut,
    rows: proposalRows(overlay).map((row) => rowOf(ctx, row)),
    overlayMessage: waiting > 0 ? `제안 ${waiting}개는 아직 적용되지 않았어요. 변경 내용을 먼저 확인해 주세요.` : null,
    changes: {
      adds: proposal.candidates.map((c) => {
        const item = items.get(c.item);
        const task = item.kind === 'routine' ? null : item.task;
        return { ...place(c.interval), item: task ?? item.routine, task, title: item.title };
      }),
      moves: proposal.changes.map((c) => ({ plan: c.block, week: c.week, title: planTitle(c.plan), from: place(c.before), to: place(c.after) })),
      cancels: proposal.cancellations.map((c) => ({ plan: c.block, title: planTitle(c.plan), ...place(c.before), week: c.week })),
    },
  };
}

function rowOf(ctx, { item, movedFrom }) {
  const base = { id: item.id, kind: item.kind, title: item.title, word: item.kind === 'draftCancelled' ? '쉼' : null };
  if (movedFrom) {
    const t = moveTimeTexts(ctx.axis.dateAt(movedFrom.start), ctx.axis.dateAt(item.interval.start));
    return { ...base, from: t.from, to: t.to, label: `${item.title}, 이동 전 ${t.from}, 이동 후 ${t.to}` };
  }
  const time = rowTimeText(ctx.axis.dateAt(item.interval.start), ctx.axis.dateAt(item.interval.end));
  return { ...base, time, label: `${item.title}, ${time}, ${OVERLAY[item.kind]}` };
}

/**
 * The changes in the overlay's order. A move or a plan left to rest comes after what holds its time and overlapped the
 * place it leaves, each of those once, where it first comes up. The rest of the schedule is no row.
 */
export function proposalRows(overlay) {
  const changed = new Set(overlay.filter((i) => i.kind !== 'actual' && i.block != null).map((i) => i.block));
  const staying = overlay.filter((i) => i.kind === 'actual' && i.blocksPlanning && !(i.block != null && changed.has(i.block)));
  const origins = new Map(overlay.filter((i) => i.kind === 'draftMovedFrom' && i.block != null).map((i) => [i.block, i.interval]));
  const shown = new Set();
  const overlapping = (place) => {
    if (!place) return [];
    const found = staying.filter((s) => !shown.has(s.id) && overlaps(s.interval, place));
    for (const s of found) shown.add(s.id);
    return found.map((s) => ({ item: s }));
  };
  return overlay.flatMap((item) => {
    if (item.kind === 'draftAdded') return [{ item }];
    if (item.kind === 'draftCancelled') return [...overlapping(item.interval), { item }];
    if (item.kind !== 'draftMovedTo') return [];
    const from = origins.get(item.block);
    return [...overlapping(from), { item, movedFrom: from }];
  });
}

/** The largest deficit per goal (a 희망 deficit already holds what the minimum lacks), plus each occurrence left to rest. */
function leftOutAmounts(proposal) {
  const amounts = new Map();
  for (const d of proposal.plan.deficits) {
    const current = amounts.get(d.commitment);
    if (!current || (current.unit === d.amount.unit && current.value < d.amount.value)) amounts.set(d.commitment, d.amount);
  }
  for (const c of proposal.cancellations) {
    const id = `routine:${c.routine}`, current = amounts.get(id);
    if (!current) amounts.set(id, { unit: 'occurrences', value: 1 });
    else if (current.unit === 'occurrences') amounts.set(id, { unit: 'occurrences', value: current.value + 1 });
  }
  return amounts;
}

/** '헬스 3회' for each amount, routines first in the order of the user's list, then by title. */
function amountTexts(ctx, amounts) {
  const orderOf = (c) => (c.kind === 'routine' ? ctx.routineOrder.get(c.ref) : Infinity);
  return [...ctx.commitments.values()].filter((c) => amounts.has(c.id))
    .sort((a, b) => orderOf(a) - orderOf(b) || cmp(a.title, b.title))
    .map((c) => `${c.title} ${amountText(amounts.get(c.id))}`);
}

/** The plan's tasks with no demand and why, or only those of `among`; planning leaves them out, and only 반드시 stops it. */
function tasksWithoutDemand(ctx, among = null) {
  return ctx.items.filter((i) => !among || among.includes(i.id))
    .map((i) => ({ title: i.title, reason: ctx.estimates.get(i.id)?.minutes == null ? ctx.estimates.get(i.id)?.missing : null }))
    .filter((t) => MISSING_DEMAND[t.reason]);
}

/** The tasks a 반드시 goal cannot plan without, each with why, and what changes it. */
function missingInformation(ctx, option) {
  const tasks = tasksWithoutDemand(ctx, option.items);
  if (!tasks.length) return null;
  const next = tasks.every((t) => t.reason === 'noEstimate') ? '예상 시간을 넣으면 계획을 다시 세울 수 있어요.'
    : '반드시 지킬 할 일은 남은 시간을 알아야 계획할 수 있어요.';
  return [...tasks.map((t) => `${t.title} · ${MISSING_DEMAND[t.reason]}.`), next].join('\n');
}

// ---- 이대로 적용 (Phase6PlanningApplyService)

/**
 * The proposal's changes as plans of their weeks, stamping a week first as the app would: new plans are the engine's
 * (source 'balance', not pinned), a move keeps its plan and source, and a plan left to rest is taken back ('removed').
 */
export function applyWeek(data, review, now) {
  const axis = axisOf(now);
  if (axis.anchor !== review.week) return stale('newWeek');
  if (revisionOf(data) !== review.revision) return stale('proposal');
  const { adds, moves, cancels } = review.changes;
  // A plan that has begun is no longer one the engine may move or rest.
  const t = axis.ofDate(now);
  if ([...moves.map((m) => m.from), ...cancels].some((p) => axis.ofKey(p.date) + p.start < t)) {
    return { kind: 'failed', title: '계획을 계속하지 못했어요', message: '제안이 현재 일정과 맞지 않아요. 계획을 다시 세워 주세요.', retry: '다시 시도' };
  }
  const docs = new Map();
  const docOf = (week) => docs.get(week) ?? data.weeks.find((w) => w.week === week) ?? stampWeek(data, week, now.toISOString());
  const edit = (week, id, patch) => {
    const doc = docOf(week);
    docs.set(week, { ...doc, plans: doc.plans.map((p) => (p.id === id ? { ...p, ...patch } : p)) });
  };
  for (const m of moves) edit(m.week, m.plan, { day: m.to.day, start: m.to.start, end: m.to.end });
  for (const c of cancels) edit(c.week, c.plan, { state: 'removed' });
  for (const a of adds) {
    const doc = docOf(a.week);
    docs.set(a.week, { ...doc, plans: [...doc.plans, { id: `${a.week}:${newId('b')}`, item: a.item, day: a.day, start: a.start,
      end: a.end, source: 'balance', slot: null, task: a.task, state: 'planned', by: null, pinned: false }] });
  }
  return { kind: 'applied', patch: { put: { weeks: [...docs.values()] } }, title: '적용 완료', close: '닫기' };
}

// ---- 주의가 필요한 것 (PlanningCommandPresentationMapper.attention, TemporalPressureEvaluator.bottleneckOrder)

const SCOPE_RANK = { requiredOnly: 0, committedMinimums: 1, desiredPlan: 2 };
function idsOrder(a, b) {
  for (let i = 0; i < Math.min(a.length, b.length); i++) if (a[i] !== b[i]) return cmp(a[i], b[i]);
  return a.length - b.length;
}
const bottleneckOrder = (a, b) => SCOPE_RANK[a.scope] - SCOPE_RANK[b.scope] || a.boundary - b.boundary
  || BOUNDARY_RANK[a.kind] - BOUNDARY_RANK[b.kind] || idsOrder(a.items, b.items);

export function weekAttention({ data, now, values = {} }) {
  const ctx = weekContext(data, now, values);
  const { bottlenecks, profiles } = ctx.pressure;
  const seen = new Set();
  const unique = bottlenecks.filter((b) => {
    const key = JSON.stringify([b.scope, b.boundary, b.kind, b.slack, b.items]);
    return !seen.has(key) && seen.add(key);
  });
  const out = unique.sort(bottleneckOrder).slice(0, 3).map((b, i) => ({ id: `pressure:${i}:${b.boundary}`,
    title: b.slack < 0 ? '시간 부족' : '여유가 적은 기한', detail: `${dateText(ctx.axis.dateAt(b.boundary))}까지 ${durationText(b.slack)}` }));
  // A desired target is never below its minimum and every scope holds 반드시 work, so 희망 holds the whole amount.
  const shortfalls = profiles.desiredPlan.shortfalls;
  if (shortfalls.length) {
    const names = amountTexts(ctx, new Map(shortfalls.map((s) => [s.commitment, { unit: 'occurrences', value: s.occurrences }])));
    out.push({ id: 'routine-day-shortfall', title: '이번 주에 넣을 날이 모자라요',
      detail: `${names.join(', ')}는 넣을 날이 없어요. 루틴은 하루에 한 번, 한 회 시간 그대로만 잡을 수 있어요.` });
  }
  if (Object.values(profiles).some((p) => p.incomplete)) {
    out.push({ id: 'incomplete-evidence', title: '필요한 정보가 부족해요', detail: '예상 시간 같은 정보가 없는 항목이 있어요.' });
  }
  return out;
}
