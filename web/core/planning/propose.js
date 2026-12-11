// What the iOS planning pipeline does after allocation and placement (PlanningOrchestrator.plan(built:),
// PlanningFromContextPipeline.swift, ProposalSimulator.swift, PlanningProposalBuilder.swift, ProposalRanker.swift,
// PlacementResolutionMapper.swift): every placement becomes a proposal with its reasons and tradeoffs, proposals are
// ranked, and what cannot be placed becomes options for the user. For 시간 잡기 it also decides between a proposal,
// a choice between goals, a shortage, and no time to add (requestOutcome). Pure: it writes nothing.
//
// Input   planFromContext(ctx), a context from context.js; a 시간 잡기 context carries ctx.request.
// Output  { kind: 'proposals', primary, alternatives, ambiguity, failures }   primary is null when the user must pick
//         | { kind: 'resolutions', options } | { kind: 'noAdditionalTime' }
//   proposal  { id, planKey, plan, candidates, changes, cancellations, quality, projected, tradeoffs, reasons }
//             candidates, changes and cancellations as in place.js drafts; projected { commitments, pressure,
//             alignment } after the proposal, null for 시간 잡기, which keeps only the requested blocks;
//             tradeoffs [{ kind, commitments, items }] and reasons are ProposalTradeoffKind and PlanningReason names.
//   option    { id, kind, commitments, items, failures?, impacts?, routines?, projects? } (ResolutionOptionKind
//             names); impacts [{ commitment, minutes }] is what a 시간 잡기 choice leaves a competing goal short of.
//
// Web differences: ids are short digests of readable keys instead of SHA-256, so equal proposals may tie-break in
// another order; ProposalValidator is not run, since place.js makes only drafts that keep its rules.

import { allocate, requestProbes, signature, uniquePlans, isDesiredTier, TIERS } from './allocate.js';
import { placePlan, placeInFreeTime, validIntervals, draftKey } from './place.js';
import { evaluatePressure, deficitOf, planningOrder, byId } from './context.js';
import { same, contains, lengthOf, subtract, totalMinutes } from './geometry.js';

const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const num = (a, b) => a - b;
const sorted = (list) => [...new Set(list)].sort();
const sum = (list, f) => list.reduce((n, x) => n + f(x), 0);
const sameList = (a, b) => a.length === b.length && a.every((v, i) => v === b[i]);
function lexical(a, b, order) {
  for (let i = 0; i < Math.min(a.length, b.length); i++) { const c = order(a[i], b[i]); if (c) return c; }
  return a.length - b.length;
}

/** A short stable id of joined parts. */
export function digest(parts) {
  const text = parts.join('\u001f');
  let a = 0x811c9dc5, b = 0x9747b28c;
  for (let i = 0; i < text.length; i++) {
    a = Math.imul(a ^ text.charCodeAt(i), 0x01000193);
    b = Math.imul(b ^ text.charCodeAt(i), 0x5bd1e995);
    b ^= b >>> 15;
  }
  return (a >>> 0).toString(16).padStart(8, '0') + (b >>> 0).toString(16).padStart(8, '0');
}

/** The tier a commitment's 희망 amount sits at. */
export function desiredTier(c) {
  if (!c) return null;
  if (c.strength === 'required') return 'required';
  if (c.strength === 'optional') return 'optional';
  return c.role === 'focus' ? 'focusDesired' : c.role === 'maintain' ? 'maintainDesired' : 'requestedDesired';
}

// ---- options for what could not be placed (PlacementResolutionMapper)

const ITEM_FAILURES = new Set(['noEligibleWindow', 'noValidWindow', 'dependencyCannotBeSatisfied', 'atomicWorkCannotFit',
  'allocationAmountCannotBeFullyPlaced', 'workItemRequestContractViolation', 'insufficientContiguousTime']);
const OPTION_OF = { protectedTimeRequired: 'allowProtectedTime', userAdjustableConstraintMustMove: 'moveUserAdjustableConstraint',
  missingDemand: 'provideMissingInformation', searchLimitReached: 'searchLimitReached' };

export function failureKey(f) {
  if (f.kind === 'insufficientTime') return `insufficientTime:${f.required}:${f.available}`;
  if (f.kind === 'protectedTimeRequired' || f.kind === 'searchLimitReached') return `${f.kind}:${f.minutes}`;
  if (f.items) return `${f.kind}:${[...f.items].sort().join(',')}`;
  return f.item ? `${f.kind}:${f.item}` : f.kind;
}

const uniqueFailures = (list) => { const map = new Map(list.map((f) => [failureKey(f), f])); return [...map.keys()].sort().map((k) => map.get(k)); };
const itemsOfFailure = (f) => (ITEM_FAILURES.has(f.kind) ? [f.item] : f.kind === 'missingDemand' ? f.items : []);

