// What Plan's 이번 주 card says (iOS's WeekBalancePlanCard.swift and WeekBalanceAppliedNotice in WeekBalanceSheet.swift):
// what an 일정 pushed out, what 이대로 바꾸기 changed, and why 되돌리기 failed. Pure.

import { DAY_NAMES, daysBetween, duration, mondayOf } from '../../../core/time.js';
import { eventPieces } from '../../../core/week.js';

/** Whether the last syllable of `word` closes on a consonant; anything but a Hangul syllable does not. */
function closes(word) {
  const last = [...word].at(-1)?.codePointAt(0) ?? 0;
  return last >= 0xac00 && last <= 0xd7a3 && (last - 0xac00) % 28 !== 0;
}
const topic = (word) => (closes(word) ? '은' : '는');
const object = (word) => (closes(word) ? '을' : '를');

/**
 * The card after 이대로 바꾸기: `chosen`, the changes applied (each with its engine `moves`), and `titles`, item key →
 * title. { title: '월·수요일에 독서, 금요일에 운동을 넣었어요', detail: what was cut or taken back, or null }.
 */
export function appliedNotice(chosen, titles) {
  const moves = chosen.flatMap((c) => c.moves);
  const days = new Map();
  for (const m of moves) {
    if (m.item == null) continue;
    const list = days.get(m.item) ?? [];
    if (!list.includes(m.day)) list.push(m.day);
    days.set(m.item, list);
  }
  const unique = [...days].map(([key, list]) => {
    const sorted = [...list].sort((a, b) => a - b);
    const when = sorted.length === 1 ? DAY_NAMES[sorted[0]] : `${sorted.map((d) => DAY_NAMES[d][0]).join('·')}요일`;
    return `${when}에 ${titles[key] ?? ''}`;
  });
  const cuts = moves.filter((m) => m.cut).map((m) => {
    const name = titles[m.cut.item] ?? '';
    return `${name}${topic(name)} ${DAY_NAMES[m.day]}에 ${duration(m.cut.end - m.cut.start)} 줄었어요`;
  });
  const removed = moves.reduce((n, m) => n + m.removed.length, 0);
  const title = unique.length ? `${unique.join(', ')}${object(unique.at(-1))} 넣었어요` : cuts[0] ?? '이번 주를 맞췄어요';
  const rest = (unique.length ? cuts : cuts.slice(1)).concat(removed ? [`앞선 제안 ${removed}개를 뺐어요`] : []);
  return { title, detail: rest.length ? rest.join(' · ') : null };
}

/** "토요일 일정으로 계획 5개가 빠졌어요": the day is named when the 일정 that pushed them all start on one day. */
export function pushedTitle(pushed, events) {
  const days = new Set();
  for (const p of pushed) {
    const date = events.find((e) => e.id === p.by)?.start.slice(0, 10);
    if (date) days.add(daysBetween(mondayOf(date), date));
  }
  return `${days.size === 1 ? `${DAY_NAMES[[...days][0]]} ` : ''}일정으로 계획 ${pushed.length}개가 빠졌어요`;
}

/** What fell, per 카테고리 in the order of the bars: "음악 5시간 30분, 운동 2시간". */
export function fell(pushed, bars) {
  const minutes = new Map();
  for (const p of pushed) minutes.set(p.category, (minutes.get(p.category) ?? 0) + p.end - p.start);
  const rank = (key) => {
    const i = bars.findIndex((b) => b.id === key);
    return i < 0 ? bars.length : i;
  };
  return [...minutes.keys()].sort((a, b) => rank(a) - rank(b) || (a < b ? -1 : a > b ? 1 : 0))
    .map((key) => `${bars.find((b) => b.id === key)?.name ?? '카테고리 없음'} ${duration(minutes.get(key))}`).join(', ');
}

/** Why 되돌리기 did not happen, from app/store.js's undo reason; the change and its card stay. */
export function undoFailure(reason) {
  return reason === 'changed' || reason === 'recorded' ? '그사이 이번 주가 바뀌어서 되돌리지 못했어요' : '되돌리지 못했어요. 다시 해 주세요.';
}

/** What the applied card is kept by, as iOS keeps it while the week's planning revision holds: its plans and 일정. */
export function weekMark(data, week) {
  return JSON.stringify([data.weeks.find((w) => w.week === week) ?? null, eventPieces(data, week)]);
}
