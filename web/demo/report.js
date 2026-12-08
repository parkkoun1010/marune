// 이번 주 맞추기 as the app words it (UsualWeekBalance.swift, UsualWeekBalanceReport.make): bars per 카테고리
// against the usual week, what was pushed out, deadline rows, the proposal's changes, and what is left, all
// computed by the engine from the week `readWeek` gives. Nothing here is written by hand per scenario.

import { AWAKE, BALANCE_LIMIT, UsualWeekEngine, WeekState } from '../engine/usual-week-engine.js';
import { DAY_NAMES } from './preset.js';

export const FREE_KEY = 'free';

export function duration(minutes) {
  const h = Math.trunc(minutes / 60), m = minutes % 60;
  return h > 0 && m > 0 ? `${h}시간 ${m}분` : h > 0 ? `${h}시간` : `${m}분`;
}

export function clock(minute) {
  return `${String(Math.trunc(minute / 60)).padStart(2, '0')}:${String(minute % 60).padStart(2, '0')}`;
}

/** Hours with up to two decimals, as the app's bars print them. */
export function hours(minutes) {
  return String(Number((minutes / 60).toFixed(2)));
}

export function dueText(due) {
  return `${DAY_NAMES[Math.trunc(due / 1440)][0]} ${clock(due % 1440)}까지`;
}

/** Minutes per item key, and 자유 under FREE_KEY, as the engine counts them. */
function amounts(blocks) {
  const out = {};
  for (const b of blocks) {
    if (b.kind === 'item') out[b.key] = (out[b.key] ?? 0) + b.end - b.start;
    else if (b.kind === 'free') out[FREE_KEY] = (out[FREE_KEY] ?? 0) + b.end - b.start;
  }
  return out;
}

function words(row, titles) {
  const day = DAY_NAMES[row.day];
  if (row.item == null) {
    const c = row.cut;
    return [`${day} ${clock(c.start)} ${titles[c.item]} ${duration(c.end - c.start)} 빼기`, '이번 주 목표보다 많아요'];
  }
  const title = `${day} ${clock(row.start)} ${titles[row.item]} ${duration(row.end - row.start)}`;
  let detail;
  if (row.cut) {
    const c = row.cut;
    detail = `${titles[c.item]} ${duration(c.length)}을 ${duration(c.length - (c.end - c.start))}으로 줄이고 넣어요`;
  } else if (row.removed.length) {
    detail = `앞선 제안 ${row.removed.length}개를 빼고 넣어요`;
  } else {
    const parts = [[row.buffer, '완충'], [row.empty, '빈 시간'], [row.free, '자유 시간']].filter(([m]) => m > 0);
    if (parts.length === 1 && parts[0][1] === '빈 시간') detail = '빈 시간에 넣어요';
    else {
      const named = parts.map(([m, name]) => `${name} ${duration(m)}`).join('과 ');
      detail = row.free > 0 ? `${named}을 써요` : `${named}에 넣어요`;
    }
  }
  if (row.travel > 0) detail += ` · 뒤에 이동 ${duration(row.travel)}`;
  return [title, detail];
}

/** The proposal's rows as changes, with the minutes each adds to or takes from every bar. */
function changes(proposal, read) {
  const titles = Object.fromEntries(Object.values(read.info).map((it) => [it.key, it.title]));
  const category = Object.fromEntries(Object.values(read.info).map((it) => [it.key, it.category]));
  const original = Object.fromEntries(read.blocks.map((b) => [b.id, b]));
  return proposal.rows.map((row, id) => {
    const moves = proposal.moves.filter((m) => m.phase === row.phase && m.item === row.item && m.day === row.day
      && (row.item == null ? m.cut?.start === row.cut?.start && m.cut?.end === row.cut?.end : row.start <= m.start && m.end <= row.end));
    const minutes = {};
    const add = (key, v) => { minutes[key] = (minutes[key] ?? 0) + v; };
    for (const m of moves) {
      if (m.item != null) add(category[m.item], m.end - m.start);
      add(FREE_KEY, -m.free);
      if (m.cut) add(category[m.cut.item], -(m.cut.end - m.cut.start));
      for (const r of m.removed) {
        const b = original[r];
        if (b && b.kind === 'item') add(category[b.key], -(b.end - b.start));
      }
    }
    const [title, detail] = words(row, titles);
    return {
      id, phase: row.phase, item: row.item, day: row.day, start: row.start, end: row.end, title, detail,
      minutes: Object.fromEntries(Object.entries(minutes).filter(([, v]) => v !== 0)),
    };
  });
}