function placementOption(kind, failures, commitments, items) {
  return { id: digest(['phase6g-placement-resolution-v1', kind, ...failures.map(failureKey).sort(), ...commitments, ...items]),
    kind, commitments, items, failures };
}

/** One option per kind of answer, in kind order; each names every goal of the plans. */
export function mapResolutions(failures, plans) {
  const canonical = uniqueFailures(failures);
  const commitments = sorted(plans.flatMap((p) => [...p.grants, ...p.deficits].map((x) => x.commitment)));
  if (!canonical.length) return [placementOption('resolvePlacementConflict', [{ kind: 'incompleteEvidence' }], commitments, [])];
  const grouped = new Map();
  for (const f of canonical) {
    const kind = OPTION_OF[f.kind] ?? 'resolvePlacementConflict';
    if (!grouped.has(kind)) grouped.set(kind, []);
    grouped.get(kind).push(f);
  }
  return [...grouped.keys()].sort().map((kind) => placementOption(kind, grouped.get(kind), commitments,
    sorted(grouped.get(kind).flatMap(itemsOfFailure))));
}

// ---- a draft as a proposal (ProposalSimulator, PlanningProposalBuilder)

/** The goals, remaining work, and free time after a draft, and the pressure they leave. */
function simulate(ctx, draft) {
  const added = new Map(), cancelled = new Map();
  for (const g of draft.plan.grants) added.set(g.commitment, (added.get(g.commitment) ?? 0) + g.amount.value);
  for (const c of draft.cancellations) cancelled.set(`routine:${c.routine}`, (cancelled.get(`routine:${c.routine}`) ?? 0) + 1);
  const commitments = new Map([...ctx.commitments.values()].sort(byId).map((c) => [c.id, !c.target ? c
    : { ...c, coverage: { ...c.coverage, scheduled: c.coverage.scheduled - (cancelled.get(c.id) ?? 0) + (added.get(c.id) ?? 0) } }]));
  const placed = new Map();
  for (const c of draft.candidates) placed.set(c.item, (placed.get(c.item) ?? 0) + lengthOf(c.interval));
  const items = [], estimates = new Map();
  for (const item of ctx.items) {
    const e = ctx.estimates.get(item.id);
    if (e?.minutes != null) {
      const remaining = Math.max(0, e.minutes - (placed.get(item.id) ?? 0));
      if (remaining === 0 && placed.has(item.id)) continue;
      estimates.set(item.id, { ...e, minutes: remaining });
    } else if (e) estimates.set(item.id, e);
    items.push(item);
  }
  const moved = new Map(draft.changes.map((c) => [c.block, c.after]));
  const dropped = new Set(draft.cancellations.map((c) => c.block));
  const blocks = ctx.resources.blocks.filter((b) => !dropped.has(b.id)).map((b) => moved.get(b.id) ?? b.interval);
  // Without a cancellation the free time is the context's, so a moved plan's old place stays taken, as in iOS.
  const base = dropped.size ? subtract(blocks, ctx.resources.baseAllocatable, ctx.horizon) : ctx.resources.allocatable;
  const allocatable = subtract([...blocks, ...draft.candidates.map((c) => c.interval)], base, ctx.horizon);
  return {
    commitments,
    pressure: evaluatePressure(ctx, { commitments, items, estimates, allocatable }),
    alignment: [...commitments.values()].map((c) => ({ commitment: c.id, minimum: deficitOf(c, 'minimum'), desired: deficitOf(c, 'desired') })),
  };
}

const tradeoffOrder = (a, b) => cmp(a.kind, b.kind) || lexical(a.commitments, b.commitments, cmp) || lexical(a.items, b.items, cmp);

function build(draft, projected) {
  const disrupts = draft.changes.length > 0 || draft.cancellations.length > 0;
  const reasons = sorted([...draft.plan.grants.flatMap((g) => g.reasons), ...draft.candidates.flatMap((c) => c.reasons),
    ...(disrupts ? ['reducesScheduleDisruption'] : [])]);
  const tradeoffs = [];
  const add = (kind, commitments = [], items = []) => tradeoffs.push({ kind, commitments: sorted(commitments), items: sorted(items) });
  const unmet = projected.alignment.filter((a) => a.desired > 0).map((a) => a.commitment);
  if (unmet.length) add('leavesDesiredUnmet', unmet);
  if (disrupts) add('usesSystemMovableBlock');
  const all = draft.candidates.map((c) => c.item);
  const scarce = draft.candidates.filter((c) => c.reasons.includes('usesScarceExecutionWindow')).map((c) => c.item);
  if (draft.quality.alternatives === 0 && scarce.length) add('lowManeuverability', [], all);
  if (draft.quality.tight > 0) add('tightReserve', [], all);
  if (scarce.length) add('requiresEarlyCriticalWork', [], scarce);
  const low = draft.candidates.filter((c) => c.reasons.includes('compensatesForLowEstimateConfidence')).map((c) => c.item);
  if (low.length) add('lowEstimateConfidence', [], low);
  return { id: digest(['proposal', draft.planKey, draftKey(draft)]), planKey: draft.planKey, plan: draft.plan,
    candidates: draft.candidates, changes: draft.changes, cancellations: draft.cancellations, quality: draft.quality, projected,
    tradeoffs: tradeoffs.sort(tradeoffOrder), reasons };
}

