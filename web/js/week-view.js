// Drawing the demo: the week on seven columns, as Plan's week and the usual-week editor draw it, and the bars of
// 이번 주 맞추기 (WeekBalanceBarRow). Everything drawn comes from the engine's blocks and report.

import { DAY_NAMES } from '../demo/preset.js';
import { hours } from '../demo/report.js';

const MIDNIGHT = [5, 8, 26];
// Web equivalents of the iOS timeline's shield, circular arrows, and pin.
const BLOCK_ICONS = {
  life: 'M12 3 5 6v5c0 4 3 7 7 10 4-3 7-6 7-10V6z',
  routine: 'M20 10a8 8 0 0 0-14-4L3 9 M3 4v5h5 M4 14a8 8 0 0 0 14 4l3-3 M21 20v-5h-5',
  event: 'M8 3h8l-1.5 6 3.5 3v2H6v-2l3.5-3L8 3z M12 14v7',
};

function blockIcon(kind) {
  const ns = 'http://www.w3.org/2000/svg';
  const icon = document.createElementNS(ns, 'svg');
  icon.setAttribute('viewBox', '0 0 24 24');
  icon.setAttribute('class', 'blk__icon');
  icon.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', BLOCK_ICONS[kind]);
  icon.append(path);
  return icon;
}

/** A category color at a block's strength over midnight, as the app fills it. */
export function over(hex, alpha) {
  const c = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
  return `rgb(${c.map((v, i) => Math.round(alpha * v + (1 - alpha) * MIDNIGHT[i])).join(', ')})`;
}

export function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text != null) node.textContent = text;
  return node;
}

/** Engine blocks as drawn blocks. `applied` marks plans a change put in. */
export function drawnBlocks(blocks, read, { applied = false } = {}) {
  const color = Object.fromEntries(read.categories.map((c) => [c.key, c.color]));
  const out = [];
  for (const b of blocks) {
    const base = { day: b.day, start: b.start, end: b.end };
    if (b.kind === 'item') {
      const it = read.info[b.key];
      const changed = applied && b.source !== 'other';
      const routine = it.target === 'routine';
      const strength = routine ? 0.52 : 0.8;
      out.push({ ...base, style: changed ? 'applied' : routine ? 'routine' : 'project', icon: routine ? 'routine' : null,
        title: it.short, fill: over(color[it.category], strength), line: color[it.category] });
    } else if (b.kind === 'life') {
      out.push({ ...base, style: b.key === '잠' ? 'sleep' : 'life', icon: 'life', title: b.key === '잠' ? '' : b.key });
    } else if (b.kind === 'free') {
      out.push({ ...base, style: b.protected ? 'rest' : 'free', title: b.protected ? '쉼' : '자유' });
    } else if (b.kind === 'buffer') {
      out.push({ ...base, style: 'buffer', title: '완충' });
    } else if (b.kind === 'event') {
      out.push({ ...base, style: 'event', icon: 'event', title: b.key });
    }
  }
  return out;
}

/** Plans the 일정 pushed out, as dashed outlines where they were. */
export function ghostBlocks(read) {
  const color = Object.fromEntries(read.categories.map((c) => [c.key, c.color]));
  return read.pushedOut.map((p) => ({ day: p.day, start: p.start, end: p.end, style: 'ghost',
    icon: read.info[p.item].target === 'routine' ? 'routine' : null, title: read.info[p.item].short, line: color[p.category] }));
}

/** The proposal's rows over the week: dashed lavender where it puts a plan, dashed outlines where it cuts one. */
export function proposalBlocks(report, read) {
  const color = Object.fromEntries(read.categories.map((c) => [c.key, c.color]));
  const out = [];
  for (const row of report.proposal.rows) {
    if (row.item != null) {
      const item = read.info[row.item];
      out.push({ day: row.day, start: row.start, end: row.end, style: 'proposal', icon: item.target === 'routine' ? 'routine' : null, title: item.short });
    }
    if (row.cut) out.push({ day: row.day, start: row.cut.start, end: row.cut.end, style: 'cut', title: '', line: color[read.info[row.cut.item].category] });
  }
  return out;
}

