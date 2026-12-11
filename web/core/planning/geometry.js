// Interval arithmetic and block packings of the iOS planning engine (PlanningIntervalNormalizer.swift,
// PlacementSearch.swift). An interval is { start, end }, half open, in minutes from the planning anchor (the Monday
// 00:00 of the week holding "now"); only "now" may carry a fraction of a minute. Pure, no stored data.

import { DAY } from '../time.js';

export const GRID = 15;
/** TaskPieces: a piece is at least 30 minutes, in 15-minute steps; a task of an hour or more may go in pieces. */
export const PIECE_MINIMUM = 30;
export const PIECE_UNIT = 15;
const PACKINGS_PER_DIRECTION = 24;

export const iv = (start, end) => ({ start, end });
export const same = (a, b) => a.start === b.start && a.end === b.end;
export const overlaps = (a, b) => a.start < b.end && a.end > b.start;
export const contains = (outer, inner) => outer.start <= inner.start && outer.end >= inner.end;
/** Whole minutes of an interval (Swift durationMinutes). */
export const lengthOf = (i) => Math.floor(i.end - i.start + 1e-9);
export const byStart = (a, b) => a.start - b.start || a.end - b.end;
export const listOrder = (a, b) => {
  for (let i = 0; i < Math.min(a.length, b.length); i++) if (!same(a[i], b[i])) return byStart(a[i], b[i]);
  return a.length - b.length;
};

export const roundUp = (m) => Math.ceil(m / GRID - 1e-9) * GRID;
export const roundDown = (m) => Math.floor(m / GRID + 1e-9) * GRID;

export function clip(i, h) {
  const start = Math.max(i.start, h.start), end = Math.min(i.end, h.end);
  return start < end ? iv(start, end) : null;
}

/** Clipped to the horizon, sorted, touching and overlapping ones merged. */
export function normalize(list, horizon) {
  const sorted = list.map((i) => clip(i, horizon)).filter(Boolean).sort(byStart);
  const out = [];
  for (const i of sorted) {
    const last = out.at(-1);
    if (last && i.start <= last.end) last.end = Math.max(last.end, i.end);
    else out.push({ ...i });
  }
  return out;
}

export function subtract(occupied, from, horizon) {
  const free = normalize(from, horizon), taken = normalize(occupied, horizon);
  const out = [];
  let k = 0;
  for (const window of free) {
    let cursor = window.start;
    while (k < taken.length && taken[k].end <= cursor) k++;
    for (let j = k; j < taken.length && taken[j].start < window.end; j++) {
      if (cursor < taken[j].start) out.push(iv(cursor, Math.min(taken[j].start, window.end)));
      cursor = Math.max(cursor, taken[j].end);
      if (cursor >= window.end) break;
    }
    if (cursor < window.end) out.push(iv(cursor, window.end));
  }
  return out;
}

export function intersections(a, b, horizon) {
  const left = normalize(a, horizon), right = normalize(b, horizon);
  const out = [];
  let i = 0, j = 0;
  while (i < left.length && j < right.length) {
    const start = Math.max(left[i].start, right[j].start), end = Math.min(left[i].end, right[j].end);
    if (start < end) out.push(iv(start, end));
    if (left[i].end < right[j].end) i++; else j++;
  }
  return out;
}

export const totalMinutes = (list) => list.reduce((n, i) => n + lengthOf(i), 0);

/** Windows cut at each midnight: a web plan lives inside one day, so nothing is packed across one. */
export function splitAtMidnight(list) {
  const out = [];
  for (const i of list) {
    let start = i.start;
    while (start < i.end) {
      const end = Math.min(i.end, (Math.floor(start / DAY) + 1) * DAY);
      out.push(iv(start, end));
      start = end;
    }
  }
  return out;
}

/** Free time inside the valid windows, from `notBefore` on (PlacementIntervalGeometry.eligibleFreeIntervals). */
export function eligibleFree(free, valid, horizon, notBefore = null) {
  const out = intersections(free, valid, horizon);
  if (notBefore == null) return out;
  return out.map((i) => iv(Math.max(i.start, notBefore), i.end)).filter((i) => i.start < i.end);
}

// ---- the quarter-hour grid (PlacementGrid)

export function usableMinutes(window) {
  const start = roundUp(window.start);
  return start < window.end ? Math.floor(window.end - start + 1e-9) : 0;
}

