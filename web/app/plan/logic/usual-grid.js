// The 보통 주 editor's grid and totals, as iOS's UsualWeekGridLayout, UsualWeekGrid, and UsualWeekTotalsCard
// (UsualWeekEditorView.swift): seven columns, Monday first, of the slots in force on one day and each fixed 보호 일정
// cut to its day, then the hours of the week by 카테고리, 자유, 꼭 쉬는 시간, and 완충. Pure.

import { darkInk, fillOf } from '../../../core/look.js';
import { itemOf, slotKind, topCategory } from '../../../core/model.js';
import { DAY, DAY_NAMES, clock } from '../../../core/time.js';
import { categoryLook } from '../../manage/logic.js';

const INDIGO = '#4C42C2';
const SLATE = '#7A8CC4';
/** ScheduleBlockStyle's fill strengths: a routine, a project or its 할 일, a 할 일 alone, a 보호 일정. */
const FILL = { routine: 0.52, projectTask: 0.8, task: 0.3, frame: 0.18 };

const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

/** The 카테고리 an item is drawn and counted in: a 할 일 in a project takes the project's. */
function itemCategory(data, key) {
  const found = itemOf(data, key);
  if (!found) return null;
  const { kind, item } = found;
  if (kind === 'task' && item.project) return data.projects.find((p) => p.key === item.project)?.category ?? null;
  return item.category ?? null;
}

/** The color of the 카테고리 an item is drawn in, or null (none, or archived). */
export const itemColor = (data, key) => categoryLook(data, itemCategory(data, key)).color;

function itemLook(data, slot) {
  const found = itemOf(data, slot.item);
  const shape = found?.kind === 'routine' ? 'routine' : found?.kind === 'task' && !found.item.project ? 'task' : 'projectTask';
  const color = categoryLook(data, itemCategory(data, slot.item)).color;
  return { kind: 'item', fill: fillOf(color ?? INDIGO, FILL[shape]), dark: color ? darkInk(color, FILL[shape]) : false };
}

/** "독서, 월 08:30–09:30", with 줄여도 됨 or 꼭 쉬는 시간 when it is so. */
function spoken(slot, title, day) {
  const parts = [title, `${DAY_NAMES[day][0]} ${clock(slot.start)}–${clock(slot.end)}`];
  if (slot.item != null && slot.shortenable) parts.push('줄여도 됨');
  if (slot.free && slot.rest > 0) parts.push('꼭 쉬는 시간');
  return parts.join(', ');
}

/**
 * The grid of `slots` on `date` (a date key): { firstMinute, days: [{ day, blocks }] }, Monday first. A block is
 * { id, day, slot (null for a 보호 일정), title, start, end, look, label }; look is { kind: 'frame', fill },
 * { kind: 'item', fill, dark }, { kind: 'free', keepsFreeTime }, or { kind: 'buffer' }. The grid opens at 07:00 or
 * at the hour of an earlier slot; what ends before is not drawn, and 보호 일정 lie under the slots.
 */
