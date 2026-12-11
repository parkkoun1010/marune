// How much time each commitment gets before anything is placed (AllocationPolicyEngine.swift,
// AllocationParetoFrontier.swift). Required work first and whole, then each tier in turn; where commitments of one
// tier compete, every order is tried and only plans no other plan beats survive, so a real choice stays visible.
//
// Input   a context from core/planning/context.js.
// Output  allocate(ctx) → { kind: 'plans', plans } | { kind: 'resolutions', options }
//         plan: { grants: [{ commitment, item, tier, amount, reasons }], deficits: [{ commitment, tier, amount, failure }],
//                 tradeoffs: [{ kind, commitments, reasons }] }; amount: { unit: 'duration'|'occurrences', value }
//         option: { id, kind, commitments, items, routines?, failures? } (ResolutionOptionKind names)
//         requestProbes(ctx, plans) adds the 시간 잡기 plans that leave one competing goal out.

import { deficitOf, planningOrder, byId } from './context.js';
import { lengthOf } from './geometry.js';

/** AllocationTier: rank orders the tiers, raw is the Swift raw value kept in signatures. */
export const TIERS = {
  required: { rank: 5, raw: 4 }, intendedMinimum: { rank: 4, raw: 3 }, focusDesired: { rank: 3, raw: 2 },
  maintainDesired: { rank: 2, raw: 1 }, requestedDesired: { rank: 1, raw: -1 }, optional: { rank: 0, raw: 0 },
};
const DISCRETIONARY = ['intendedMinimum', 'focusDesired', 'maintainDesired', 'requestedDesired', 'optional'];
const PARETO_TIERS = ['required', 'intendedMinimum', 'focusDesired', 'maintainDesired', 'optional'];
export const isDesiredTier = (tier) => tier === 'focusDesired' || tier === 'maintainDesired' || tier === 'requestedDesired' || tier === 'optional';
const MAX_BRANCHES = 128;
const MAX_PROBES = 64;

const REASONS = {
  required: ['protectsRequiredCommitment', 'reducesTemporalPressure'], intendedMinimum: ['restoresMinimum', 'preservesHigherTier'],
  focusDesired: ['advancesFocusDesired'], maintainDesired: ['advancesMaintainDesired'], requestedDesired: [],
  optional: ['usesRemainingOptionalCapacity'],
};
const TRADEOFF_REASONS = { sustainability: ['protectsRecovery', 'respectsSustainabilityGuard'], protectedTime: ['preservesProtectedTime'],
  minimumConflict: ['preservesHigherTier'], capacity: ['preservesHigherTier'], sameTierAmbiguity: ['preservesHigherTier'],
  temporalRisk: ['reducesTemporalPressure'] };
const UP_TO = {
  required: ['required'], intendedMinimum: ['required', 'intendedMinimum'], focusDesired: ['required', 'intendedMinimum', 'focusDesired'],
  maintainDesired: ['required', 'intendedMinimum', 'maintainDesired'], requestedDesired: ['required', 'intendedMinimum', 'requestedDesired'],
  optional: ['required', 'intendedMinimum', 'optional'],
};

const amountOf = (unit, value) => ({ unit, value });
const sorted = (list) => [...new Set(list)].sort();
const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

// ---- plan identity and the Pareto frontier

export const grantOrder = (a, b) => TIERS[b.tier].rank - TIERS[a.tier].rank || cmp(a.commitment, b.commitment) || cmp(a.item, b.item);
export const deficitOrder = (a, b) => TIERS[b.tier].rank - TIERS[a.tier].rank || cmp(a.commitment, b.commitment);
export const tradeoffOrder = (a, b) => cmp(a.kind, b.kind) || cmp(a.commitments.join(','), b.commitments.join(','));
const failureKey = (f) => (f.items ? `${f.kind}(${f.items.join(',')})` : f.kind);

