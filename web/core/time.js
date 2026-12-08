// Wall-clock time for the stored model. A week runs Monday 00:00 to the next Monday 00:00 and is keyed by its
// Monday ('2026-12-07'). Inside a week a time is a day 0..6 from Monday and minutes from that day's 00:00, the way
// the engine counts them; a whole-week time is day * 1440 + minutes. Dates are local and never pass through UTC,
// so a daylight-saving change cannot move a block.

export const DAY_NAMES = ['월요일', '화요일', '수요일', '목요일', '금요일', '토요일', '일요일'];
export const DAY = 1440;
export const WEEK = 7 * DAY;

const pad = (n) => String(n).padStart(2, '0');

/** 'YYYY-MM-DD' of a Date, local. */
export function dateKey(date) {
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

/** Local midnight of a date key. */
export function keyDate(key) {
  const [y, m, d] = key.split('-').map(Number);
  return new Date(y, m - 1, d);
}

export function addDays(key, n) {
  const d = keyDate(key);
  d.setDate(d.getDate() + n);
  return dateKey(d);
}

/** Whole days from date key `a` to date key `b`. */
export function daysBetween(a, b) {
  return Math.round((keyDate(b) - keyDate(a)) / 864e5);
}

/** The Monday key of the week holding `date` (a Date or a date key). */
export function mondayOf(date) {
  const d = typeof date === 'string' ? keyDate(date) : new Date(date.getFullYear(), date.getMonth(), date.getDate());
  d.setDate(d.getDate() - ((d.getDay() + 6) % 7));
  return dateKey(d);
}

/** The date key of day `day` (0 = Monday) of `week`. */
export const dayKey = (week, day) => addDays(week, day);

/** 'YYYY-MM-DDTHH:MM' for a date key and minutes from its 00:00 (1440 is the next day's 00:00). */
export function stamp(key, minute) {
  const day = Math.floor(minute / DAY);
  const m = minute - day * DAY;
  return `${day ? addDays(key, day) : key}T${pad(Math.trunc(m / 60))}:${pad(m % 60)}`;
}

/** { date, minute } of 'YYYY-MM-DDTHH:MM', or of a bare date key as the end of that day (minute 1440). */
export function parseStamp(value) {
  if (value.length === 10) return { date: value, minute: DAY };
  return { date: value.slice(0, 10), minute: Number(value.slice(11, 13)) * 60 + Number(value.slice(14, 16)) };
}

/** Minutes from `week`'s Monday 00:00 to a stamp or a date key (a bare date is the end of that day). */
export function weekMinute(week, value) {
  const { date, minute } = parseStamp(value);
  return daysBetween(week, date) * DAY + minute;
}

/** The stamp at `minute` minutes from `week`'s Monday 00:00. */
export const weekStamp = (week, minute) => stamp(week, minute);

/** Minutes from `week`'s Monday 00:00 to `date` (a Date), kept inside the week: 0 before it, WEEK after it. */
export function nowIn(week, date) {
  const minute = daysBetween(week, dateKey(date)) * DAY + date.getHours() * 60 + date.getMinutes();
  return Math.min(WEEK, Math.max(0, minute));
}

/** The parts of [start, end) (stamps) on each day of `week`: [{ day, start, end }] in minutes from that day. */
export function weekPieces(week, start, end) {
  const a = weekMinute(week, start), z = weekMinute(week, end);
  const out = [];
  for (let day = 0; day < 7; day++) {
    const s = Math.max(a, day * DAY), e = Math.min(z, (day + 1) * DAY);
    if (s < e) out.push({ day, start: s - day * DAY, end: e - day * DAY });
  }
  return out;
}

export function clock(minute) {
  return `${pad(Math.trunc(minute / 60))}:${pad(minute % 60)}`;
}

export function duration(minutes) {
  const h = Math.trunc(minutes / 60), m = minutes % 60;
  return h > 0 && m > 0 ? `${h}시간 ${m}분` : h > 0 ? `${h}시간` : `${m}분`;
}

/** Hours with up to two decimals, as the app's bars print them. */
export function hours(minutes) {
  return String(Number((minutes / 60).toFixed(2)));
}

/** '12월 9일' of a date key. */
export function monthDay(key) {
  const [, m, d] = key.split('-').map(Number);
  return `${m}월 ${d}일`;
}