// ---- ranking (ProposalRanker, ReplanStabilityCost)

const COST_RANK = { low: 0, medium: 1, high: 2 };

/** Fewer and smaller moves first, then earlier starts, then content. */
function stabilityOf(p) {
  const moved = p.changes.filter((c) => !same(c.before, c.after));
  const byBefore = [...p.changes].sort((a, b) => a.before.start - b.before.start || a.before.end - b.before.end || cmp(a.block, b.block));
  const afterIndex = new Map([...p.changes].sort((a, b) => a.after.start - b.after.start || a.after.end - b.after.end
    || cmp(a.block, b.block)).map((c, i) => [c.block, i]));
  let inversions = 0;
  byBefore.forEach((l, i) => { for (const r of byBefore.slice(i + 1)) if (afterIndex.get(l.block) > afterIndex.get(r.block)) inversions++; });
  return {
    cost: [moved.length, sum(moved, (c) => Math.abs(c.after.start - c.before.start)), inversions],
    starts: [...p.changes.map((c) => c.after.start).sort(num), ...p.candidates.map((c) => c.interval.start).sort(num)],
    content: [p.planKey, draftKey(p)],
  };
}

const QUALITY = [['critical', false], ['alternatives', true], ['lowTight', false], ['tight', false], ['changeCount', false]];

/** Same plan, at least as good on every placement fact and better on one. */
function betterPlaced(a, b) {
  if (a.planKey !== b.planKey) return false;
  const pairs = [...QUALITY.map(([k, higher]) => [a.quality[k], b.quality[k], higher]),
    ...['high', 'medium', 'low'].map((k) => [a.quality.costs[k], b.quality.costs[k], false])];
  let left = false, right = false;
  for (const [l, r, higher] of pairs) {
    if (l === r) continue;
    if (higher ? l > r : l < r) left = true; else right = true;
  }
  return left && !right;
}

/** One primary only when one plan has one best placement; otherwise the alternatives and why the user must pick. */
export function rank(proposals) {
  if (!proposals.length) return null;
  const cache = new Map();
  const stability = (p) => { if (!cache.has(p)) cache.set(p, stabilityOf(p)); return cache.get(p); };
  const order = (a, b) => {
    const x = stability(a), y = stability(b);
    return lexical(x.cost, y.cost, num) || lexical(x.starts, y.starts, num) || lexical(x.content, y.content, cmp) || cmp(a.id, b.id);
  };
  const canonical = new Map();
  for (const p of [...proposals].sort(order)) {
    const key = JSON.stringify([p.planKey, p.projected && [p.projected.pressure, p.projected.alignment], p.quality, p.tradeoffs,
      p.changes.map((c) => c.cost).sort((a, b) => COST_RANK[a] - COST_RANK[b])]);
    if (!canonical.has(key)) canonical.set(key, p);
  }
  const groups = new Map();
  for (const p of canonical.values()) { if (!groups.has(p.planKey)) groups.set(p.planKey, []); groups.get(p.planKey).push(p); }
  const survivors = [];
  let placementAmbiguous = false;
  for (const key of [...groups.keys()].sort()) {
    const list = groups.get(key);
    const best = list.filter((c) => !list.some((o) => o !== c && betterPlaced(o, c)));
    survivors.push(...best);
    if (best.length > 1) placementAmbiguous = true;
  }
  survivors.sort(order);
  if (groups.size > 1) return { primary: null, alternatives: survivors, ambiguity: 'allocationPreferenceRequired' };
  if (survivors.length === 1) return { primary: survivors[0], alternatives: [], ambiguity: null };
  return { primary: null, alternatives: survivors,
    ambiguity: placementAmbiguous ? 'placementPreferenceRequired' : 'multipleEquivalentSafePlans' };
}

function rankedOutcome(proposals, failures, plans) {
  const ranked = rank(proposals);
  if (!ranked) return { kind: 'resolutions', options: mapResolutions(failures.length ? failures : [{ kind: 'incompleteEvidence' }], plans) };
  return { kind: 'proposals', ...ranked, failures };
}

// ---- the pipeline