export function earliest(minutes, window) {
  const start = roundUp(window.start);
  return minutes > 0 && start + minutes <= window.end ? iv(start, start + minutes) : null;
}

export function latest(minutes, window) {
  const start = roundDown(window.end - minutes);
  return minutes > 0 && start >= window.start ? iv(start, start + minutes) : null;
}

function unique(list) {
  const seen = new Set();
  return list.filter((i) => { const k = `${i.start}:${i.end}`; return !seen.has(k) && seen.add(k); });
}

// ---- packings (PlacementPackingGenerator): each is a list of intervals that together hold the work

/** One block: the earliest and the latest place in each window. */
export function atomicPackings(minutes, windows) {
  if (minutes <= 0) return [];
  const out = [];
  for (const w of windows) {
    const a = earliest(minutes, w), z = latest(minutes, w);
    if (a && z) out.push(a, z);
  }
  return unique(out).sort(byStart).map((i) => [i]);
}

/** A task of an hour or more: whole where it fits, else pieces of 30 minutes or more in 15-minute steps. */
export function piecePackings(total, windows) {
  const whole = atomicPackings(total, windows);
  if (whole.length || total < 2 * PIECE_MINIMUM) return whole;
  const sorted = [...windows].sort(byStart);
  const largest = [...sorted].sort((a, b) => usableMinutes(b) - usableMinutes(a) || byStart(a, b));
  const out = [];
  for (const [order, atEnd] of [[largest, false], [sorted, false], [[...sorted].reverse(), true]]) {
    const packing = fill(total, order, atEnd);
    if (packing && !out.some((p) => listOrder(p, packing) === 0)) out.push(packing);
  }
  return out;
}

function fill(total, windows, atEnd) {
  let remaining = total;
  const pieces = [];
  for (const w of windows) {
    if (remaining <= 0) break;
    const usable = usableMinutes(w);
    let piece = remaining;
    if (remaining > usable) {
      piece = Math.floor(usable / PIECE_UNIT) * PIECE_UNIT;
      if (remaining - piece < PIECE_MINIMUM) piece = Math.floor((remaining - PIECE_MINIMUM) / PIECE_UNIT) * PIECE_UNIT;
      if (piece < PIECE_MINIMUM) continue;
    }
    const place = atEnd ? latest(piece, w) : earliest(piece, w);
    if (!place) continue;
    pieces.push(place);
    remaining -= piece;
  }
  return remaining === 0 ? pieces.sort(byStart) : null;
}

/** Work that may split anywhere into chunks of at least `chunk` minutes, packed from the start and from the end. */
export function divisiblePackings(total, chunk, windows) {
  if (total <= 0 || chunk <= 0) return [];
  const out = [];
  for (const direction of ['earliest', 'latest']) {
    const ordered = direction === 'earliest' ? windows : [...windows].reverse();
    const found = [];
    build(ordered, 0, total, chunk, direction, [], found);
    out.push(...found.slice(0, PACKINGS_PER_DIRECTION));
  }
  const keyed = new Map(out.map((p) => { const s = [...p].sort(byStart); return [s.map((i) => `${i.start}:${i.end}`).join('|'), s]; }));
  return [...keyed.values()].sort(listOrder);
}

function build(windows, index, remaining, chunk, direction, current, found) {
  if (found.length >= PACKINGS_PER_DIRECTION) return;
  if (remaining === 0) { found.push(current); return; }
  if (index >= windows.length) return;
  const future = windows.slice(index + 1).reduce((n, w) => n + usableMinutes(w), 0);
  const window = windows[index];
  const usable = usableMinutes(window);
  const available = Math.min(usable, remaining);
  const sizes = new Set();
  if (available >= chunk) {
    sizes.add(available);
    sizes.add(chunk);
    if (remaining <= usable) sizes.add(remaining);
    const neededHere = remaining - future;
    if (neededHere >= chunk && neededHere <= available) sizes.add(neededHere);
    const leaveOne = remaining - chunk;
    if (leaveOne >= chunk && leaveOne <= available) sizes.add(leaveOne);
  }
  for (const size of [...sizes].sort((a, b) => b - a)) {
    const place = direction === 'earliest' ? earliest(size, window) : latest(size, window);
    if (place) build(windows, index + 1, remaining - size, chunk, direction, [...current, place], found);
  }
  build(windows, index + 1, remaining, chunk, direction, current, found);
}