export function signature(plan) {
  const grants = [...plan.grants].sort(grantOrder)
    .map((g) => `${TIERS[g.tier].raw}:${g.commitment}:${g.item}:${g.amount.unit}:${g.amount.value}`);
  const deficits = [...plan.deficits].sort(deficitOrder)
    .map((d) => `${TIERS[d.tier].raw}:${d.commitment}:${d.amount.unit}:${d.amount.value}:${failureKey(d.failure)}`);
  const tradeoffs = [...plan.tradeoffs].sort(tradeoffOrder).map((t) => `${t.kind}:${t.commitments.join(',')}`);
  return [grants.join('|'), deficits.join('|'), tradeoffs.join('|')].join('#');
}

function grantsAt(plan, tier) {
  const out = new Map();
  for (const g of plan.grants) if (g.tier === tier) out.set(g.commitment, (out.get(g.commitment) ?? 0) + g.amount.value);
  return out;
}

export function dominates(a, b) {
  for (const tier of PARETO_TIERS) {
    const left = grantsAt(a, tier), right = grantsAt(b, tier);
    let leftBetter = false, rightBetter = false;
    for (const id of new Set([...left.keys(), ...right.keys()])) {
      const l = left.get(id) ?? 0, r = right.get(id) ?? 0;
      if (l < r) rightBetter = true; else if (r < l) leftBetter = true;
    }
    if (leftBetter && !rightBetter) return true;
    if (leftBetter || rightBetter) return false;
  }
  return false;
}

export function uniquePlans(plans) {
  const map = new Map();
  for (const p of plans) map.set(signature(p), p);
  return [...map.keys()].sort().map((k) => map.get(k));
}

export function frontier(plans) {
  const unique = uniquePlans(plans);
  return unique.filter((c) => !unique.some((o) => o !== c && dominates(o, c)));
}

// ---- the allocation state

function newState(capacity) {
  return { family: 'standard', capacity, consumed: new Map(), whole: new Set(), grants: [], blocked: false, branchLimit: new Set() };
}
const cloneState = (s) => ({ ...s, consumed: new Map(s.consumed), whole: new Set(s.whole), grants: s.grants.map((g) => ({ ...g })),
  branchLimit: new Set(s.branchLimit) });

function addGrant(state, item, tier, amount, minutes, consumesWhole) {
  state.consumed.set(item.id, (state.consumed.get(item.id) ?? 0) + minutes);
  if (consumesWhole) state.whole.add(item.id);
  state.capacity -= minutes;
  const found = state.grants.find((g) => g.item === item.id && g.tier === tier);
  if (found) found.amount = amountOf(found.amount.unit, found.amount.value + amount.value);
  else state.grants.push({ commitment: item.commitment, item: item.id, tier, amount, reasons: [...REASONS[tier]].sort() });
}

const granted = (state, commitment, unit, tiers) => state.grants
  .filter((g) => g.commitment === commitment && tiers.includes(g.tier) && g.amount.unit === unit)
  .reduce((n, g) => n + g.amount.value, 0);

// ---- the engine

function inputOf(ctx) {
  const commitments = [...ctx.commitments.values()].sort(byId);
  const work = new Map(commitments.map((c) => [c.id, ctx.items.filter((i) => i.commitment === c.id).sort(planningOrder)]));
  const estimate = (id) => ctx.estimates.get(id)?.minutes ?? null;
  return {
    ctx, commitments, byId: ctx.commitments, work, estimate,
    neutral: !!ctx.request && commitments.some((c) => c.intentSource === 'request' && c.role === 'unspecified'),
    allocatable: ctx.resources.allocatable.reduce((n, w) => n + lengthOf(w), 0),
    listOrder: (id) => { const c = ctx.commitments.get(id); return c?.kind === 'routine' ? ctx.routineOrder.get(c.ref) ?? 0 : 0; },
  };
}

function targetDeficit(input, tier, c) {
  const minimum = deficitOf(c, 'minimum'), desired = deficitOf(c, 'desired');
  let value = null;
  if (tier === 'intendedMinimum') value = c.strength === 'intended' ? minimum : null;
  else if (tier === 'focusDesired') value = c.strength === 'intended' && c.role === 'focus' ? desired : null;
  else if (tier === 'maintainDesired') value = c.strength === 'intended' && c.role === 'maintain' ? desired : null;
  else if (tier === 'requestedDesired') value = c.intentSource === 'request' && c.role === 'unspecified' ? desired : null;
  else if (tier === 'optional') value = c.strength === 'optional' ? desired : null;
  if (value == null) return null;
  if (tier === 'intendedMinimum' && c.intentSource === 'request' && c.target.unit === 'duration'
    && input.work.get(c.id).some((i) => i.divisibility.kind === 'atomic' && (input.estimate(i.id) ?? 0) > value)) return null;
  return amountOf(c.target.unit, value);
}