export function planFromContext(ctx) {
  if (!ctx.lifeArea.empty) {
    return { kind: 'resolutions', options: [{ id: 'provide-life-area', kind: 'provideLifeArea', commitments: [],
      items: ctx.lifeArea.items, projects: ctx.lifeArea.projects, routines: ctx.lifeArea.routines }] };
  }
  if (ctx.request?.mode === 'allocation' && ctx.request.planning === 0) return { kind: 'noAdditionalTime' };
  const allocation = allocate(ctx);
  if (allocation.kind === 'resolutions') return allocation;
  const probes = requestProbes(ctx, allocation.plans);
  return placeAndRank(ctx, [...allocation.plans, ...probes.plans], new Set(allocation.plans.map(signature)), probes);
}

function placeAndRank(ctx, all, fullPlanKeys, probes) {
  const r = ctx.request;
  const plans = uniquePlans(all);
  let failures = [];
  let proposals = [];
  const evidence = [], unplaced = [];
  let expired = false;
  const violation = () => ({ kind: 'workItemRequestContractViolation', item: r.item });
  for (const plan of plans) {
    if (r && !weighsPlan(plan, r)) { failures.push(violation()); continue; }
    const placement = placePlan(ctx, plan);
    failures.push(...placement.failures);
    let drafts = placement.drafts;
    if (r?.mode === 'buffer') {
      drafts = drafts.filter((d) => weighsPlacement(d, r));
      if (!drafts.length) {
        const fallback = largestBuffer(ctx, plan, r);
        failures.push(...fallback.failures);
        drafts = fallback.drafts;
      }
    }
    if (!drafts.length) unplaced.push(plan);
    for (const draft of drafts) {
      if (r && !weighsPlacement(draft, r)) { failures.push(violation()); continue; }
      // A 시간 잡기 block never starts by now, whatever the grid allowed.
      if (r && draft.candidates.some((c) => c.interval.start <= ctx.now)) { expired = true; continue; }
      (r ? evidence : proposals).push(build(draft, simulate(ctx, draft)));
    }
  }
  if (r) {
    if (!evidence.length && expired) failures.push({ kind: 'allocationAmountCannotBeFullyPlaced', item: r.item });
    return requestOutcome(ctx, { evidence, failures, plans, fullPlanKeys, probes });
  }
  if (!proposals.length) {
    const fitted = routinesFittedToTheWeek(ctx, unplaced);
    const fittedProposals = (fitted?.drafts ?? []).map((d) => build(d, simulate(ctx, d)));
    if (fittedProposals.length) { proposals = fittedProposals; failures = fitted.failures; }
  }
  return rankedOutcome(proposals, failures, plans);
}

// ---- a week that does not fit whole: keep what fits, one 희망 grant at a time (routinesFittedToTheWeek)

function leavingOut(grants, plan) {
  const deficits = plan.deficits.map((d) => ({ ...d }));
  for (const g of grants) {
    const i = deficits.findIndex((d) => d.commitment === g.commitment && d.tier === g.tier);
    const amount = i >= 0 ? { unit: g.amount.unit, value: deficits[i].amount.value + g.amount.value } : g.amount;
    const deficit = { commitment: g.commitment, tier: g.tier, amount, failure: { kind: 'allocationCapacityExhausted' } };
    if (i >= 0) deficits[i] = deficit; else deficits.push(deficit);
  }
  const capacity = sorted([...grants.map((g) => g.commitment),
    ...plan.tradeoffs.filter((t) => t.kind === 'capacity').flatMap((t) => t.commitments)]);
  return { grants: plan.grants.filter((g) => !grants.includes(g)), deficits,
    tradeoffs: [...plan.tradeoffs.filter((t) => t.kind !== 'capacity'),
      ...(capacity.length ? [{ kind: 'capacity', commitments: capacity, reasons: ['preservesHigherTier'] }] : [])] };
}

/** LeaveOutOrder.next: the highest tier first; tasks before occurrences; the routine with the fewest this week first. */
function leaveOutOrder(ctx, items) {
  const earlier = new Map();
  for (const c of ctx.commitments.values()) if (c.target?.unit === 'occurrences') earlier.set(c.id, c.coverage.realized + c.coverage.scheduled);
  const occurrence = (g) => (items.get(g.item)?.kind === 'routine' ? items.get(g.item) : null);
  const before = (l, r, kept) => {
    const a = occurrence(l), b = occurrence(r);
    if (!a && !b) {
      const x = items.get(l.item), y = items.get(r.item);
      return x && y ? planningOrder(x, y) < 0 : l.item < r.item;
    }
    if (!a || !b) return !a;
    const key = (g, o) => [(earlier.get(g.commitment) ?? 0) + (kept.get(o.routine) ?? 0), ctx.routineOrder.get(o.routine) ?? 0, o.ordinal];
    const c = lexical(key(l, a), key(r, b), num);
    return c ? c < 0 : l.item < r.item;
  };
  return (pending, kept) => {
    if (!pending.length) return null;
    const top = Math.max(...pending.map((g) => TIERS[g.tier].rank));
    let best = null;
    for (const g of pending) if (TIERS[g.tier].rank === top && (!best || before(g, best, kept))) best = g;
    return best;
  };
}

