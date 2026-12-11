// Where an allocation plan's time goes (SchedulePlacementEngine.swift, ExistingBlockRehome,
// FlexibleProtectedCapacityEvaluator.swift): a depth-first search over quarter-hour packings in the free time, which
// may move the engine's own future plans (never for 시간 잡기) and may rest a routine plan that has no legal place
// left, when every such plan is ahead of now and its routine keeps its 반드시 or 최소 count. 보호 일정, 꼭 쉬는 시간, 일정,
// plans the user placed, and the past are never touched.
//
// Input   placePlan(ctx, plan, { longestFirst }) with a context (context.js) and a plan (allocate.js).
// Output  { drafts, failures, limitReached }
//         draft: { plan, planKey, candidates: [{ commitment, item, grantKey, amount, interval, tier, reasons }],
//                  changes: [{ block, before, after, cost }], cancellations: [{ block, routine, before }], quality }
//         failure: { kind, item?, items?, minutes?, blocks? } (PlacementFailure names)
//         placeInFreeTime(ctx, layouts, plan) keeps each layout and places only what it lacks.

import { iv, same, overlaps, contains, clip, subtract, intersections, eligibleFree, lengthOf, usableMinutes,
  atomicPackings, piecePackings, divisiblePackings, roundUp, byStart, splitAtMidnight } from './geometry.js';
import { signature, TIERS } from './allocate.js';

export const MAX_STATES = 20000;
export const MAX_CANDIDATES = 64;
const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const key = (list) => list.map((i) => `${i.start}-${i.end}`).join(',');

export function validIntervals(item, horizon) {
  const c = item.constraint;
  if (c.kind === 'none') return [horizon];
  if (c.kind === 'window') { const w = clip(iv(c.start, c.end), horizon); return w ? [w] : []; }
  const end = Math.min(c.end, horizon.end);
  return end > horizon.start ? [iv(horizon.start, end)] : [];
}

const allows = (constraint, i) => (constraint.kind === 'none' ? true
  : constraint.kind === 'window' ? i.start >= constraint.start && i.end <= constraint.end : i.end <= constraint.end);

/** FlexibleProtectedCapacityEvaluator: a 유동 보호 일정 keeps its length unbroken somewhere in its window. */
export function flexibleViolations(protections, occupied) {
  return protections.filter((p) => {
    const window = iv(p.start, p.end);
    const free = subtract(occupied, [window], window);
    return !free.some((f) => lengthOf(f) >= p.required);
  }).map((p) => p.id);
}

const dayOf = (ctx, minute) => ctx.routineDays.days.find((d) => minute >= d.interval.start && minute < d.interval.end)?.interval ?? null;

function reservedDays(ctx) {
  const out = new Map();
  for (const [routine, indexes] of ctx.routineDays.reserved) {
    out.set(routine, ctx.routineDays.days.filter((d) => indexes.has(d.index)).map((d) => d.interval));
  }
  return out;
}

function packingsFor(item, minutes, windows) {
  const split = splitAtMidnight(windows);
  if (item.divisibility.kind === 'atomic') return atomicPackings(minutes, split);
  if (item.divisibility.kind === 'pieces') return piecePackings(minutes, split);
  return divisiblePackings(minutes, item.divisibility.chunk, split);
}

// ---- ExistingBlockRehome

function destinations(ctx, block, free, routineDays, earliest) {
  const own = dayOf(ctx, block.interval.start);
  const taken = (block.routine ? routineDays.get(block.routine) ?? [] : []).filter((d) => !(own && same(d, own)));
  const windows = subtract(taken, eligibleFree(free, [ctx.horizon], ctx.horizon, earliest), ctx.horizon);
  const options = atomicPackings(lengthOf(block.interval), splitAtMidnight(windows)).map((p) => p[0]);
  const seen = new Set();
  return [...options, block.interval].filter((c) => { const k = `${c.start}-${c.end}`; return !seen.has(k) && seen.add(k); })
    .filter((c) => free.some((f) => contains(f, c)) && allows(block.constraint, c))
    .sort((a, b) => (same(a, block.interval) ? -1 : same(b, block.interval) ? 1 : byStart(a, b)));
}

