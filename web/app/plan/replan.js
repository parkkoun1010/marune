// 이번 주 맞추기 (§3.3): the week against its 보통 주 per 카테고리, what was pushed out, deadlines, and the engine's
// proposal; 이대로 바꾸기 writes it in one go and 되돌리기 takes it back. Nothing changes without the user's tap.
// As iOS's WeekBalancePlanCard.swift and WeekBalanceSheet.swift, it reads only this week.

import { applyReport, dueText, makeReport, toggleProposal } from '../../core/replan.js';
import { DAY_NAMES, clock, duration, hours, mondayOf, nowIn } from '../../core/time.js';
import { readWeek } from '../../core/week.js';
import { now } from '../clock.js';
import { refresh } from '../shell.js';
import { store } from '../store.js';
import { track } from '../track.js';
import { button, emptyState, h, openSheet, over, section, svg } from '../ui.js';
import { appliedNotice, fell, pushedTitle, undoFailure, weekMark } from './logic/balance.js';

const STATUS = {
  met: () => ['맞출 수 있어요', ''],
  metByChanges: () => ['아래처럼 넣으면 맞춰요', 'is-lavender'],
  short: (row) => [`${duration(row.short)} 모자라요`, 'is-amber'],
  unchecked: () => ['확인하지 못했어요', 'is-amber'],
};

/** What 이대로 바꾸기 changed: { week, undoId, title, detail, mark, failure }, kept while the week holds `mark`. */
let applied = null;

export function renderBalanceCard(data, week, report) {
  if (applied && (applied.week !== week || weekMark(data, week) !== applied.mark)) applied = null;
  if (applied) {
    const notice = applied;
    return h('section', { class: 'plan-week' },
      h('p', { class: 'plan-week__impact', role: 'status' }, notice.title),
      notice.detail ? h('p', { class: 'note' }, notice.detail) : null,
      button('되돌리기', async () => {
        let result;
        try { result = await store.undo(notice.undoId); } catch { result = { ok: false }; }
        if (result.ok) applied = null;
        else {
          // The change stays, and so does its card with what went wrong, until the week changes again.
          notice.failure = undoFailure(result.reason);
          notice.mark = weekMark(store.data, week);
        }
        refresh();
      }, { kind: 'quiet', wide: true }),
      notice.failure ? h('p', { class: 'warn', role: 'alert' }, notice.failure) : null);
  }
  const pushed = report.pushedOut;
  if (!pushed.length) return h('button', { class: 'plan-week-link', type: 'button', onclick: () => openBalance() },
    h('span', null, '이번 주 맞추기'), svg('next', 16));
  return h('section', { class: 'plan-week' }, h('p', { class: 'plan-week__impact' }, pushedTitle(pushed, data.events)),
    h('p', { class: 'note' }, fell(pushed, report.bars)),
    button('이번 주 맞춰 보기', () => openBalance(), { kind: 'decide', wide: true }));
}

/**
 * One bar: kept time, the part with no record lighter, the change hatched, 일정 apart, a white mark at the 보통 주,
 * amber at this week's target.
 */