/** Draws `blocks` on seven columns from `fromHour` to 24:00. */
export function renderWeek(root, blocks, { fromHour = 7, hitDay = null, label = '' } = {}) {
  const hourPx = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--hour')) || 30;
  root.textContent = '';
  root.setAttribute('aria-label', label);
  const head = el('div', 'week__days');
  head.append(el('span'));
  DAY_NAMES.forEach((name, d) => head.append(el('span', d === hitDay ? 'is-hit' : '', name[0])));
  const body = el('div', 'week__body');
  body.style.setProperty('--hours', String(24 - fromHour));
  const rail = el('div', 'week__rail');
  for (let h = fromHour + 1; h < 24; h += 1) {
    if (h % 2) continue;
    const tick = el('span', null, String(h));
    tick.style.top = `${(h - fromHour) * hourPx}px`;
    rail.append(tick);
  }
  body.append(rail);
  const cols = DAY_NAMES.map(() => el('div', 'week__col'));
  const top = fromHour * 60;
  for (const b of blocks) {
    const start = Math.max(b.start, top);
    if (b.end <= start) continue;
    const y = (start - top) / 60 * hourPx;
    const h = (b.end - start) / 60 * hourPx;
    const node = el('div', `blk blk--${b.style}${h < 17 ? ' blk--short' : ''}`);
    node.style.top = `${y + 1}px`;
    node.style.height = `${Math.max(2, h - 2)}px`;
    if (b.fill) node.style.setProperty('--fill', b.fill);
    if (b.line) node.style.setProperty('--line', b.line);
    if (b.style !== 'free' && b.style !== 'buffer' && b.style !== 'rest' && b.style !== 'sleep') {
      node.dataset.weekChange = `${b.day}:${b.start}:${b.end}:${b.style}:${b.title}`;
    }
    if (h >= 12) {
      const title = b.title ? el('span', 'blk__t', b.title) : null;
      if (b.icon) {
        const heading = el('span', 'blk__heading');
        heading.append(blockIcon(b.icon));
        if (title) heading.append(title);
        node.append(heading);
      } else if (title) node.append(title);
    }
    cols[b.day].append(node);
  }
  body.append(...cols);
  root.append(head, body);
}

/** One bar of 이번 주 맞추기: kept time, the change hatched, 일정 apart, white at the usual week, amber at the target. */
export function barRow(bar) {
  const row = el('div', 'bar');
  const onlyEvents = bar.usual === 0 && bar.events > 0;
  const color = bar.color ? over(bar.color, 0.8) : 'var(--slate)';
  row.append(el('span', 'bar__name', bar.name));
  const track = el('div', 'bar__track');
  const scale = Math.max(bar.usual, bar.target, Math.max(bar.now, bar.after) + bar.events, 1) * 1.08;
  const pct = (m) => `${(m / scale) * 100}%`;
  const fill = el('div', 'bar__fill');
  const kept = Math.min(bar.now, bar.after);
  const changed = Math.abs(bar.after - bar.now);
  const total = kept + changed + bar.events;
  fill.style.width = pct(total);
  const share = (m) => `${(m / Math.max(total, 1)) * 100}%`;
  if (kept > 0) { const i = el('i'); i.style.width = share(kept); i.style.background = color; fill.append(i); }
  if (changed > 0) {
    const i = el('i', 'hatch');
    i.style.width = share(changed);
    i.style.setProperty('--h', bar.after > bar.now ? (bar.color ? bar.color : 'var(--slate)') : 'var(--secondary)');
    fill.append(i);
  }
  if (bar.events > 0) { const i = el('i', 'evt'); i.style.width = share(bar.events); fill.append(i); }
  track.append(fill);
  if (!onlyEvents) {
    const mark = el('span', 'bar__mark');
    mark.style.left = `calc(${pct(bar.usual)} - 1px)`;
    track.append(mark);
  }
  if (bar.target !== bar.usual) {
    const mark = el('span', 'bar__mark bar__mark--target');
    mark.style.left = `calc(${pct(bar.target)} - 1px)`;
    track.append(mark);
  }
  row.append(track);
  const num = el('div', 'bar__num');
  num.append(el('b', null, onlyEvents ? hours(bar.events) : bar.after === bar.now ? hours(bar.now) : `${hours(bar.now)} → ${hours(bar.after)}`));
  num.append(el('small', null, onlyEvents ? '일정' : bar.target !== bar.usual ? `평소 ${hours(bar.usual)}, 이번 주 ${hours(bar.target)}` : `평소 ${hours(bar.usual)}`));
  row.append(num);
  const said = onlyEvents ? `${bar.name}, 일정 ${hours(bar.events)}시간`
    : [bar.name, `지금 ${hours(bar.now)}시간`, bar.after !== bar.now ? `바꾸면 ${hours(bar.after)}시간` : null,
      `평소 ${hours(bar.usual)}시간`, bar.target !== bar.usual ? `이번 주 목표 ${hours(bar.target)}시간` : null].filter(Boolean).join(', ');
  row.setAttribute('role', 'img');
  row.setAttribute('aria-label', said);
  return row;
}
