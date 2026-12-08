import { addDays, dateKey, daysBetween, keyDate, mondayOf } from './time.js';

export function stepDate(date, mode, count) {
  if (mode === 'day' || mode === 'week') return addDays(date, count * (mode === 'week' ? 7 : 1));
  const cursor = keyDate(date);
  const day = cursor.getDate();
  cursor.setDate(1);
  cursor.setMonth(cursor.getMonth() + count * (mode === 'year' ? 12 : 1));
  const last = new Date(cursor.getFullYear(), cursor.getMonth() + 1, 0).getDate();
  cursor.setDate(Math.min(day, last));
  return dateKey(cursor);
}

export function monthWeeks(month) {
  const weeks = [];
  for (let week = mondayOf(`${month}-01`); week.slice(0, 7) <= month; week = addDays(week, 7)) weeks.push(week);
  return weeks;
}

// A memo occupies one lane across all its days. Rank by its full length, even when clipped to a week.
export function memoLayout(memos, week) {
  const last = addDays(week, 6);
  const active = memos.filter((m) => m.start <= last && m.end >= week)
    .sort((a, b) => daysBetween(b.start, b.end) - daysBetween(a.start, a.end) || a.start.localeCompare(b.start) || a.id.localeCompare(b.id));
  const occupied = [Array(7).fill(false), Array(7).fill(false)];
  const hidden = Array(7).fill(0);
  const bars = [];
  for (const memo of active) {
    const start = Math.max(0, daysBetween(week, memo.start));
    const end = Math.min(6, daysBetween(week, memo.end));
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
