// Today (NW-02, NW-03, RP-05): a day's plans and 일정 by time (core dayItems) with its 보호 일정 and 메모, where 지금
// falls, what runs now, how each block ended, the time a 일부 or 못 함 left over, and how a row reads and draws (T14,
// as iOS's MaruneTodayFlowRow). Pure.

import { darkInk, fillOf } from '../../../core/look.js';
import { recordId } from '../../../core/model.js';
import { addDays, daysBetween, duration, mondayOf } from '../../../core/time.js';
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

/**
 * What the 일부 sheet offers a row and starts from, as iOS's MaruneNowPartialDurationPickerPolicy: 5분 steps up to the
 * plan, with a recorded 일부 that is off the step but within the plan, starting from that record or else the first.
 */
export function partialPick(row) {
  const recorded = row.record?.status === 'partial' && row.record.minutes > 0 ? row.record.minutes : null;
  const options = [];
  for (let m = 5; m <= row.minutes; m += 5) options.push(m);
  if (recorded != null && recorded <= row.minutes && !options.includes(recorded)) options.push(recorded);
  options.sort((a, b) => a - b);
  return { options, selected: recorded != null && options.includes(recorded) ? recorded : options[0] ?? null };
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
      // A block takes a record once it has ended, as iOS (MaruneNowView executionAction).
      running: it.start <= nowStamp && nowStamp < it.end, recordable: it.end <= nowStamp,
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

/**
 * One day for Today: memos, rows by time (planned blocks and 보호 일정, as iOS draws only planned blocks), the free
 * time of 30분 or more before a row, and where 지금 goes (before the first row that has not ended, as
 * MaruneNowTimelineMarker).
 */
export function dayModel(data, date, nowStamp) {
  const week = mondayOf(date);
  const day = daysBetween(week, date);
  const life = lifePieces(data, week).filter((f) => f.day === day)
    .map((f) => ({ type: 'life', id: f.id, title: f.title, category: f.category ?? null, start: at(date, f.start), end: f.end >= 1440 ? `${addDays(date, 1)}T00:00` : at(date, f.end) }));
  const rows = [...blockRows(data, date, nowStamp), ...life].sort((a, b) => (a.start < b.start ? -1 : a.start > b.start ? 1 : a.end < b.end ? -1 : a.end > b.end ? 1 : a.type === 'life' ? 1 : -1));
  let latest = null;
  for (const r of rows) {
    r.gapBefore = latest && minutesBetween(latest, r.start) >= 30 ? minutesBetween(latest, r.start) : 0;
    if (!latest || r.end > latest) latest = r.end;
  }
  const isToday = nowStamp.slice(0, 10) === date;
  const firstOpen = rows.findIndex((r) => r.end > nowStamp);
  const memos = data.memos.filter((m) => m.start <= date && date <= m.end);
  return { date, isToday, memos, rows, marker: isToday && rows.length ? (firstOpen < 0 ? rows.length : firstOpen) : null };
}

/** A row's time as iOS's list writes it: 'HH:mm–HH:mm (N분)', an end at midnight as 00:00. */
export function rowTime(row) {
  return `${row.start.slice(11, 16)}–${row.end.slice(11, 16)} (${duration(minutesBetween(row.start, row.end))})`;
}

const SLATE = '#7A8CC4';
const INDIGO = '#4C42C2';

/**
 * A row's icon on the list's line, as iOS's MaruneTodayFlowEntry: the kind's symbol (an 일정's pin, a 루틴's loop, a
 * 할 일's checklist, a 보호 일정's shield) on its 카테고리's tile (the color at 0.80, the glyph by the text rule), or
 * without a color, slate for fixed reality and indigo for Marune's own work. `color` is the 카테고리's while active.
 * glyph: 'light' | 'dark' | 'slate'.
 */
export function rowIcon(row, color) {
  const icon = row.type === 'life' ? 'shield' : row.type === 'event' ? 'pin' : row.itemKind === 'routine' ? 'routine' : 'checklist';
  if (color) return { icon, fill: fillOf(color, 0.8), glyph: darkInk(color, 0.8) ? 'dark' : 'light' };
  if (row.type === 'plan') return { icon, fill: fillOf(INDIGO, 0.8), glyph: 'light' };
  return { icon, fill: fillOf(SLATE, 0.3), glyph: 'slate' };
}
