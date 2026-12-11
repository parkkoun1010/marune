import { addDays, daysBetween, mondayOf } from './time.js';

export function monthWeeks(month) {
  const weeks = [];
  for (let week = mondayOf(`${month}-01`); week.slice(0, 7) <= month; week = addDays(week, 7)) weeks.push(week);
  return weeks;
}

/** A memo moved `days` whole days, as a long press and drag on 월 moves it; its length stays. */
export function shiftMemo(memo, days) {
  return { ...memo, start: addDays(memo.start, days), end: addDays(memo.end, days) };
}

// A memo occupies one lane across all its days. Rank by its full length, even when clipped to a week, or to the
// `count` days from `week` that 주 scrolls through.
export function memoLayout(memos, week, count = 7) {
  const last = addDays(week, count - 1);
  const active = memos.filter((m) => m.start <= last && m.end >= week)
    .sort((a, b) => daysBetween(b.start, b.end) - daysBetween(a.start, a.end) || a.start.localeCompare(b.start) || a.id.localeCompare(b.id));
  const occupied = [Array(count).fill(false), Array(count).fill(false)];
  const hidden = Array(count).fill(0);
  const bars = [];
  for (const memo of active) {
    const start = Math.max(0, daysBetween(week, memo.start));
    const end = Math.min(count - 1, daysBetween(week, memo.end));
    const lane = occupied.findIndex((row) => !row.slice(start, end + 1).some(Boolean));
    if (lane < 0) {
      for (let day = start; day <= end; day++) hidden[day]++;
      continue;
    }
    occupied[lane].fill(true, start, end + 1);
    bars.push({ memo, lane, start, end });
  }
  return { bars, hidden };
}