function hasNoLegalPlacement(ctx, block) {
  const fixed = ctx.resources.blocks.filter((o) => o.id !== block.id && o.policy !== 'movable');
  const meets = fixed.some((o) => overlaps(block.interval, o.interval))
    || ctx.resources.blocking.some((b) => overlaps(block.interval, b));
  if (!meets) return false;
  const free = subtract(fixed.map((o) => o.interval), ctx.resources.baseAllocatable, ctx.horizon);
  return destinations(ctx, block, free, reservedDays(ctx), roundUp(ctx.now)).length === 0;
}

/**
 * ProposalCancellationEligibilityValidator.validateSelection: occurrences rest only when each is wholly ahead and their
 * routines keep a count for their 반드시 or 최소, which are never left out; one that may not rest keeps them all.
 */
function mayRest(ctx, blocks) {
  if (blocks.some((b) => !(b.interval.start > ctx.now))) return false;
  const counts = new Map();
  for (const b of blocks) counts.set(b.routine, (counts.get(b.routine) ?? 0) + 1);
  for (const [routine, count] of counts) {
    const c = ctx.commitments.get(`routine:${routine}`);
    if (c?.target?.unit !== 'occurrences') return false;
    const floor = c.strength === 'required' ? c.target.desired : c.target.minimum ?? 0;
    const remaining = c.coverage.scheduled - count;
    if (remaining < Math.max(0, floor - c.coverage.realized)) return false;
  }
  return true;
}

// ---- the input of one plan

function inputOf(ctx, plan) {
  const { horizon, resources } = ctx;
  const items = new Map(ctx.items.map((i) => [i.id, i]));
  const planKey = signature(plan);
  const raw = [];
  const failures = [];
  plan.grants.forEach((grant, index) => {
    const item = items.get(grant.item);
    const estimate = ctx.estimates.get(grant.item);
    if (estimate?.minutes == null) { failures.push({ kind: 'missingDemand', items: [grant.item] }); return; }
    const minutes = grant.amount.unit === 'duration' ? grant.amount.value : estimate.minutes;
    raw.push({ grant, grantKey: `${String(index).padStart(4, '0')}:${grant.item}:${TIERS[grant.tier].raw}`, item, estimate, minutes,
      valid: validIntervals(item, horizon), routine: item.kind === 'routine' ? item.routine : null });
  });
  const obligations = ordered(raw, false);
  const geometry = [];
  for (const o of obligations) {
    const eligible = intersections(resources.allocatable, o.valid, horizon);
    if (!eligible.length) geometry.push({ kind: 'noValidWindow', item: o.item.id });
    else if (o.item.divisibility.kind === 'atomic') {
      if (!splitAtMidnight(eligible).some((w) => usableMinutes(w) >= o.minutes)) geometry.push({ kind: 'atomicWorkCannotFit', item: o.item.id });
    } else if (o.item.divisibility.kind === 'divisible') {
      if (splitAtMidnight(eligible).reduce((n, w) => n + usableMinutes(w), 0) < o.minutes) {
        geometry.push({ kind: 'allocationAmountCannotBeFullyPlaced', item: o.item.id });
      }
    } else if (!piecePackings(o.minutes, splitAtMidnight(eligible)).length) {
      geometry.push({ kind: 'allocationAmountCannotBeFullyPlaced', item: o.item.id });
    }
  }
  const capacityBlocks = resources.blocks;
  const movable = ctx.request ? [] : capacityBlocks.filter((b) => b.policy === 'movable');
  const movableIds = new Set(movable.map((b) => b.id));
  const movableOverlaps = [];
  capacityBlocks.forEach((b, k) => {
    for (const other of capacityBlocks.slice(k + 1)) {
      if (!overlaps(b.interval, other.interval)) continue;
      const set = [b.id, other.id].filter((id) => movableIds.has(id));
      if (set.length) movableOverlaps.push(set);
    }
  });
  for (const b of movable) if (resources.blocking.some((r) => overlaps(b.interval, r))) movableOverlaps.push([b.id]);
  const unplaceable = movable.filter((b) => b.routine && b.constraint.kind === 'window' && hasNoLegalPlacement(ctx, b));
  const cancellations = new Map(mayRest(ctx, unplaceable)
    ? unplaceable.map((b) => [b.id, { block: b.id, routine: b.routine, before: b.interval, plan: b.plan, week: b.week }]) : []);
  return {
    ctx, plan, planKey, items, horizon, earliest: roundUp(ctx.now), allocatable: resources.allocatable,
    nonAllocatable: resources.nonAllocatable, flexible: resources.flexible, protectedMinutes: resources.protectedMinutes,
    capacityBlocks, movable, movableOverlaps, cancellations, obligations, longestFirst: false,
    preparationFailures: uniqueFailures(failures), geometryFailures: uniqueFailures(geometry),
    totalMinutes: obligations.reduce((n, o) => n + o.minutes, 0),
  };
}

