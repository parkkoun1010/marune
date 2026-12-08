// 이번 주 맞추기 (§3.3): the week against its 보통 주 per 카테고리, what was pushed out, deadlines, and the engine's
// proposal; 이대로 바꾸기 writes it in one go and 되돌리기 takes it back. Nothing changes without the user's tap.

import { applyReport, dueText, makeReport, toggleProposal } from '../../core/replan.js';
import { DAY_NAMES, clock, duration, hours, keyDate, mondayOf, nowIn, parseStamp } from '../../core/time.js';
import { readWeek } from '../../core/week.js';
import { now } from '../clock.js';
import { refresh } from '../shell.js';
import { store } from '../store.js';
import { track } from '../track.js';
import { button, emptyState, h, openSheet, over, section, svg } from '../ui.js';

const STATUS = {
  met: () => ['마감 전 시간 확보', ''],
  metByChanges: () => ['제안을 적용하면 마감 전 시간 확보', 'is-lavender'],
  short: (row) => [`${duration(row.short)} 부족`, 'is-amber'],
  unchecked: () => ['확인 불가', 'is-amber'],
};

let appliedNotice = null;

export function renderBalanceCard(data, week, report) {
  const notice = appliedNotice?.week === week && store.lastUndo()?.id === appliedNotice.undoId ? appliedNotice : null;
  if (notice) return h('section', { class: 'plan-week' },
    h('p', { class: 'plan-week__impact', role: 'status' }, notice.title),
    button('되돌리기', async () => {
      try {
        const result = await store.undo(notice.undoId);
        if (result.ok) appliedNotice = null;
        else notice.error = '이번 주 계획이 바뀌어 이 제안을 되돌릴 수 없어요.';
      } catch { notice.error = '되돌리지 못했어요. 다시 시도해 주세요.'; }
      refresh();
    }, { kind: 'quiet', wide: true }),
    notice.error ? h('p', { class: 'warn', role: 'alert' }, notice.error) : null);
  const pushed = report.pushedOut;
  if (!pushed.length) return h('button', { class: 'plan-week-link', type: 'button', onclick: () => openBalance(week) },
    h('span', null, '이번 주 맞추기'), svg('next', 16));

  const days = new Set(pushed.map((p) => data.events.find((event) => event.id === p.by)?.start)
    .filter(Boolean).map((start) => DAY_NAMES[(keyDate(parseStamp(start).date).getDay() + 6) % 7]));
  const counts = new Map();
  for (const plan of pushed) counts.set(plan.category, (counts.get(plan.category) ?? 0) + plan.end - plan.start);
  const impact = [...counts].map(([id, minutes]) => `${data.categories.find((c) => c.key === id)?.name ?? '카테고리 없음'} ${duration(minutes)}`).join(', ');
  const title = `${days.size === 1 ? `${[...days][0]} ` : ''}일정으로 계획 ${pushed.length}개가 빠졌어요.`;
  return h('section', { class: 'plan-week' }, h('p', { class: 'plan-week__impact' }, title), h('p', { class: 'note' }, impact),
    button('이번 주 맞춰 보기', () => openBalance(week), { kind: 'decide', wide: true }));
}

