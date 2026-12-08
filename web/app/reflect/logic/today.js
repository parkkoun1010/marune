// Today (NW-02, NW-03, RP-05): a day's plans and 일정 by time (core dayItems) with its 보호 일정 and 메모, where 지금
// falls, what runs now and what comes next, how each block ended, and the time a 일부 or 못 함 left over. Pure.

import { itemOf, recordId } from '../../../core/model.js';
import { addDays, daysBetween, mondayOf } from '../../../core/time.js';
import { dayItems, lifePieces } from '../../../core/week.js';

const minutesBetween = (a, b) => Math.round((Date.parse(b) - Date.parse(a)) / 60000);
const at = (date, minute) => `${date}T${String(Math.trunc(minute / 60)).padStart(2, '0')}:${String(minute % 60).padStart(2, '0')}`;

/** How a block stands at `nowStamp`: its record's status, else 'unknown' once it ended, else 'scheduled'. */
export function stateOf(record, end, nowStamp) {
  return record ? record.status : end <= nowStamp ? 'unknown' : 'scheduled';
}

/**
 * The time a record left unused on a 할 일 or 프로젝트 block, for 다시 잡기 (RP-05): the plan minus the 일부 minutes, or
 * all of it for 못 함. None for a routine (a missed one is not owed), an 일정, or 완료.
 */
export function unusedMinutes(row) {
  if (row.type !== 'plan' || !row.record || row.itemKind === 'routine') return 0;
  if (row.record.status === 'missed') return row.minutes;
  if (row.record.status === 'partial') return Math.max(0, row.minutes - (row.record.minutes ?? 0));
  return 0;
}

/** The plans and 일정 of `date` as Today's rows, with their records. */
export function blockRows(data, date, nowStamp) {
  const records = new Map(data.records.map((r) => [r.id, r]));
  return dayItems(data, date).map((it) => {
    const ref = { kind: it.kind === 'plan' ? 'block' : 'event', id: it.id };
    const record = records.get(recordId(ref)) ?? null;
    const row = {
      type: it.kind, id: it.id, ref, title: it.title, category: it.category, item: it.item, start: it.start, end: it.end,
      minutes: minutesBetween(it.start, it.end), record, state: stateOf(record, it.end, nowStamp),
      running: it.start <= nowStamp && nowStamp < it.end, recordable: it.start <= nowStamp,
      itemKind: it.kind === 'plan' ? kindOf(data, it.item) : 'event', location: it.event?.location ?? '',
    };
    row.unused = unusedMinutes(row);
    return row;
  });
}

function kindOf(data, key) {
  if (data.routines.some((r) => r.key === key)) return 'routine';
  if (data.projects.some((p) => p.key === key)) return 'project';
  return 'task';
}

/** The day's plans an 일정 pushed out (빠진 계획): reality changed the plan there (NW-04). */
export function pushedRows(data, date) {
  const week = mondayOf(date);
  const day = daysBetween(week, date);
  const doc = data.weeks.find((w) => w.week === week);
  const out = [];
  for (const p of doc?.plans ?? []) {
    if (p.day !== day || p.state !== 'pushed') continue;
    const found = itemOf(data, p.item);
    if (!found) continue;
    out.push({
      type: 'pushed', id: p.id, title: found.item.title, start: at(date, p.start),
      end: p.end >= 1440 ? `${addDays(date, 1)}T00:00` : at(date, p.end), by: data.events.find((e) => e.id === p.by)?.title ?? null,
    });
  }
  return out;
}

/**
 * One day for Today: memos, rows by time (blocks, 빠진 계획, and 보호 일정), the free time of 30분 or more before a row,
 * where 지금 goes (before the first row that has not ended, as MaruneNowTimelineMarker), and what runs now and comes next.
 */
export function dayModel(data, date, nowStamp) {
  const week = mondayOf(date);
  const day = daysBetween(week, date);
  const life = lifePieces(data, week).filter((f) => f.day === day)
    .map((f) => ({ type: 'life', id: f.id, title: f.title, start: at(date, f.start), end: f.end >= 1440 ? `${addDays(date, 1)}T00:00` : at(date, f.end) }));
  const blocks = blockRows(data, date, nowStamp);
  const rows = [...blocks, ...pushedRows(data, date), ...life].sort((a, b) => (a.start < b.start ? -1 : a.start > b.start ? 1 : a.end < b.end ? -1 : a.end > b.end ? 1 : a.type === 'life' ? 1 : -1));
  let latest = null;
  for (const r of rows) {
    r.gapBefore = latest && minutesBetween(latest, r.start) >= 30 ? minutesBetween(latest, r.start) : 0;
    if (!latest || r.end > latest) latest = r.end;
  }
  const isToday = nowStamp.slice(0, 10) === date;
  const firstOpen = rows.findIndex((r) => r.end > nowStamp);
  const memos = data.memos.filter((m) => m.start <= date && date <= m.end);
  return {
    date, isToday, memos, rows,
    marker: isToday && rows.length ? (firstOpen < 0 ? rows.length : firstOpen) : null,
    current: isToday ? blocks.filter((r) => r.running) : [],
    next: isToday ? blocks.find((r) => r.start > nowStamp) ?? null : null,
  };
}

/** Blocks of the `days` days before `date` that ended with no record, the latest day first: [{ date, rows }]. */
export function waiting(data, date, nowStamp, days = 7) {
  const out = [];
  for (let i = 1; i <= days; i++) {
    const d = addDays(date, -i);
    const rows = blockRows(data, d, nowStamp).filter((r) => r.state === 'unknown');
    if (rows.length) out.push({ date: d, rows });
  }
  return out;
}