function ordered(raw, longestFirst) {
  const byItem = new Map();
  for (const o of raw) { if (!byItem.has(o.item.id)) byItem.set(o.item.id, []); byItem.get(o.item.id).push(o); }
  const scarcity = (list) => [list[0].valid.reduce((n, w) => n + lengthOf(w), 0), list[0].valid.length,
    list[0].valid.length ? Math.max(...list[0].valid.map((w) => w.end)) : 0];
  const total = (list) => list.reduce((n, o) => n + o.minutes, 0);
  const ids = [...byItem.keys()].sort((a, b) => {
    const left = byItem.get(a), right = byItem.get(b);
    if (longestFirst) return total(right) - total(left) || cmp(a, b);
    const l = scarcity(left), r = scarcity(right);
    return l[0] - r[0] || l[1] - r[1] || l[2] - r[2] || cmp(a, b);
  });
  return ids.flatMap((id) => byItem.get(id).sort((a, b) => TIERS[b.grant.tier].rank - TIERS[a.grant.tier].rank || cmp(a.grantKey, b.grantKey)));
}

function longestWorkFirst(input) {
  const copy = { ...input, obligations: ordered(input.obligations, true), longestFirst: true };
  const windows = [];
  const remaining = new Map();
  const table = new Array(copy.obligations.length + 1).fill(null).map(() => []);
  for (let index = copy.obligations.length - 1; index >= 0; index--) {
    const o = copy.obligations[index];
    if (o.routine) {
      let window = windows.findIndex((w) => key(w) === key(o.valid));
      if (window < 0) { window = windows.length; windows.push(o.valid); }
      remaining.set(o.routine, { routine: o.routine, count: (remaining.get(o.routine)?.count ?? 0) + 1, minutes: o.minutes, window });
    }
    table[index] = [...remaining.values()].map((r) => ({ ...r }));
  }
  copy.routineWeeksFrom = table;
  copy.routineWindows = windows;
  return copy;
}

const uniqueFailures = (list) => {
  const map = new Map(list.map((f) => [failureText(f), f]));
  return [...map.keys()].sort().map((k) => map.get(k));
};
export const failureText = (f) => `${f.kind}(${[f.item, ...(f.items ?? []), f.minutes, f.required, f.available, ...(f.blocks ?? [])]
  .filter((v) => v != null).join(',')})`;

// ---- search

function newBudget(stopsAtFirst = false) { return { explored: 0, limitReached: false, cut: false, stopsAtFirst }; }
function consume(budget) {
  if (budget.explored >= MAX_STATES) { budget.limitReached = true; return false; }
  budget.explored++;
  return true;
}

const cloneSearch = (s) => ({ ...s, free: s.free, routineDays: new Map([...s.routineDays].map(([k, v]) => [k, [...v]])),
  settled: [...s.settled], latestDayEnd: new Map(s.latestDayEnd), candidates: [...s.candidates], changes: [...s.changes],
  cancellations: [...s.cancellations], completion: new Map(s.completion) });

const keepsFlexible = (s, protections) => !protections.length || !flexibleViolations(protections, s.settled).length;
const touchedProtections = (input, intervals) => input.flexible.filter((p) => intervals.some((i) => overlaps(i, iv(p.start, p.end))));

function releaseSubsets(count) {
  if (!count) return [[]];
  const result = [[]];
  for (let cursor = 0; cursor < result.length && result.length < MAX_STATES; cursor++) {
    const subset = result[cursor];
    for (let v = (subset.at(-1) ?? -1) + 1; v < count; v++) {
      result.push([...subset, v]);
      if (result.length >= MAX_STATES) break;
    }
  }
  return result;
}