/** PlacementDifficulty.isNoEasier: placing `grant` can only fail where `unplaced` already failed. */
function noEasier(ctx, items, routineOf) {
  const comparable = ctx.items.every((i) => i.divisibility.kind !== 'pieces');
  const minutes = (id) => ctx.estimates.get(id)?.minutes;
  return (grant, unplaced, kept) => {
    const item = items.get(grant.item), other = items.get(unplaced.grant.item);
    if (!comparable || !item || !other || item.divisibility.kind !== 'atomic' || other.divisibility.kind !== 'atomic') return false;
    const length = minutes(item.id), otherLength = minutes(other.id);
    if (length == null || otherLength == null || length < otherLength) return false;
    const otherValid = validIntervals(other, ctx.horizon);
    if (!validIntervals(item, ctx.horizon).every((v) => otherValid.some((o) => contains(o, v)))) return false;
    const otherRoutine = routineOf(unplaced.grant), routine = routineOf(grant);
    if (!otherRoutine) return true;
    if (!routine) return false;
    return otherRoutine === routine
      || (!ctx.routineDays.reserved.get(otherRoutine)?.size && (kept.get(routine) ?? 0) >= unplaced.kept);
  };
}

function routinesFittedToTheWeek(ctx, plans) {
  if (!plans.length) return null;
  const reach = (p) => [new Set(p.grants.map((g) => g.commitment)).size, p.grants.length];
  const plan = plans.reduce((best, p) => (lexical(reach(best), reach(p), num) < 0 ? p : best));
  const optional = plan.grants.filter((g) => isDesiredTier(g.tier));
  if (!optional.length) return null;
  let leftOut = [...optional];
  let best = placePlan(ctx, leavingOut(leftOut, plan), { longestFirst: true });
  if (!best.drafts.length) return null;
  const items = new Map(ctx.items.map((i) => [i.id, i]));
  const routineOf = (g) => (items.get(g.item)?.kind === 'routine' ? items.get(g.item).routine : null);
  const kept = new Map();
  const count = (routine) => { kept.set(routine, (kept.get(routine) ?? 0) + 1); };
  for (const g of plan.grants) if (!optional.includes(g) && routineOf(g)) count(routineOf(g));
  const next = leaveOutOrder(ctx, items);
  const isNoEasier = noEasier(ctx, items, routineOf);
  const unplaced = [];
  const keep = (grant, result) => {
    leftOut = leftOut.filter((g) => g !== grant);
    best = result;
    if (routineOf(grant)) count(routineOf(grant));
  };
  const keepInOrder = (grants, searching) => {
    let pending = [...grants];
    for (let grant = next(pending, kept); grant; grant = next(pending, kept)) {
      pending = pending.filter((g) => g !== grant);
      const trial = leavingOut(leftOut.filter((g) => g !== grant), plan);
      const filled = placeInFreeTime(ctx, best.drafts, trial);
      if (filled.length) { keep(grant, { drafts: filled, failures: best.failures }); continue; }
      const routine = routineOf(grant);
      if (searching && !unplaced.some((u) => isNoEasier(grant, u, kept))) {
        const result = placePlan(ctx, trial, { longestFirst: true });
        if (result.drafts.length) { keep(grant, result); continue; }
        unplaced.push({ grant, kept: routine ? kept.get(routine) ?? 0 : 0 });
      }
      // A routine occurrence that does not fit means its later ones will not either.
      if (routine) pending = pending.filter((g) => routineOf(g) !== routine);
    }
  };
  keepInOrder(optional, true);
  keepInOrder(leftOut, false);
  return best;
}

// ---- 시간 잡기 (WorkItemPlanningRequestContract, PlanningFromContextPipeline.requestOutcome)

const durationOf = (list) => (list.every((x) => x.amount.unit === 'duration') ? sum(list, (x) => x.amount.value) : null);

/** The plan gives the request exactly its time (여유형: some of it) and keeps every 반드시 and 최소. */
function acceptsPlan(plan, r) {
  if (plan.deficits.some((d) => d.tier === 'required' || d.tier === 'intendedMinimum')) return false;
  const grants = plan.grants.filter((g) => g.item === r.item);
  if (!grants.length || grants.some((g) => g.commitment !== r.commitment)) return false;
  const total = durationOf(grants), missing = durationOf(plan.deficits.filter((d) => d.commitment === r.commitment));
  if (total == null || missing == null) return false;
  return r.mode === 'buffer' ? total > 0 && total <= r.planning && missing === r.planning - total
    : total === r.planning && missing === 0;
}