function obligations(input, tier, state) {
  const out = [];
  for (const c of input.commitments) {
    const target = targetDeficit(input, tier, c);
    if (!target) continue;
    const residual = target.value - granted(state, c.id, target.unit, UP_TO[tier]);
    if (residual > 0) out.push({ commitment: c.id, tier, target: amountOf(target.unit, residual), items: input.work.get(c.id) });
  }
  return out;
}

const remainingOf = (state, o) => o.target.value - granted(state, o.commitment, o.target.unit, [o.tier]);

function allocateOne(input, o, mode, state) {
  const target = remainingOf(state, o);
  for (const item of o.items) {
    const total = input.estimate(item.id);
    if (total == null) continue;
    const used = state.whole.has(item.id) ? total : state.consumed.get(item.id) ?? 0;
    const available = Math.max(0, total - used);
    if (o.target.unit === 'occurrences') {
      if (target <= 0 || used !== 0 || total > state.capacity) continue;
      addGrant(state, item, o.tier, amountOf('occurrences', 1), total, true);
      return true;
    }
    if (target <= 0 || available <= 0 || state.capacity <= 0) continue;
    let selected;
    if (item.divisibility.kind !== 'divisible') {
      if (used !== 0 || total > target || total > state.capacity) continue;
      selected = total;
    } else {
      const chunk = item.divisibility.chunk;
      const maximum = Math.min(available, target, state.capacity);
      const already = state.grants.some((g) => g.item === item.id && g.tier === o.tier);
      selected = mode === 'maximum' ? maximum : Math.min(Math.max(chunk, 1), maximum);
      if (!(selected > 0 && (selected >= chunk || already))) continue;
    }
    addGrant(state, item, o.tier, amountOf('duration', selected), selected,
      item.divisibility.kind !== 'divisible' || used + selected === total);
    return true;
  }
  return false;
}

function allocateMaximum(input, o, state) {
  while (state.capacity >= 0 && remainingOf(state, o) > 0) if (!allocateOne(input, o, 'maximum', state)) break;
}
const allocateQuantum = (input, o, state) => remainingOf(state, o) > 0 && allocateOne(input, o, 'quantum', state);

function weekOccurrences(input, id, state) {
  const c = input.byId.get(id);
  let count = c?.target?.unit === 'occurrences' ? c.coverage.realized + c.coverage.scheduled : 0;
  for (const g of state.grants) if (g.commitment === id && g.amount.unit === 'occurrences') count += g.amount.value;
  return count;
}

/** Routines take turns: the one with the fewest occurrences this week goes next (allocateInTurn). */
function allocateInTurn(input, routines, state) {
  const turn = routines.map((o) => ({ o, key: [weekOccurrences(input, o.commitment, state), input.listOrder(o.commitment)] }))
    .sort((a, b) => a.key[0] - b.key[0] || a.key[1] - b.key[1] || cmp(a.o.commitment, b.o.commitment));
  for (const { o } of turn) if (allocateQuantum(input, o, state)) return true;
  return false;
}

function contendersOf(input, canonical) {
  const routines = canonical.filter((o) => input.byId.get(o.commitment)?.kind === 'routine' && o.target.unit === 'occurrences');
  const ids = new Set(routines.map((o) => o.commitment));
  const out = [];
  for (const o of canonical) {
    if (!ids.has(o.commitment)) out.push({ one: o, obligations: [o] });
    else if (o.commitment === routines[0].commitment) out.push({ routines, obligations: routines });
  }
  return out;
}

