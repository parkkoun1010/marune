// 예상 시간 고치기 (RF-03), on the iOS app's rule (DurationCalibrationPolicy): three or more 완료 with the minutes the
// user entered, all within max(15분, a quarter of their median) of the median, and a current length outside that band,
// suggest the median. Only routines get suggestions: a 할 일's pieces add up to one sample, so it never has three
// (박건, 2026-11-26). The web keeps every length on the 15-minute grid, so the suggestion is the median to the nearest
// quarter hour.

import { duration } from '../../../core/time.js';

export const MIN_SAMPLES = 3;

/** Median of whole minutes; for an even count the lower middle plus half the gap, rounded down. */
export function median(values) {
  const v = [...values].sort((a, b) => a - b);
  const mid = Math.floor(v.length / 2);
  return v.length % 2 ? v[mid] : v[mid - 1] + Math.floor((v[mid] - v[mid - 1]) / 2);
}

/**
 * What the samples say about `current` minutes: { status, samples, median, suggested }. status is 'more' (fewer than
 * three), 'uneven' (one is outside the band), 'same' (the current length is inside it), or 'suggest'.
 */
export function evaluate(current, samples) {
  if (samples.length < MIN_SAMPLES) return { status: 'more', samples, median: null, suggested: null };
  const mid = median(samples);
  const band = Math.max(15, Math.floor(mid / 4));
  if (samples.some((s) => Math.abs(s - mid) > band)) return { status: 'uneven', samples, median: mid, suggested: null };
  const suggested = Math.max(15, Math.round(mid / 15) * 15);
  if (Math.abs(current - mid) <= band || suggested === current) return { status: 'same', samples, median: mid, suggested: null };
  return { status: 'suggest', samples, median: mid, suggested };
}

/** A routine's current length: its 한 회 시간, else the length most of its 보통 주 slots have. */
export function routineMinutes(data, routine) {
  if (routine.minutes) return routine.minutes;
  const lengths = data.slots.filter((s) => s.item === routine.key).map((s) => s.end - s.start);
  if (!lengths.length) return null;
  const count = new Map();
  for (const l of lengths) count.set(l, (count.get(l) ?? 0) + 1);
  return [...count].sort((a, b) => b[1] - a[1] || a[0] - b[0])[0][0];
}

/** The 완료 minutes the user entered for a routine, newest first: one sample per block. */
export function routineSamples(data, key) {
  return data.records.filter((r) => r.item === key && r.status === 'done' && r.minutes > 0)
    .sort((a, b) => (a.start < b.start ? 1 : -1)).map((r) => r.minutes);
}

/** Calibration rows for the routines named in `keys` (those Reflect's 항목별 lists), in that order. */
export function calibrations(data, keys) {
  const out = [];
  for (const key of keys) {
    const routine = data.routines.find((r) => r.key === key);
    if (!routine) continue;
    const current = routineMinutes(data, routine);
    if (!current) continue;
    out.push({ key, title: routine.title, current, archived: routine.archived, ...evaluate(current, routineSamples(data, key)) });
  }
  return out;
}

/**
 * The patch that applies a suggestion: the routine's 한 회 시간, and each of its 보통 주 slots that had the old length
 * when the new one fits its day (no other slot in the way, not past 24:00). Slots given another length stay.
 * Returns { patch, slotsChanged, slotsKept }.
 */
export function applyPatch(data, routine, current, suggested) {
  const changed = [];
  let kept = 0;
  for (const s of data.slots) {
    if (s.item !== routine.key || s.end - s.start !== current) continue;
    const end = s.start + suggested;
    const blocked = end > 1440 || data.slots.some((o) => o.id !== s.id && o.days.some((d) => s.days.includes(d)) && o.start < end && s.start < o.end);
    if (blocked) kept += 1;
    else changed.push({ ...s, end });
  }
  return {
    patch: { put: { routines: [{ ...routine, minutes: suggested }], ...(changed.length ? { slots: changed } : {}) } },
    slotsChanged: changed.length,
    slotsKept: kept,
    summary: `${routine.title} 한 회 시간을 ${duration(suggested)}으로 변경`,
  };
}