function search(input, subsets, budget) {
  const drafts = [];
  for (const subset of subsets) {
    if (budget.limitReached || drafts.length >= MAX_CANDIDATES) { budget.limitReached = true; break; }
    const released = new Set(subset.map((k) => input.movable[k].id));
    const fixed = input.capacityBlocks.filter((b) => !released.has(b.id)).map((b) => b.interval);
    const root = { free: subtract(fixed, input.allocatable, input.horizon), routineDays: reservedDays(input.ctx),
      settled: [...fixed, ...input.nonAllocatable], latestDayEnd: new Map(), candidates: [], changes: [], cancellations: [], completion: new Map() };
    if (!keepsFlexible(root, input.flexible)) { budget.cut = true; continue; }
    const results = [];
    placeObligations(input, 0, root, input.movable.filter((b) => released.has(b.id)), budget, results);
    for (const state of results) {
      drafts.push(makeDraft(input, state));
      if (drafts.length >= MAX_CANDIDATES) { budget.limitReached = true; break; }
    }
  }
  return drafts;
}

function routinesHaveDates(input, index, state) {
  const days = input.ctx.routineDays.days.map((d) => d.interval);
  if (!days.length) return true;
  const longest = [];
  for (const remaining of input.routineWeeksFrom[index]) {
    const taken = state.routineDays.get(remaining.routine) ?? [];
    const earliest = state.latestDayEnd.get(remaining.routine);
    let open = 0;
    days.forEach((day, k) => {
      if (taken.some((t) => same(t, day)) || (earliest != null && day.start < earliest)) return;
      if (!longest[remaining.window]) {
        const eligible = eligibleFree(state.free, input.routineWindows[remaining.window], input.horizon, input.earliest);
        longest[remaining.window] = days.map((d) => Math.max(-Infinity, ...eligible.map((w) => {
          const start = roundUp(Math.max(w.start, d.start)), end = Math.min(w.end, d.end);
          return start < end ? Math.floor(end - start + 1e-9) : -Infinity;
        })));
      }
      if (longest[remaining.window][k] >= remaining.minutes) open++;
    });
    if (open < remaining.count) return false;
  }
  return true;
}

function placeObligations(input, index, state, released, budget, results) {
  if (budget.limitReached || results.length >= MAX_CANDIDATES) { budget.limitReached = true; return; }
  if (index >= input.obligations.length) { rehome(input, released, 0, state, budget, results); return; }
  if (input.longestFirst && !routinesHaveDates(input, index, state)) return;
  const o = input.obligations[index];
  let eligible = eligibleFree(state.free, o.valid, input.horizon, input.earliest);
  if (o.routine && state.routineDays.has(o.routine)) eligible = subtract(state.routineDays.get(o.routine), eligible, input.horizon);
  if (input.longestFirst && o.routine && state.latestDayEnd.has(o.routine)) {
    eligible = subtract([iv(input.horizon.start, state.latestDayEnd.get(o.routine))], eligible, input.horizon);
  }
  for (const packing of packingsFor(o.item, o.minutes, eligible)) {
    if (budget.stopsAtFirst && results.length) return;
    if (!consume(budget)) return;
    const next = cloneSearch(state);
    next.candidates.push(...candidatesOf(input, o, packing));
    next.free = subtract(packing, next.free, input.horizon);
    const end = Math.max(...packing.map((p) => p.end));
    next.completion.set(o.item.id, Math.max(next.completion.get(o.item.id) ?? end, end));
    if (o.routine) {
      const list = next.routineDays.get(o.routine) ?? [];
      for (const p of packing) { const d = dayOf(input.ctx, p.start); if (d) list.push(d); }
      next.routineDays.set(o.routine, list);
      if (input.longestFirst) { const d = dayOf(input.ctx, packing.at(-1).start); if (d) next.latestDayEnd.set(o.routine, d.end); }
    }
    const touched = touchedProtections(input, packing);
    if (touched.length) {
      next.settled.push(...packing);
      if (!keepsFlexible(next, touched)) { budget.cut = true; continue; }
    }
    placeObligations(input, index + 1, next, released, budget, results);
  }
}

