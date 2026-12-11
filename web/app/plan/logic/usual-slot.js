// One 평소 시간표 slot as its sheet edits it, as iOS's UsualWeekSlotDraft (UsualWeekSlotSheet.swift). A draft is
// { original (the slot or null), what (null, { kind: 'item', key }, { kind: 'free' }, or { kind: 'buffer' }), days,
// start, length, shortenable, travelBefore, travelAfter, keepsFreeTime, rest, availability, stored }. The fields of
// every kind stay while another kind is picked, and shapeOf reads only the picked kind's. Pure.
//
// iOS keeps all of a 자유 slot or none of it. A web slot may keep only its last minutes (`rest`, from the demo and
// older data); that part stays until 꼭 쉬는 시간 is set again, so opening and saving the slot does not change it.

import { itemOf } from '../../../core/model.js';
import { DAY, DAY_NAMES, clock } from '../../../core/time.js';
import { sameShape } from '../../../core/usual.js';
import { windowRows } from '../../manage/logic.js';

/** A new slot on `day` from `start`, `length` minutes long, pointing to nothing yet. */
export function newDraft(day, start, length) {
  return { original: null, what: null, days: [day], start, length, shortenable: false, travelBefore: 0, travelAfter: 0,
    keepsFreeTime: false, rest: null, availability: null, stored: null };
}

/** The routine or project whose 할 수 있는 시간 the sheet sets; a 할 일 uses its project's, so it has none. */
function owner(data, what) {
  const found = what?.kind === 'item' ? itemOf(data, what.key) : null;
  return found && (found.kind === 'routine' || found.kind === 'project') ? found : null;
}

function withWhat(data, draft, what) {
  const stored = owner(data, what)?.item.availability ?? null;
  return { ...draft, what, stored, availability: stored };
}

/** The draft of `slot`. */
export function draftOf(data, slot) {
  const what = slot.free ? { kind: 'free' } : slot.buffer ? { kind: 'buffer' } : { kind: 'item', key: slot.item };
  return withWhat(data, {
    original: slot, days: [...slot.days], start: slot.start, length: slot.end - slot.start,
    shortenable: Boolean(slot.shortenable), travelBefore: slot.travelBefore ?? 0, travelAfter: slot.travelAfter ?? 0,
    keepsFreeTime: Boolean(slot.free && slot.rest > 0),
    rest: slot.free && slot.rest > 0 && slot.rest < slot.end - slot.start ? slot.rest : null,
  }, what);
}

/** 꼭 쉬는 시간 set to 전부 or 없음: all of the slot or none, as iOS has it. */
export const keepFreeTime = (draft, on) => ({ ...draft, keepsFreeTime: on, rest: null });

/** `draft` pointing to `what`, as picked in 항목. A routine keeps its one length, so picking one takes it (P64, kept). */
export function pick(data, draft, what) {
  const next = withWhat(data, draft, what);
  const found = what?.kind === 'item' ? itemOf(data, what.key) : null;
  return found?.kind === 'routine' && found.item.minutes > 0 ? { ...next, length: found.item.minutes } : next;
}

/** The slot the draft saves, without id or dates, or null while it has no 항목, no day, or no length. */
export function shapeOf(data, draft) {
  if (!draft.what || !draft.days.length || !(draft.length > 0)) return null;
  const when = { days: [...new Set(draft.days)].sort((a, b) => a - b), start: draft.start, end: draft.start + draft.length };
  if (draft.what.kind === 'free') return { free: true, rest: draft.keepsFreeTime ? Math.min(draft.rest ?? draft.length, draft.length) : 0, ...when };
  if (draft.what.kind === 'buffer') return { buffer: true, ...when };
  const routine = itemOf(data, draft.what.key)?.kind === 'routine';
  return { item: draft.what.key, shortenable: !routine && draft.shortenable, travelBefore: draft.travelBefore, travelAfter: draft.travelAfter, ...when };
}

export const endsAfterMidnight = (draft) => draft.start + draft.length > DAY;

export function changesSlot(data, draft) {
  const shape = shapeOf(data, draft);
  return shape != null && !(draft.original && sameShape(draft.original, shape));
}

export function changesAvailability(data, draft) {
  return owner(data, draft.what) != null && draft.availability?.kind !== draft.stored?.kind;
}

export function canSave(data, draft) {
  return shapeOf(data, draft) != null && !endsAfterMidnight(draft) && (changesSlot(data, draft) || changesAvailability(data, draft));
}

/** "매일", a run of three or more days as "월–금", or the days one by one, Monday first. */
function daysText(days) {
  const names = days.map((d) => DAY_NAMES[d][0]);
  if (days.length === 7) return '매일';
  if (days.length > 2 && days.at(-1) - days[0] === days.length - 1) return `${names[0]}–${names.at(-1)}`;
  return names.join(', ');
}

/** 직접 정한 시간 as iOS's UsualWeekAvailabilityText writes it: "월–금 07:00–12:00, 22:00–24:00, 일 12:00–21:00". */
export function windowsText(availability) {
  let last = null;
  return windowRows(availability).map(({ days, start, end }) => {
    const named = daysText(days), time = `${clock(start)}–${clock(end)}`;
    const text = named === last ? time : `${named} ${time}`;
    last = named;
    return text;
  }).join(', ');
}