/** Runs the engine on the week and words its proposal, as the app's 이번 주 맞추기 sheet shows it. */
export function makeReport(read) {
  const engine = new UsualWeekEngine({
    items: read.items, categories: read.categories.map((c) => c.key), usualWeek: read.usualWeek,
    deadlinesFromNow: true, coverOnce: true,
  });
  const start = new WeekState(read.blocks, read.tasks, read.now);
  const before = engine.assess(start);
  const end = start.clone();
  const proposal = engine.propose(end);
  const info = Object.values(read.info);
  const now = amounts(read.blocks), usual = amounts(read.usualWeek);
  const sum = (values, cat) => info.filter((it) => it.category === cat).reduce((a, it) => a + (values[it.key] ?? 0), 0);

  const list = changes(proposal, read);
  const after = (id, value) => value + list.reduce((a, c) => a + (c.minutes[id] ?? 0), 0);
  const bars = read.categories.map((c) => {
    const base = sum(usual, c.key);
    return { id: c.key, name: c.name, color: c.color, usual: base, target: base + sum(proposal.extra, c.key), now: sum(now, c.key), events: 0 };
  }).filter((b) => b.usual > 0);
  for (const [key, minutes] of Object.entries(read.events)) {
    if (minutes > 0) bars.push({ id: `event-${key}`, name: read.event.title, color: null, usual: 0, target: 0, now: 0, events: minutes });
  }
  const free = { id: FREE_KEY, name: '자유 시간', color: null, usual: usual[FREE_KEY] ?? 0, target: usual[FREE_KEY] ?? 0, now: now[FREE_KEY] ?? 0, events: 0 };
  for (const b of [...bars, free]) b.after = after(b.id, b.now);

  const deadlines = [...read.deadlines].sort((a, b) => a.due - b.due || (a.title < b.title ? -1 : 1)).map((d) => {
    const shortBefore = before.deadlines.find((x) => x.task === d.id)?.minutes ?? 0;
    const shortAfter = proposal.deadlines.find((x) => x.task === d.id)?.minutes ?? 0;
    if (d.remaining == null) return { ...d, status: 'unchecked', note: '예상 시간이 없어 확인하지 못했어요' };
    if (!d.pool) {
      const short = Math.max(0, d.remaining - d.ownPlannedMinutes);
      return { ...d, status: short > 0 ? 'short' : 'met', short, note: '이 할 일을 하는 칸이 없어요' };
    }
    if (shortAfter > 0) {
      const cover = proposal.cover.find((x) => x.task === d.id)?.protected ?? 0;
      return { ...d, status: 'short', short: shortAfter, cover, note: cover > 0 ? `마감 전 꼭 쉬는 시간이 ${duration(cover)} 있어요` : null };
    }
    return { ...d, status: shortBefore > 0 ? 'metByChanges' : 'met', short: shortBefore, note: null };
  });

  // What is left below this week's target, and why.
  const room = (isProtected) => end.blocks.reduce((total, b) => {
    const usable = isProtected ? b.kind === 'free' && b.protected : b.kind === 'buffer' || b.kind === 'empty' || (b.kind === 'free' && !b.protected);
    if (!usable) return total;
    const a = Math.max(b.day * 1440 + Math.max(b.start, AWAKE[0]), read.now);
    const z = b.day * 1440 + Math.min(b.end, AWAKE[1]);
    return total + Math.max(0, z - a);
  }, 0);
  const open = room(false), resting = room(true);
  const balanceCount = list.filter((c) => c.phase === 'balance').length;
  const left = proposal.short.map((s) => {
    const item = read.items.find((it) => it.key === s.item);
    const own = read.usualWeek.filter((b) => b.kind === 'item' && b.key === s.item).map((b) => b.end - b.start);
    const shortest = item?.target === 'routine' && own.length ? Math.min(...own) : 30;
    const reason = open < shortest
      ? (resting >= shortest ? '남은 시간은 꼭 쉬는 시간이에요' : '남은 빈 시간이 없어요')
      : balanceCount >= BALANCE_LIMIT ? '제안은 세 개까지예요' : '할 수 있는 시간에 맞는 자리가 없거나 효과가 작아요';
    return { id: s.item, title: read.info[s.item].title, minutes: s.minutes, reason };
  });

  return {
    bars, free, pushedOut: read.pushedOut, deadlines, changes: list, left,
    before: start.blocks, after: end.blocks, proposal, protectedFree: proposal.protectedFree,
  };
}