function rehome(input, blocks, index, state, budget, results) {
  if (budget.limitReached || results.length >= MAX_CANDIDATES) { budget.limitReached = true; return; }
  if (index >= blocks.length) {
    const moved = new Map(state.changes.map((c) => [c.block, c.after]));
    const dropped = new Set(state.cancellations.map((c) => c.block));
    const existing = input.capacityBlocks.filter((b) => !dropped.has(b.id)).map((b) => moved.get(b.id) ?? b.interval);
    if (!flexibleViolations(input.flexible, [...state.candidates.map((c) => c.interval), ...existing, ...input.nonAllocatable]).length) {
      results.push(state);
    }
    return;
  }
  const block = blocks[index];
  const options = destinations(input.ctx, block, state.free, state.routineDays, input.earliest);
  if (!options.length && input.cancellations.has(block.id)) {
    if (!consume(budget)) return;
    const next = cloneSearch(state);
    next.cancellations.push(input.cancellations.get(block.id));
    rehome(input, blocks, index + 1, next, budget, results);
    return;
  }
  for (const destination of options) {
    if (!consume(budget)) return;
    const next = cloneSearch(state);
    next.free = subtract([destination], next.free, input.horizon);
    if (!same(destination, block.interval)) {
      next.changes.push({ block: block.id, before: block.interval, after: destination, cost: block.cost, plan: block.plan, week: block.week });
      const d = block.routine ? dayOf(input.ctx, destination.start) : null;
      if (d) next.routineDays.set(block.routine, [...(next.routineDays.get(block.routine) ?? []), d]);
    }
    const touched = touchedProtections(input, [destination]);
    if (touched.length) {
      next.settled.push(destination);
      if (!keepsFlexible(next, touched)) { budget.cut = true; continue; }
    }
    rehome(input, blocks, index + 1, next, budget, results);
  }
}

function candidatesOf(input, o, packing) {
  const reasons = [...o.grant.reasons, ...(o.item.constraint.kind === 'window' ? ['usesScarceExecutionWindow', 'preservesCriticalWindow'] : []),
    ...(o.estimate.confidence === 'low' || o.estimate.confidence == null ? ['compensatesForLowEstimateConfidence'] : [])];
  const unique = [...new Set(reasons)].sort();
  return packing.map((interval) => ({ commitment: o.grant.commitment, item: o.item.id, grantKey: o.grantKey,
    amount: o.grant.amount.unit === 'duration' ? { unit: 'duration', value: lengthOf(interval) } : { unit: 'occurrences', value: 1 },
    interval, tier: o.grant.tier, reasons: unique }));
}

export const candidateOrder = (a, b) => a.interval.start - b.interval.start || a.interval.end - b.interval.end || cmp(a.item, b.item)
  || cmp(a.grantKey, b.grantKey);
const changeOrder = (a, b) => a.before.start - b.before.start || a.before.end - b.before.end || cmp(a.block, b.block);
const cancellationOrder = (a, b) => a.before.start - b.before.start || a.before.end - b.before.end || cmp(a.routine, b.routine)
  || cmp(a.block, b.block);

function makeDraft(input, state) {
  const candidates = [...state.candidates].sort(candidateOrder);
  const changes = [...state.changes].sort(changeOrder);
  return { plan: input.plan, planKey: input.planKey, candidates, changes, cancellations: [...state.cancellations].sort(cancellationOrder),
    quality: qualityOf(input, candidates, changes) };
}

function qualityOf(input, candidates, changes) {
  let critical = 0, alternatives = 0, tight = 0, lowTight = 0;
  for (const item of input.items.values()) {
    const placed = candidates.filter((c) => c.item === item.id);
    if (!placed.length) continue;
    const valid = validIntervals(item, input.horizon);
    const touched = valid.filter((w) => placed.some((c) => overlaps(c.interval, w))).length;
    alternatives += Math.max(0, valid.length - touched);
    if (item.constraint.kind === 'window') critical += touched;
    if (placed.some((c) => valid.some((w) => w.end === c.interval.end) || input.allocatable.some((w) => w.end === c.interval.end))) {
      tight++;
      const confidence = input.ctx.estimates.get(item.id)?.confidence;
      if (confidence === 'low' || confidence == null) lowTight++;
    }
  }
  return { critical, alternatives, lowTight, tight, changeCount: changes.length,
    costs: { low: changes.filter((c) => c.cost === 'low').length, medium: changes.filter((c) => c.cost === 'medium').length, high: 0 } };
}

/** One draft per distinct layout (canonicalDrafts), in a fixed order. */
export const draftKey = (d) => [d.candidates.map((c) => `${c.item}@${c.interval.start}-${c.interval.end}`).join(','),
  d.changes.map((c) => `${c.block}>${c.after.start}-${c.after.end}`).join(','), d.cancellations.map((c) => c.block).join(',')].join('|');