function runMaximum(input, contender, state) {
  if (contender.one) allocateMaximum(input, contender.one, state);
  else while (allocateInTurn(input, contender.routines, state));
}
const runQuantum = (input, contender, state) => (contender.one ? allocateQuantum(input, contender.one, state)
  : allocateInTurn(input, contender.routines, state));

const holdsLowerTiers = (input, tier, state) => input.neutral && obligations(input, tier, state).length > 0;
const grantsOnly = (state) => ({ grants: state.grants, deficits: [], tradeoffs: [] });
const stateSignature = (state) => `${state.family}#${signature(grantsOnly(state))}#${state.capacity}#${state.blocked}`;

function allocateTier(input, tier, states) {
  const generated = [];
  const contested = new Set();
  for (const state of states) {
    if (state.blocked) { generated.push(state); continue; }
    const canonical = obligations(input, tier, state).sort((a, b) => cmp(a.commitment, b.commitment));
    if (!canonical.length) { generated.push(state); continue; }
    const contenders = contendersOf(input, canonical);
    if (contenders.length > 1) for (const o of canonical) contested.add(o.commitment);
    contenders.forEach((_, pivot) => {
      const branch = cloneState(state);
      for (const index of [pivot, ...contenders.keys()].filter((v, k, all) => all.indexOf(v) === k)) {
        runMaximum(input, contenders[index], branch);
      }
      branch.blocked = holdsLowerTiers(input, tier, branch);
      generated.push(branch);
    });
    const balanced = cloneState(state);
    let progress = true;
    while (progress && balanced.capacity >= 0) {
      progress = false;
      for (const contender of contenders) {
        for (let k = 0; k < contender.obligations.length; k++) if (runQuantum(input, contender, balanced)) progress = true;
      }
    }
    balanced.blocked = holdsLowerTiers(input, tier, balanced);
    generated.push(balanced);
  }
  const map = new Map();
  for (const s of generated) map.set(stateSignature(s), s);
  const unique = [...map.keys()].sort().map((k) => map.get(k));
  const kept = new Set(frontier(unique.map(grantsOnly)).map(signature));
  const survivors = unique.filter((s) => kept.has(signature(grantsOnly(s)))).sort((a, b) => cmp(stateSignature(a), stateSignature(b)));
  if (survivors.length <= MAX_BRANCHES) return survivors;
  return survivors.slice(0, MAX_BRANCHES).map((s) => ({ ...s, branchLimit: new Set([...s.branchLimit, ...contested]) }));
}

function allocationStates(input, initial) {
  if (input.neutral) {
    const base = allocateTier(input, 'intendedMinimum', [initial]);
    let first = base.map((s) => ({ ...cloneState(s), family: 'requestFirst' }));
    let existing = base.map((s) => ({ ...cloneState(s), family: 'existingDesiredFirst' }));
    for (const tier of ['requestedDesired', 'focusDesired', 'maintainDesired', 'optional']) first = allocateTier(input, tier, first);
    for (const tier of ['focusDesired', 'maintainDesired', 'optional', 'requestedDesired']) existing = allocateTier(input, tier, existing);
    return [...first, ...existing];
  }
  let states = [initial];
  for (const tier of DISCRETIONARY) states = allocateTier(input, tier, states);
  return states;
}

