// 시작 알림 (CA-13), on the iOS app's rule (ScheduleAlertPlanner): one choice for 일정, one for 할 일과 루틴 (planned
// blocks), and one for 메모 (9시 of its first day or of the day before), all off until picked. A block with a record,
// a plan pushed out or cancelled, and 보호 일정 alert nothing. Pure: the same data, choices, and time give the same alerts.

import { itemOf } from '../../../core/model.js';
import { addDays, dayKey, monthDay, stamp } from '../../../core/time.js';

/** The choices as settings.alerts stores them: lead minutes or null, and for 메모 'sameDay9', 'dayBefore9', or null. */
export const LEADS = [[null, '없음'], [0, '시작할 때'], [5, '5분 전'], [10, '10분 전'], [15, '15분 전'], [30, '30분 전'], [60, '1시간 전']];
export const MEMO_TIMES = [[null, '없음'], ['sameDay9', '당일 오전 9시'], ['dayBefore9', '하루 전 오전 9시']];

/** How long after a block starts a late alert still comes, once the app is opened again. */
export const LATE_MINUTES = 5;
/** At most this many alerts are kept ahead, the nearest first (as iOS keeps 64). */
export const LIMIT = 64;

const toStamp = (ms) => {
  const d = new Date(ms);
  return stamp(`${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`, d.getHours() * 60 + d.getMinutes());
};
const minus = (value, minutes) => toStamp(Date.parse(value) - minutes * 60000);

/** '오후 2:00', the way iOS words the start in an alert. */
export function spoken(value) {
  const h = Number(value.slice(11, 13)), m = value.slice(14, 16);
  return `${h < 12 ? '오전' : '오후'} ${h % 12 === 0 ? 12 : h % 12}:${m}`;
}

/**
 * The alerts that come after `fromStamp` up to `toStamp` (by when they come), the nearest first, at most LIMIT:
 * [{ tag, at (stamp), start (stamp the thing starts), title, body }]. The tag is the thing's own, so an alert worked out
 * again takes the place of the one before.
 */
export function alertsBetween(data, choices, fromStamp, toStamp) {
  const recorded = new Set(data.records.map((r) => r.id));
  const out = [];
  const push = (tag, at, start, title, body) => {
    if (at > fromStamp && at <= toStamp) out.push({ tag, at, start, title, body });
  };
  if (choices.plan != null) {
    for (const doc of data.weeks) {
      for (const p of doc.plans) {
        if (p.state !== 'planned' || recorded.has(`rec:block:${p.id}`)) continue;
        const found = itemOf(data, p.item);
        if (!found) continue;
        const start = stamp(dayKey(doc.week, p.day), p.start);
        push(`plan:${p.id}`, minus(start, choices.plan), start, found.item.title, `${spoken(start)} 시작`);
      }
    }
  }
  if (choices.event != null) {
    for (const e of data.events) {
      if (recorded.has(`rec:event:${e.id}`)) continue;
      const place = String(e.location ?? '').split('\n').map((s) => s.trim()).filter(Boolean);
      push(`event:${e.id}`, minus(e.start, choices.event), e.start, e.title, [`${spoken(e.start)} 시작`, ...place].join(', '));
    }
  }
  if (choices.memo === 'sameDay9' || choices.memo === 'dayBefore9') {
    for (const m of data.memos) {
      const day = choices.memo === 'dayBefore9' ? addDays(m.start, -1) : m.start;
      const body = m.start === m.end ? monthDay(m.start) : `${monthDay(m.start)}부터 ${monthDay(m.end)}까지`;
      push(`memo:${m.id}`, `${day}T09:00`, `${m.start}T00:00`, m.title, body);
    }
  }
  return out.sort((a, b) => (a.at < b.at ? -1 : a.at > b.at ? 1 : a.tag < b.tag ? -1 : 1)).slice(0, LIMIT);
}

/** Whether an alert that came at its time is still worth showing at `nowStamp`: until a little after its thing starts. */
export const stillDue = (alert, nowStamp) => nowStamp < minus(alert.start, -LATE_MINUTES) || alert.tag.startsWith('memo:') && nowStamp.slice(0, 10) <= alert.start.slice(0, 10);