const leavesWholeRequest = (plan, r) => plan.deficits.some((d) => d.commitment === r.commitment && d.amount.unit === 'duration'
  && d.amount.value === r.planning);
/** A plan that leaves the whole request out also counts: it shows what keeping the other goals costs. */
const weighsPlan = (plan, r) => acceptsPlan(plan, r) || (!plan.grants.some((g) => g.item === r.item) && leavesWholeRequest(plan, r));

function acceptsBlocks(plan, own, changes, cancellations, r) {
  const granted = sum(plan.grants.filter((g) => g.item === r.item && g.amount.unit === 'duration'), (g) => g.amount.value);
  return acceptsPlan(plan, r) && (r.placement === 'split' ? own.length > 0 : own.length === 1)
    && own.every((c) => c.amount.unit === 'duration' && c.amount.value === lengthOf(c.interval)
      && r.period.start <= c.interval.start && c.interval.end <= r.period.end)
    && sum(own, (c) => lengthOf(c.interval)) === granted && !changes.length && !cancellations.length;
}

const ownBlocks = (d, r) => d.candidates.filter((c) => c.item === r.item);
const acceptsPlacement = (d, r) => acceptsBlocks(d.plan, ownBlocks(d, r), d.changes, d.cancellations, r);
const weighsPlacement = (d, r) => acceptsPlacement(d, r)
  || (weighsPlan(d.plan, r) && !ownBlocks(d, r).length && !d.changes.length && !d.cancellations.length);

/** Only the requested blocks, which is all 시간 잡기 shows and writes (WorkItemPlanningRequestProjection). */
function project(p, r) {
  const own = ownBlocks(p, r);
  if (!acceptsBlocks(p.plan, own, [], [], r)) return null;
  return { ...p, id: digest(['request-projection', p.id]), candidates: own, changes: [], cancellations: [], projected: null };
}

/** 여유형 that does not fit whole: the most minutes that fit, found by halving (maximumPlaceableBufferResult). */
function largestBuffer(ctx, plan, r) {
  const grants = plan.grants.filter((g) => g.commitment === r.commitment && g.item === r.item);
  const full = grants.length === 1 && grants[0].amount.unit === 'duration' ? grants[0].amount.value : 0;
  if (full <= 1) return { drafts: [], failures: [] };
  const grant = grants[0];
  const reduced = (minutes) => ({
    grants: [...plan.grants.filter((g) => g.commitment !== r.commitment), { ...grant, amount: { unit: 'duration', value: minutes } }],
    deficits: [...plan.deficits.filter((d) => d.commitment !== r.commitment), { commitment: r.commitment, tier: grant.tier,
      amount: { unit: 'duration', value: r.planning - minutes }, failure: { kind: 'allocationCapacityExhausted' } }],
    tradeoffs: plan.tradeoffs,
  });
  let lower = 1, upper = Math.min(full - 1, r.planning), best = null;
  while (lower <= upper) {
    const middle = lower + Math.floor((upper - lower) / 2);
    const result = placePlan(ctx, reduced(middle));
    if (result.limitReached) return best ?? { drafts: [], failures: result.failures.filter((f) => f.kind === 'searchLimitReached') };
    const accepted = result.drafts.filter((d) => weighsPlacement(d, r));
    if (!accepted.length) upper = middle - 1;
    else { best = { drafts: accepted, failures: result.failures }; lower = middle + 1; }
  }
  return best ?? { drafts: [], failures: [] };
}

// What a plan leaves short of the other goals' 희망, by goal and tier: Map key → { commitment, tier, unit, value }.
function profileOf(plan, target) {
  const out = new Map();
  for (const d of plan.deficits) {
    if (d.commitment === target || !isDesiredTier(d.tier)) continue;
    const key = `${d.commitment}\u001f${d.tier}`;
    out.set(key, { commitment: d.commitment, tier: d.tier, unit: d.amount.unit, value: (out.get(key)?.value ?? 0) + d.amount.value });
  }
  for (const [key, e] of out) if (e.value <= 0) out.delete(key);
  return out;
}

function profileDominates(l, r) {
  let strictly = false;
  for (const key of new Set([...l.keys(), ...r.keys()])) {
    const a = l.get(key)?.value ?? 0, b = r.get(key)?.value ?? 0;
    if (a > b) return false;
    strictly ||= a < b;
  }
  return strictly;
}

const profileKey = (p) => [...p.values()].map((e) => `${e.commitment}:${TIERS[e.tier].raw}:${e.unit}:${e.value}`).sort().join('|');