/** One bar: kept time, the change hatched, 일정 apart, a white mark at the 보통 주, amber at this week's target. */
function barRow(bar) {
  const onlyEvents = bar.usual === 0 && bar.events > 0;
  const color = bar.color ? over(bar.color, 0.8) : 'var(--slate)';
  const scale = Math.max(bar.usual, bar.target, Math.max(bar.now, bar.after) + bar.events, 1) * 1.08;
  const pct = (m) => `${(m / scale) * 100}%`;
  const kept = Math.min(bar.now, bar.after), changed = Math.abs(bar.after - bar.now);
  const total = kept + changed + bar.events;
  const share = (m) => `${(m / Math.max(total, 1)) * 100}%`;
  const fill = h('div', { class: 'cbar__fill', style: { width: pct(total) } },
    kept > 0 ? h('i', { style: { width: share(kept), background: color } }) : null,
    changed > 0 ? h('i', { class: 'hatch', style: { width: share(changed), '--h': bar.after > bar.now ? (bar.color ?? 'var(--slate)') : 'var(--secondary)' } }) : null,
    bar.events > 0 ? h('i', { class: 'evt', style: { width: share(bar.events) } }) : null);
  const track = h('div', { class: 'cbar__track' }, fill,
    onlyEvents ? null : h('span', { class: 'cbar__mark', style: { left: `calc(${pct(bar.usual)} - 1px)` } }),
    bar.target !== bar.usual ? h('span', { class: 'cbar__mark cbar__mark--target', style: { left: `calc(${pct(bar.target)} - 1px)` } }) : null);
  const said = onlyEvents ? `${bar.name}, 일정 ${hours(bar.events)}시간`
    : [bar.name, `지금 ${hours(bar.now)}시간`, bar.after !== bar.now ? `바꾸면 ${hours(bar.after)}시간` : null, `보통 ${hours(bar.usual)}시간`,
      bar.target !== bar.usual ? `이번 주 목표 ${hours(bar.target)}시간` : null, bar.events ? `일정 ${hours(bar.events)}시간` : null].filter(Boolean).join(', ');
  return h('div', { class: 'cbar', role: 'img', 'aria-label': said },
    h('span', { class: 'cbar__name' }, bar.name), track,
    h('div', { class: 'cbar__num' },
      h('b', null, onlyEvents ? hours(bar.events) : bar.after === bar.now ? hours(bar.now) : `${hours(bar.now)} → ${hours(bar.after)}`),
      h('small', null, onlyEvents ? '일정' : bar.target !== bar.usual ? `보통 ${hours(bar.usual)}, 목표 ${hours(bar.target)}` : `보통 ${hours(bar.usual)}`)));
}

function plainRow(title, time, status = null, statusClass = '', detail = null) {
  return h('div', { class: 'srow' },
    h('div', { class: 'srow__top' }, h('span', { class: 'srow__title' }, title), time ? h('span', { class: 'srow__time' }, time) : null),
    status ? h('span', { class: `srow__status ${statusClass}` }, status) : null,
    detail ? h('span', { class: 'srow__detail' }, detail) : null);
}

function changeRow(change, selected, onToggle) {
  return h('label', { class: 'change' }, h('input', { type: 'checkbox', checked: selected, 'aria-label': change.title,
    'aria-describedby': `balance-change-${change.id}`, onchange: onToggle, data: { changeId: change.id } }),
    h('span', { class: 'srow' }, h('span', { class: 'srow__title' }, change.title),
      h('span', { class: 'srow__detail', id: `balance-change-${change.id}` }, change.detail)));
}