function makePlan(input, state) {
  const deficits = [];
  const tradeoffs = new Map();
  const mark = (kind, id) => { if (!tradeoffs.has(kind)) tradeoffs.set(kind, new Set()); if (id) tradeoffs.get(kind).add(id); };
  const pressure = input.ctx.pressure.profiles;
  for (const tier of DISCRETIONARY) {
    const incomplete = new Set(pressure[tier === 'intendedMinimum' ? 'committedMinimums' : 'desiredPlan'].unknown);
    for (const c of input.commitments) {
      const target = targetDeficit(input, tier, c);
      if (!target) continue;
      const residual = target.value - granted(state, c.id, target.unit, UP_TO[tier]);
      if (residual <= 0) continue;
      const missing = input.work.get(c.id).map((i) => i.id).filter((id) => input.estimate(id) == null).sort();
      let failure;
      if (incomplete.has(c.id)) { failure = { kind: 'incompleteEvidence' }; mark('incompleteEvidence', c.id); }
      else if (missing.length) { failure = { kind: 'missingDemand', items: missing }; mark('missingDemand', c.id); }
      else {
        failure = { kind: 'allocationCapacityExhausted' };
        mark('capacity', c.id);
        if (tier === 'intendedMinimum') mark('minimumConflict', c.id);
      }
      deficits.push({ commitment: c.id, tier, amount: amountOf(target.unit, residual), failure });
    }
  }
  for (const scope of ['requiredOnly', 'committedMinimums', 'desiredPlan']) {
    if (pressure[scope].level === 'atRisk') { mark('temporalRisk'); for (const g of state.grants) mark('temporalRisk', g.commitment); }
  }
  return {
    grants: [...state.grants].sort(grantOrder),
    deficits: deficits.sort(deficitOrder),
    tradeoffs: [...tradeoffs.keys()].sort().map((kind) => ({ kind, commitments: [...tradeoffs.get(kind)].sort(),
      reasons: TRADEOFF_REASONS[kind] ?? [] })),
  };
}

export function resolution(kind, commitments, items, more = {}) {
  const c = sorted(commitments), w = sorted(items);
  return { id: ['phase6e', kind, c.join(','), w.join(','), (more.routines ?? []).join(',')].join(':'), kind, commitments: c, items: w,
    ...more };
}

function requiredOptions(input, required) {
  const commitments = required.map((id) => input.ctx.items.find((i) => i.id === id)?.commitment).filter(Boolean);
  const options = [];
  if (input.ctx.resources.protectedMinutes > 0) options.push(resolution('allowProtectedTime', commitments, required));
  if (required.some((id) => ['deadline', 'localDate'].includes(input.ctx.items.find((i) => i.id === id)?.constraint.kind))) {
    options.push(resolution('changeDeadline', commitments, required));
  }
  options.push(resolution('changeScope', commitments, required));
  return options.sort((a, b) => cmp(a.kind, b.kind) || cmp(a.id, b.id));
}

function addAmbiguity(plans) {
  const ids = sorted(plans.flatMap((p) => p.grants.map((g) => g.commitment)));
  const differing = ids.filter((id) => new Set(plans.map((p) => p.grants.filter((g) => g.commitment === id)
    .map((g) => `${TIERS[g.tier].raw}:${g.item}:${g.amount.unit}:${g.amount.value}`).sort().join('|'))).size > 1);
  if (!differing.length) return plans;
  return plans.map((p) => ({ ...p, tradeoffs: [...p.tradeoffs.filter((t) => t.kind !== 'sameTierAmbiguity'),
    { kind: 'sameTierAmbiguity', commitments: differing, reasons: ['preservesHigherTier'] }].sort(tradeoffOrder) }));
}

export function allocate(ctx) {
  const input = inputOf(ctx);
  const missingRoutines = ctx.items.filter((i) => i.kind === 'routine' && input.estimate(i.id) == null);
  if (missingRoutines.length) {
    return { kind: 'resolutions', options: [resolution('provideRoutineDuration', missingRoutines.map((i) => i.commitment),
      missingRoutines.map((i) => i.id), { routines: sorted(missingRoutines.map((i) => i.routine)) })] };
  }
  const required = ctx.items.filter((i) => ctx.commitments.get(i.commitment)?.strength === 'required').map((i) => i.id).sort();
  const profile = ctx.pressure.profiles.requiredOnly;
  const missing = sorted([...required.filter((id) => input.estimate(id) == null), ...profile.missing]);
  if (missing.length || profile.unknown.length) {
    return { kind: 'resolutions', options: [resolution('provideMissingInformation',
      [...profile.unknown, ...required.map((id) => ctx.items.find((i) => i.id === id).commitment)], missing)] };
  }
  if (profile.level === 'infeasible') return { kind: 'resolutions', options: requiredOptions(input, required) };
  const initial = newState(input.allocatable);
  for (const id of required) {
    const item = ctx.items.find((i) => i.id === id);
    const minutes = input.estimate(id);
    if (minutes <= 0 || minutes > initial.capacity) continue;
    const unit = ctx.commitments.get(item.commitment).target?.unit === 'occurrences' ? 'occurrences' : 'duration';
    addGrant(initial, item, 'required', amountOf(unit, unit === 'occurrences' ? 1 : minutes), minutes, true);
  }
  const states = allocationStates(input, initial);
  const limited = sorted(states.flatMap((s) => [...s.branchLimit]));
  if (limited.length) return { kind: 'resolutions', options: [resolution('chooseTradeoff', limited, [])] };
  let plans = [];
  for (const family of sorted(states.map((s) => s.family))) {
    plans.push(...frontier(states.filter((s) => s.family === family).map((s) => makePlan(input, s))));
  }
  plans = uniquePlans(plans);
  if (plans.length > 1) plans = addAmbiguity(plans);
  return { kind: 'plans', plans: plans.sort((a, b) => cmp(signature(a), signature(b))) };
}