/** The entries whose profile no other entry beats. */
function minimal(list, profile) {
  const profiles = list.map(profile);
  return list.filter((_, i) => !profiles.some((other, j) => j !== i && profileDominates(other, profiles[i])));
}

function positiveDelta(value, baseline) {
  const out = new Map();
  for (const [key, e] of value) {
    const delta = Math.max(0, e.value - (baseline.get(key)?.value ?? 0));
    if (delta > 0) out.set(key, { ...e, value: delta });
  }
  return out;
}

/** The fewest minutes each competing goal loses, an occurrence counted as its work's minutes. */
function conflictImpacts(ctx, ids, deltas) {
  const out = [];
  for (const id of ids) {
    const values = deltas.map((delta) => [...delta.values()].filter((e) => e.commitment === id)).filter((list) => list.length)
      .map((list) => sum(list, (e) => (e.unit === 'duration' ? e.value
        : sum(ctx.items.filter((i) => i.commitment === id).sort(byId).slice(0, e.value), (i) => ctx.estimates.get(i.id)?.minutes ?? 0))));
    if (values.length) out.push({ commitment: id, minutes: Math.min(...values) });
  }
  return out;
}

const conditionOf = (r) => [r.task, String(r.minutes), r.mode, r.placement, r.purpose, String(r.period.start), String(r.period.end)];
const requestOptionId = (r, kind, conflicts, evidenceId) =>
  digest(['work-item-request-resolution-v2', kind, ...conditionOf(r), ...conflicts, evidenceId ?? 'none']);

/** The evidence a choice was asked on; the answer counts only while it is the same (requestChoiceEvidenceID). */
const choiceEvidenceId = (ctx, conflicts, plans, evidence, failures) => digest(['work-item-request-choice-evidence-v1',
  ctx.request.revision ?? '', ...conditionOf(ctx.request), String(ctx.now), String(ctx.horizon.start), String(ctx.horizon.end),
  ...conflicts, ...plans.map(signature).sort(), ...evidence.map((p) => `${p.planKey}#${draftKey(p)}`).sort(),
  ...failures.map(failureKey).sort()]);

const capacityMinutes = (ctx, g) => (g.amount.unit === 'duration' ? g.amount.value
  : (ctx.estimates.get(g.item)?.minutes ?? 0) * g.amount.value);