export function openBalance(week) {
  let note = null;
  let snapshot;
  let selected;
  let applying = false;
  const weekName = week === mondayOf(now()) ? '이번 주' : '이 주';
  const readSnapshot = () => {
    const data = store.data;
    const doc = store.find('weeks', week);
    if (!doc) return null;
    const read = readWeek(data, doc, nowIn(week, now()));
    return { data, doc, read, report: makeReport(read) };
  };
  function load() {
    snapshot = readSnapshot();
    selected = new Set(snapshot?.report.changes.map((c) => c.id));
  }
  load();
  openSheet({
    title: `${weekName} 맞추기`,
    className: 'sheet--balance',
    render(body, close, api) {
      body.append(h('h2', { class: 'display-title balance-heading' }, `${weekName} 맞추기`));
      if (!snapshot) { body.append(emptyState('이번 주 계획 없음')); return; }
      const { read, report } = snapshot;
      const chosen = report.changes.filter((c) => selected.has(c.id));
      const proposalRow = (c) => changeRow(c, selected.has(c.id), () => {
        selected = toggleProposal(report.changes, selected, c.id);
        api.refresh();
        body.querySelector(`[data-change-id="${c.id}"]`)?.focus({ preventScroll: true });
      });
      const bars = [...report.bars, report.free].map((b) => barRow({ ...b, after: b.now + chosen.reduce((sum, c) => sum + (c.minutes[b.id] ?? 0), 0) }));
      body.append(section('이번 주 시간, 흰 줄이 보통 주', bars));

      if (read.pushedOut.length) {
        body.append(section('빠진 계획', ...read.pushedOut.map((p) => plainRow(p.title, `(${DAY_NAMES[p.day][0]}) ${clock(p.start)}–${clock(p.end)}`))));
      }
      const deadlineChanges = report.changes.filter((c) => c.phase === 'deadline');
      const balance = report.changes.filter((c) => c.phase === 'balance');
      if (report.deadlines.length || read.passed.length) {
        const rows = report.deadlines.map((row) => {
          const needed = deadlineChanges.filter((c) => c.item === row.pool);
          const state = row.status === 'metByChanges' && needed.some((c) => !selected.has(c.id)) ? 'short' : row.status;
          const [status, cls] = STATUS[state](row);
          return plainRow(row.title, dueText(row.due), status, cls, row.note);
        });
        rows.push(...deadlineChanges.map(proposalRow));
        for (const p of read.passed) rows.push(plainRow(p.title, dueText(p.due), p.remaining ? `마감 지남 · ${duration(p.remaining)} 남음` : '마감 지남', ''));
        body.append(section('마감', rows));
      }
      if (balance.length) body.append(section('이렇게 맞추면 어떨까요', balance.map(proposalRow)));
      if (report.left.length) {
        body.append(section('이번 주에는 못 채우는 계획', ...report.left.map((l) => plainRow(`${l.title} ${duration(l.minutes)}`, null, null, '', l.reason))));
      }
      if (note) body.append(h('p', { class: 'warn balance-error', role: 'alert' }, note));
      body.append(h('div', { class: 'actions' },
        report.changes.length ? button(applying ? '적용 중…' : '이대로 바꾸기', () => apply(close, api), { kind: 'decide', wide: true, disabled: applying || !selected.size }) : null,
        button('그대로 두기', () => close(), { kind: 'quiet', wide: true, disabled: applying })));
    },
  });

  function stale(api) {
    note = '이번 주 계획이 바뀌어 제안을 다시 계산했어요.';
    load();
    api.refresh();
  }

  async function apply(close, api) {
    if (applying || !selected.size) return;
    const fresh = readSnapshot();
    if (!fresh || fresh.data !== snapshot.data || JSON.stringify(fresh.report.proposal) !== JSON.stringify(snapshot.report.proposal)) return stale(api);
    const { data, doc, read, report } = fresh;
    const out = applyReport(data, doc, read, report, selected);
    if (out.error) return stale(api);
    const chosen = report.changes.filter((c) => selected.has(c.id));
    applying = true;
    api.refresh();
    try {
      const undoId = await store.write({ put: { weeks: [out.doc] } }, { expectedData: data, undo: '제안 적용',
        log: { kind: 'apply', summary: `이번 주 맞추기 제안 ${chosen.length}개 적용` } });
      applying = false;
      if (!undoId) return stale(api);
      appliedNotice = { week, undoId, title: summaryOf(chosen, read.info) };
      track('app_replan_applied');
      close();
      refresh();
    } catch {
      applying = false;
      note = '제안을 저장하지 못했어요. 다시 시도해 주세요.';
      api.refresh();
    }
  }
}

function summaryOf(chosen, info) {
  const items = new Map();
  for (const c of chosen) {
    if (c.item == null) continue;
    if (!items.has(c.item)) items.set(c.item, new Set());
    items.get(c.item).add(c.day);
  }
  const lines = [...items].map(([item, days]) => {
    const ordered = [...days].sort((a, b) => a - b);
    const when = ordered.length === 1 ? DAY_NAMES[ordered[0]] : `${ordered.map((d) => DAY_NAMES[d][0]).join('·')}요일`;
    return `${when}에 ${info[item]?.title ?? ''}`;
  });
  return lines.length ? `${lines.join(', ')} 배치 완료` : `이번 주 계획 ${chosen.length}개 조정 완료`;
}