function canonical(drafts) {
  const map = new Map(drafts.map((d) => [draftKey(d), d]));
  return [...map.keys()].sort().map((k) => map.get(k));
}

export function placePlan(ctx, plan, { longestFirst = false } = {}) {
  let input = inputOf(ctx, plan);
  if (input.preparationFailures.length) return { drafts: [], failures: input.preparationFailures, limitReached: false };
  const subsets = releaseSubsets(input.movable.length).filter((subset) => {
    const released = new Set(subset.map((k) => input.movable[k].id));
    return input.movableOverlaps.every((set) => set.some((id) => released.has(id)));
  });
  let budget = newBudget();
  let drafts = longestFirst ? [] : search(input, subsets, budget);
  if (!drafts.length && (budget.limitReached || budget.cut || longestFirst)) {
    budget = newBudget();
    input = longestWorkFirst(input);
    drafts = search(input, subsets, budget);
  }
  drafts = canonical(drafts);
  let failures = [];
  if (!drafts.length) {
    failures = [...input.geometryFailures];
    if (input.protectedMinutes > 0) failures.push({ kind: 'protectedTimeRequired', minutes: input.totalMinutes });
    const flexible = Math.max(0, ...input.flexible.map((p) => p.required));
    if (flexible > 0) failures.push({ kind: 'protectedTimeRequired', minutes: flexible });
    if (!failures.length && input.obligations.length) failures.push({ kind: 'allocationAmountCannotBeFullyPlaced', item: input.obligations[0].item.id });
  }
  if (budget.limitReached) failures.push({ kind: 'searchLimitReached', minutes: budget.explored });
  return { drafts, failures: uniqueFailures(failures), limitReached: budget.limitReached };
}

/** Keeps each layout's placements of this plan and places only the rest, first fit only (placeInFreeTime). */
export function placeInFreeTime(ctx, layouts, plan) {
  const input = inputOf(ctx, plan);
  if (input.preparationFailures.length) return [];
  const out = [];
  for (const layout of layouts) {
    const held = new Map();
    for (const c of layout.candidates) {
      const k = `${c.item}|${c.tier}`;
      if (!held.has(k)) held.set(k, []);
      held.get(k).push(c);
    }
    const kept = [], open = [];
    let broken = false;
    for (const o of input.obligations) {
      const k = `${o.item.id}|${o.grant.tier}`;
      const list = held.get(k);
      if (!list) { open.push(o); continue; }
      held.delete(k);
      if (list.reduce((n, c) => n + lengthOf(c.interval), 0) !== o.minutes) { broken = true; break; }
      kept.push(...list.map((c) => ({ ...c, grantKey: o.grantKey })));
    }
    if (broken || held.size) continue;
    const moved = new Map(layout.changes.map((c) => [c.block, c.after]));
    const dropped = new Set(layout.cancellations.map((c) => c.block));
    const blocks = input.capacityBlocks.filter((b) => !dropped.has(b.id));
    const occupied = [...blocks.map((b) => moved.get(b.id) ?? b.interval), ...kept.map((c) => c.interval)];
    const routineDays = reservedDays(ctx);
    const addDay = (routine, minute) => { const d = dayOf(ctx, minute); if (d) routineDays.set(routine, [...(routineDays.get(routine) ?? []), d]); };
    for (const b of blocks) if (b.routine && moved.has(b.id)) addDay(b.routine, moved.get(b.id).start);
    const state = { free: subtract(occupied, input.allocatable, input.horizon), routineDays, settled: [...occupied, ...input.nonAllocatable],
      latestDayEnd: new Map(), candidates: kept, changes: [...layout.changes], cancellations: [...layout.cancellations], completion: new Map() };
    for (const c of kept) {
      const item = input.items.get(c.item);
      if (item?.kind === 'routine') addDay(item.routine, c.interval.start);
      state.completion.set(c.item, Math.max(state.completion.get(c.item) ?? c.interval.end, c.interval.end));
    }
    const budget = newBudget(true);
    const results = [];
    placeObligations({ ...input, obligations: open }, 0, state, [], budget, results);
    if (results.length) out.push(makeDraft({ ...input, obligations: open }, results[0]));
  }
  return out;
}