function requestOutcome(ctx, { evidence, failures, plans, fullPlanKeys, probes }) {
  const r = ctx.request;
  const target = r.commitment;
  const choice = r.choice ?? null;
  const resolutions = (options) => ({ kind: 'resolutions', options });
  const mismatch = () => resolutions([{ id: requestOptionId(r, 'resolvePlacementConflict', choice?.commitments ?? [], choice?.resolution),
    kind: 'resolvePlacementConflict', commitments: choice?.commitments ?? [], items: [r.item],
    failures: [{ kind: 'workItemRequestContractViolation', item: r.item }] }]);
  const unresolved = () => resolutions(mapResolutions([{ kind: 'userDecisionRequired' }], plans));
  const ranked = (list) => rankedOutcome(list.map((p) => project(p, r)).filter(Boolean), failures, plans);
  const itemsOf = (ids) => ctx.items.filter((i) => ids.includes(i.commitment)).map((i) => i.id);
  const profile = (p) => profileOf(p.plan, target);

  const protectedDeficits = plans.flatMap((p) => p.deficits).filter((d) => d.tier === 'required' || d.tier === 'intendedMinimum');
  if (protectedDeficits.length) {
    if (choice) return mismatch();
    const minimum = sorted(protectedDeficits.filter((d) => d.tier === 'intendedMinimum').map((d) => d.commitment));
    return resolutions(mapResolutions([...protectedDeficits.filter((d) => d.tier === 'required').map((d) => d.failure),
      ...(minimum.length ? [{ kind: 'minimumConflict', items: minimum }] : [])], plans));
  }
  if (r.mode === 'buffer' && plans.every((p) => !p.grants.some((g) => g.commitment === target))
    && plans.some((p) => leavesWholeRequest(p, r))) return { kind: 'noAdditionalTime' };
  const targetEvidence = minimal(evidence.filter((p) => acceptsPlacement(p, r)), profile);
  const neutral = ctx.commitments.get(target)?.role === 'unspecified';
  const joint = targetEvidence.filter((p) => fullPlanKeys.has(p.planKey)
    && !p.plan.deficits.some((d) => d.commitment !== target && isDesiredTier(d.tier)));
  if (joint.length) return choice ? mismatch() : ranked(joint);
  const relevant = probes.limitReached ? [...failures, { kind: 'searchLimitReached', minutes: probes.explored }] : failures;
  if (relevant.some((f) => f.kind === 'searchLimitReached')) return choice ? mismatch() : resolutions(mapResolutions(relevant, plans));
  if (r.mode === 'buffer' && !targetEvidence.length
    && relevant.some((f) => ['noValidWindow', 'noEligibleWindow', 'allocationAmountCannotBeFullyPlaced', 'insufficientContiguousTime',
      'atomicWorkCannotFit'].includes(f.kind))) return { kind: 'noAdditionalTime' };
  const preserving = minimal(evidence.filter((p) => !acceptsPlan(p.plan, r) && leavesWholeRequest(p.plan, r)), profile);
  const targetTier = targetEvidence.map((p) => p.plan.grants.find((g) => g.commitment === target)?.tier).find(Boolean)
    ?? desiredTier(ctx.commitments.get(target));
  const baselines = new Map();
  for (const p of preserving.map(profile)) if (!baselines.has(profileKey(p))) baselines.set(profileKey(p), p);
  if (baselines.size > 1 && targetEvidence.length) return choice ? mismatch() : unresolved();
  const baseline = baselines.size ? baselines.get([...baselines.keys()].sort()[0]) : null;
  const withDeltas = minimal(targetEvidence.map((p) => ({ proposal: p, delta: positiveDelta(profile(p), baseline ?? new Map()) })),
    (v) => v.delta);
  if (new Set(withDeltas.map((v) => profileKey(v.delta))).size > 1) return choice ? mismatch() : unresolved();
  if (withDeltas.some((v) => !v.delta.size)) return choice ? mismatch() : ranked(withDeltas.filter((v) => !v.delta.size).map((v) => v.proposal));
  const displaced = sorted(withDeltas.flatMap((v) => [...v.delta.values()].map((e) => e.commitment)));
  const conflicts = neutral ? displaced : displaced.filter((id) => desiredTier(ctx.commitments.get(id)) === targetTier);
  if (targetEvidence.length && !baseline && conflicts.length) return choice ? mismatch() : unresolved();
  const evidenceId = choiceEvidenceId(ctx, conflicts, plans, evidence, failures);
  if (withDeltas.length && preserving.length && conflicts.length) {
    const impacts = conflictImpacts(ctx, conflicts, withDeltas.map((v) => v.delta));
    const id = requestOptionId(r, 'chooseWorkItemRequestTradeoff', conflicts, evidenceId);
    if (!choice) return resolutions([{ id, kind: 'chooseWorkItemRequestTradeoff', commitments: conflicts, items: itemsOf(conflicts), impacts }]);
    if (!sameList(choice.commitments, conflicts) || choice.resolution !== id) return mismatch();
    if (choice.kind === 'prefer') return ranked(withDeltas.map((v) => v.proposal));
    return resolutions([{ id: requestOptionId(r, 'preserveExistingDesired', conflicts, evidenceId), kind: 'preserveExistingDesired',
      commitments: conflicts, items: itemsOf(conflicts), impacts }]);
  }
  if (choice) return mismatch();
  if (withDeltas.length) return ranked(withDeltas.map((v) => v.proposal));
  if (!neutral && preserving.length) {
    const ids = sorted(preserving.flatMap((p) => p.plan.grants.filter((g) => g.commitment !== target && isDesiredTier(g.tier)
      && (targetTier == null || TIERS[g.tier].rank >= TIERS[targetTier].rank)).map((g) => g.commitment)));
    if (ids.length) {
      return resolutions([{ id: requestOptionId(r, 'preserveExistingDesired', ids, evidenceId), kind: 'preserveExistingDesired',
        commitments: ids, items: itemsOf(ids) }]);
    }
  }
  if (plans.some((p) => acceptsPlan(p, r))) return resolutions(mapResolutions(failures, plans));
  const short = uniqueFailures(plans.flatMap((p) => p.deficits).filter((d) => d.commitment === target).map((d) => d.failure));
  if (short.length) {
    if (!short.every((f) => f.kind === 'allocationCapacityExhausted')) return resolutions(mapResolutions(short, plans));
    // What the period holds once every 반드시 and 최소 grant has its time (horizon = the request's period from now).
    const held = Math.max(0, ...plans.map((p) => sum(p.grants.filter((g) => g.tier === 'required' || g.tier === 'intendedMinimum'),
      (g) => capacityMinutes(ctx, g))));
    const available = Math.max(0, totalMinutes(ctx.resources.allocatable) - held);
    return resolutions([{ id: requestOptionId(r, 'resolvePlacementConflict', [], null), kind: 'resolvePlacementConflict',
      commitments: [target], items: [r.item], failures: [{ kind: 'insufficientTime', required: r.planning, available }] }]);
  }
  return resolutions(mapResolutions(failures.length ? failures : [{ kind: 'incompleteEvidence' }], plans));
}