export function gridLayout(data, slots, date) {
  const byDay = Array.from({ length: 7 }, () => []);
  for (const f of data.life) {
    // A 유동 one keeps only part of its window, so it is not drawn.
    if (f.need != null || !((f.from ?? date) <= date && date <= (f.to ?? date))) continue;
    const look = { kind: 'frame', fill: fillOf(categoryLook(data, f.category).color ?? SLATE, FILL.frame) };
    for (const d of f.days) {
      // Minutes from Monday 00:00, wrapping past Sunday into Monday.
      let from = d * DAY + f.start, left = f.end - f.start;
      while (left > 0) {
        const start = from % DAY, piece = Math.min(left, DAY - start), day = Math.floor(from / DAY) % 7;
        byDay[day].push({ id: `${f.id}-${d}-${from}`, day, slot: null, title: f.title, start, end: start + piece, look, label: null });
        from += piece;
        left -= piece;
      }
    }
  }
  for (const s of slots) {
    const kind = slotKind(s);
    const title = kind === 'free' ? '자유' : kind === 'buffer' ? '완충' : itemOf(data, s.item)?.item.title ?? '없는 항목';
    const look = kind === 'free' ? { kind: 'free', keepsFreeTime: s.rest > 0 } : kind === 'buffer' ? { kind: 'buffer' } : itemLook(data, s);
    for (const day of [...s.days].sort((a, b) => a - b)) {
      byDay[day].push({ id: `${s.id}-${day}`, day, slot: s, title, start: s.start, end: s.end, look, label: spoken(s, title, day) });
    }
  }
  const earliest = slots.length ? Math.min(...slots.map((s) => s.start)) : 7 * 60;
  const firstMinute = Math.min(7 * 60, Math.floor(earliest / 60) * 60);
  return {
    firstMinute,
    days: byDay.map((blocks, day) => ({
      day,
      blocks: blocks.filter((b) => b.end > firstMinute).sort((a, b) => Number(a.slot != null) - Number(b.slot != null) || a.start - b.start),
    })),
  };
}

/**
 * A tap on empty time (UsualWeekGrid.tapEmpty), `minutes` below the top of a grid opening at `firstMinute`: a new
 * slot there on the quarter hour, as long as the gap to the next block or an hour; null on a block or a 보호 일정.
 */
export function emptySlot(blocks, firstMinute, minutes) {
  const start = firstMinute + Math.floor(Math.floor(minutes) / 15) * 15;
  if (start >= DAY || blocks.some((b) => b.start <= start && start < b.end)) return null;
  const next = Math.min(DAY, ...blocks.map((b) => b.start).filter((m) => m > start));
  return { start, length: Math.min(60, next - start) };
}

/**
 * The week's hours (UsualWeekTotals): each 카테고리 with time, in the 카테고리 list's order (an archived one last and
 * without its color), then 카테고리 없음, and always 자유, 꼭 쉬는 시간, and 완충. A row is
 * { id, title, minutes, swatch: { kind: 'color', color } | { kind: 'free' | 'keptFree' | 'buffer' } }.
 */
export function totals(data, slots) {
  const byArea = new Map();
  let free = 0, kept = 0, buffer = 0;
  for (const s of slots) {
    const minutes = (s.end - s.start) * s.days.length;
    const kind = slotKind(s);
    if (kind === 'free') {
      free += minutes;
      kept += (s.rest ?? 0) * s.days.length;
    } else if (kind === 'buffer') buffer += minutes;
    else {
      const area = topCategory(data, itemCategory(data, s.item));
      byArea.set(area, (byArea.get(area) ?? 0) + minutes);
    }
  }
  const areas = data.categories.filter((c) => c.parent == null).sort((a, b) => Number(a.archived) - Number(b.archived)
    || (a.order ?? 0) - (b.order ?? 0) || cmp(String(a.createdAt ?? ''), String(b.createdAt ?? '')) || cmp(a.key, b.key));
  const rows = areas.filter((c) => byArea.get(c.key) > 0).map((c) => ({
    id: c.key, title: c.name, minutes: byArea.get(c.key), swatch: { kind: 'color', color: (c.archived ? null : c.color) ?? INDIGO },
  }));
  const named = new Set(areas.map((c) => c.key));
  const unnamed = [...byArea].filter(([key]) => !named.has(key)).reduce((sum, [, m]) => sum + m, 0);
  if (unnamed > 0) rows.push({ id: 'none', title: '카테고리 없음', minutes: unnamed, swatch: { kind: 'color', color: INDIGO } });
  rows.push(
    { id: 'free', title: '자유', minutes: free, swatch: { kind: 'free' } },
    { id: 'keptFree', title: '꼭 쉬는 시간', minutes: kept, swatch: { kind: 'keptFree' } },
    { id: 'buffer', title: '완충', minutes: buffer, swatch: { kind: 'buffer' } },
  );
  return rows;
}