function barRow(bar) {
  const onlyEvents = bar.usual === 0 && bar.events > 0;
  const color = bar.color ? over(bar.color, 0.8) : 'var(--slate)';
  const scale = Math.max(bar.usual, bar.target, Math.max(bar.now, bar.after) + bar.events, 1) * 1.08;
  const pct = (m) => `${(m / scale) * 100}%`;
  const kept = Math.min(bar.now, bar.after), changed = Math.abs(bar.after - bar.now);
  const unknown = Math.min(bar.unknown, kept);
  const total = kept + changed + bar.events;
  const share = (m) => `${(m / Math.max(total, 1)) * 100}%`;
  const fill = h('div', { class: 'cbar__fill', style: { width: pct(total) } },
    kept > unknown ? h('i', { style: { width: share(kept - unknown), background: color } }) : null,
    unknown > 0 ? h('i', { style: { width: share(unknown), background: color, opacity: '0.45' } }) : null,
    changed > 0 ? h('i', { class: 'hatch', style: { width: share(changed), '--h': bar.after > bar.now ? (bar.color ?? 'var(--slate)') : 'var(--secondary)' } }) : null,
    bar.events > 0 ? h('i', { class: 'evt', style: { width: share(bar.events) } }) : null);
  const track = h('div', { class: 'cbar__track' }, fill,
    onlyEvents ? null : h('span', { class: 'cbar__mark', style: { left: `calc(${pct(bar.usual)} - 1px)` } }),
    bar.target !== bar.usual ? h('span', { class: 'cbar__mark cbar__mark--target', style: { left: `calc(${pct(bar.target)} - 1px)` } }) : null);
  const said = onlyEvents ? `${bar.name}, 일정 ${hours(bar.events)}시간`
    : [bar.name, `지금 ${hours(bar.now)}시간`, bar.after !== bar.now ? `바꾸면 ${hours(bar.after)}시간` : null, `평소 ${hours(bar.usual)}시간`,
      bar.target !== bar.usual ? `이번 주 목표 ${hours(bar.target)}시간` : null, bar.unknown > 0 ? `기록 없음 ${hours(bar.unknown)}시간` : null,
      bar.events ? `일정 ${hours(bar.events)}시간` : null].filter(Boolean).join(', ');
  return h('div', { class: 'cbar', role: 'img', 'aria-label': said },
    h('span', { class: 'cbar__name' }, bar.name), track,
    h('div', { class: 'cbar__num' },
      h('b', null, onlyEvents ? hours(bar.events) : bar.after === bar.now ? hours(bar.now) : `${hours(bar.now)} → ${hours(bar.after)}`),
      h('small', null, onlyEvents ? '일정' : bar.target !== bar.usual ? `평소 ${hours(bar.usual)} · 이번 주 ${hours(bar.target)}` : `평소 ${hours(bar.usual)}`)));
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

/** The sheet over this week (P31: iOS reads only the week of now). */
export function openBalance() {
  const week = mondayOf(now());
  let note = null;
  let snapshot = null;
  let selected = new Set();
  let applying = false;
  const readSnapshot = () => {
    const data = store.data;
    const doc = store.find('weeks', week);
    if (!doc?.usual.slots.length) return null;
    const read = readWeek(data, doc, nowIn(week, now()));
    return { data, doc, read, report: makeReport(read) };
  };
  function load() {
    try {
      snapshot = readSnapshot();
      selected = new Set(snapshot?.report.changes.map((c) => c.id));
    } catch {
      // As iOS, what was read before stays; with nothing read the sheet says there is nothing to fit.
      note = '이번 주를 읽지 못했어요';
    }
  }
  load();
  openSheet({
    title: '이번 주 맞추기',
    className: 'sheet--balance',
    render(body, close, api) {
      if (!snapshot) { body.append(emptyState('이번 주에 맞출 평소 시간표가 없어요')); return; }
      body.append(h('h2', { class: 'display-title balance-heading' }, '이번 주 맞추기'));
      const { read, report } = snapshot;
      const chosen = report.changes.filter((c) => selected.has(c.id));
      const proposalRow = (c) => changeRow(c, selected.has(c.id), () => {
        selected = toggleProposal(report.changes, selected, c.id);
        api.refresh();
        body.querySelector(`[data-change-id="${c.id}"]`)?.focus({ preventScroll: true });
      });
      const bars = [...report.bars, report.free].map((b) => barRow({
        ...b, unknown: read.unknown[b.id] ?? 0, after: b.now + chosen.reduce((sum, c) => sum + (c.minutes[b.id] ?? 0), 0),
      }));
      body.append(section('이번 주 시간, 흰 줄이 평소 시간표', bars));
      // As iOS's minimumScaleFactor(0.7), a long name such as 카테고리 없음 shrinks to fit before it is cut.
      requestAnimationFrame(() => {
        for (const name of body.querySelectorAll('.cbar__name')) {
          for (let size = 16; name.scrollWidth > name.clientWidth && size > 11.2; size -= 0.8) name.style.fontSize = `${size - 0.8}px`;
        }
      });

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
        body.append(section('이번 주에는 못 채워요', ...report.left.map((l) => plainRow(`${l.title} ${duration(l.minutes)}`, null, null, '', l.reason))));
      }
      if (note) body.append(h('p', { class: 'warn balance-error', role: 'alert' }, note));
      body.append(h('div', { class: 'actions' },
        report.changes.length ? button(applying ? '적용 중…' : '이대로 바꾸기', () => apply(close, api), { kind: 'decide', wide: true, disabled: applying || !selected.size }) : null,
        button('그대로 두기', () => close(), { kind: 'quiet', wide: true, disabled: applying })));
    },
  });

  function stale(api) {
    note = '그사이 이번 주가 바뀌어서 다시 맞춰 봤어요';
    load();
    api.refresh();
  }

  async function apply(close, api) {
    if (applying || !selected.size) return;
    let fresh;
    try { fresh = readSnapshot(); } catch { fresh = null; }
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
      const titles = Object.fromEntries(Object.values(read.info).map((it) => [it.key, it.title]));
      applied = { week, undoId, ...appliedNotice(chosen, titles), mark: weekMark(store.data, week), failure: null };
      track('app_replan_applied');
      close();
      refresh();
    } catch {
      applying = false;
      note = '바꾸지 못했어요. 다시 해 주세요.';
      api.refresh();
    }
  }
}