// ---- 시간 잡기: plans that leave one competing goal out (requestTradeoffProbePlans)

function dropping(plan, ids, ambiguity) {
  const removed = plan.grants.filter((g) => ids.includes(g.commitment) && isDesiredTier(g.tier));
  const deficits = plan.deficits.map((d) => ({ ...d }));
  for (const g of removed) {
    const found = deficits.find((d) => d.commitment === g.commitment && d.tier === g.tier);
    if (found) { found.amount = amountOf(found.amount.unit, found.amount.value + g.amount.value); found.failure = { kind: 'userDecisionRequired' }; }
    else deficits.push({ commitment: g.commitment, tier: g.tier, amount: g.amount, failure: { kind: 'userDecisionRequired' } });
  }
  const kind = ambiguity ? 'sameTierAmbiguity' : 'capacity';
  let tradeoffs = plan.tradeoffs;
  const affected = sorted(removed.map((g) => g.commitment));
  if (affected.length) tradeoffs = [...tradeoffs.filter((t) => t.kind !== kind), { kind, commitments: affected, reasons: ['preservesHigherTier'] }];
  return { grants: plan.grants.filter((g) => !ids.includes(g.commitment) || !isDesiredTier(g.tier)).sort(grantOrder),
    deficits: deficits.sort(deficitOrder), tradeoffs: [...tradeoffs].sort(tradeoffOrder) };
}

export function requestProbes(ctx, plans) {
  const request = ctx.request;
  if (!request) return { plans: [], limitReached: false, explored: 0 };
  const target = request.commitment;
  const neutral = ctx.commitments.get(target)?.role === 'unspecified';
  const probes = new Map();
  let explored = 0, limitReached = false;
  const add = (plan) => probes.set(signature(plan), plan);
  search: for (const plan of [...plans].sort((a, b) => cmp(signature(a), signature(b)))) {
    if (plan.deficits.some((d) => d.tier === 'required' || d.tier === 'intendedMinimum')) continue;
    const grant = plan.grants.find((g) => g.commitment === target && g.item === request.item && g.amount.unit === 'duration'
      && g.amount.value === request.planning);
    if (!grant) continue;
    const existing = plan.grants.filter((g) => g.commitment !== target && isDesiredTier(g.tier));
    const requestCan = existing.filter((g) => neutral || TIERS[g.tier].rank <= TIERS[grant.tier].rank);
    const existingCan = existing.filter((g) => neutral || TIERS[g.tier].rank >= TIERS[grant.tier].rank);
    const dropIds = sorted(requestCan.map((g) => g.commitment));
    const branches = dropIds.map((id) => [id]);
    if (dropIds.length > 1) branches.push(dropIds);
    for (const ids of branches) {
      if (explored >= MAX_PROBES) { limitReached = true; break search; }
      explored++;
      add(dropping(plan, ids, neutral || requestCan.some((g) => ids.includes(g.commitment) && g.tier === grant.tier)));
    }
    if (existingCan.length) {
      if (explored >= MAX_PROBES) { limitReached = true; break; }
      explored++;
      add(dropping(plan, [target], neutral || existingCan.some((g) => g.tier === grant.tier)));
    }
  }
  return { plans: [...probes.keys()].sort().map((k) => probes.get(k)), limitReached, explored };
}
