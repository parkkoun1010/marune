// The Plan tab's 이번 주 list (P18–P22), iOS u1's WeeklyPlanListView: a card for each level with something in it, then
// 잡힌 할 일, then 쉼 folded. A row that can change opens in place to show its controls, one row at a time. A change
// only calls `onEdit` (the caller applies it with applyEdit and renders again) or, for a task's 예상 시간, `onEstimate`;
// the view never writes the store.
//
// weeklyListView(list, { canChange, canSaveEstimates, onEdit(edit), onEstimate(row, minutes | null) }) → Node
//   The root is #weekly-list, each row carries data-row="<row id>". The open row and the open folds are the view's own
//   and last across renders; opening one renders the list again in place.
//
// Web differences: a row a level moves is brought into view without iOS's glide; no layout for accessibility text
// sizes; a stepper is two buttons, as 관리's, where VoiceOver adjusts iOS's one element.

import { estimateChoices } from '../manage/logic.js';
import { h, openMenu, segmented, svg } from '../ui.js';
import { LEVELS, LEVEL_WORDS, captionLines, durationText, levelWord, trailingAmount } from './logic/weekly-list.js';

const KIND_WORDS = { routine: '루틴', project: '프로젝트', task: '할 일' };
const KIND_ICONS = { routine: 'routine', project: 'project', task: 'checklist' };

/** What the view keeps between renders. `pending`: a change that may move its row to another card. */
const view = { openRow: null, showsRest: false, openedOtherTasks: new Set(), pending: null, arrival: null, focus: null };
/** The last render, to render it again in place when the view's own state changes. */
let shown = null;

export function weeklyListView(list, options) {
  arrive(list);
  const node = render(list, options);
  shown = { list, options, node };
  settle(node);
  return node;
}

/** A change made in a row whose level moved it: it is brought into view in its new card, and one moved to 쉼 opens 쉼. */
function arrive(list) {
  const pending = view.pending;
  if (!pending) return;
  if (Date.now() - pending.at > 2000) { view.pending = null; return; }
  const row = list.rows.find((x) => x.id === pending.id);
  if (!row || row.level === pending.level) return;
  view.pending = null;
  if (row.level === 'rest') view.showsRest = true;
  view.arrival = row.id;
}

/** After a render is in place: focus back where it was, and a moved row brought into view (the least scroll). */
function settle(node) {
  if (!view.focus && !view.arrival) return;
  requestAnimationFrame(() => {
    if (!node.isConnected) return;
    if (view.arrival) {
      const smooth = !matchMedia('(prefers-reduced-motion: reduce)').matches;
      node.querySelector(`[data-row="${CSS.escape(view.arrival)}"]`)?.scrollIntoView({ block: 'nearest', behavior: smooth ? 'smooth' : 'auto' });
      view.arrival = null;
    }
    const kept = view.focus;
    view.focus = null;
    // Only focus the render took away, and only soon after the change: focus the person moved stays where it is.
    const lost = !document.activeElement || document.activeElement === document.body;
    if (kept && lost && Date.now() - kept.at < 2000) {
      const rowId = kept.key.slice(0, kept.key.lastIndexOf('|'));
      const target = node.querySelector(`[data-focus="${CSS.escape(kept.key)}"]`);
      // A stepper at its end turns its button off, and 기본으로 goes once used: focus stays near.
      const near = target && !target.disabled ? target
        : target?.parentElement?.querySelector('button:not(:disabled)') ?? node.querySelector(`[data-focus="${CSS.escape(`${rowId}|line`)}"]`);
      near?.focus({ preventScroll: true });
    }
  });
}

/** Renders the last list again in place, after the view's own state changed. */
function refresh() {
  if (!shown?.node.isConnected) return;
  const next = render(shown.list, shown.options);
  shown.node.replaceWith(next);
  shown = { ...shown, node: next };
  settle(next);
}

/** Keeps the focused control of the list to focus again once the list is rendered anew. */
function keepFocus() {
  const active = document.activeElement;
  if (active?.closest?.('#weekly-list') && active.dataset.focus) view.focus = { key: active.dataset.focus, at: Date.now() };
}

function edit(ctx, change, moves = false) {
  keepFocus();
  if (moves) view.pending = { id: change.row.id, level: change.row.level, at: Date.now() };
  ctx.onEdit?.(change);
}

const isOpen = (row) => view.openRow === row.id && row.canChange;

function toggle(row) {
  view.openRow = view.openRow === row.id ? null : row.id;
  keepFocus();
  refresh();
}

function render(list, { canChange = true, canSaveEstimates = false, onEdit = null, onEstimate = null } = {}) {
  const ctx = { list, canSaveEstimates, onEdit, onEstimate };
  const groups = list.levelGroups;
  const rest = groups.find((g) => g.level === 'rest');
  const root = h('section', { id: 'weekly-list', class: 'wl', 'aria-labelledby': 'weekly-list-title' },
    h('h2', { id: 'weekly-list-title', class: 'wl__title' }, '이번 주'),
    groups.filter((g) => g.level !== 'rest').map((g) => levelCard(ctx, g)),
    placedCard(ctx),
    rest ? levelCard(ctx, rest) : null);
  // While planning runs or a result stands every control is off, folds too, and the list still reads (iOS .disabled).
  if (!canChange) for (const b of root.querySelectorAll('button')) b.disabled = true;
  return root;
}

// ---- cards

/** A card titled with its level's word in a band across its top; 쉼's is "쉼 N개", folded until it is opened. */
function card(title, key, children) {
  return h('section', { class: 'wl-card', data: { section: key } },
    title ? h('h3', { class: 'wl-card__band' }, title) : null,
    h('div', { class: 'wl-card__body' }, children));
}

function levelCard(ctx, group) {
  const isRest = group.level === 'rest';
  const body = [];
  if (isRest) {
    body.push(h('h3', { class: 'wl-card__fold' },
      fold(`쉼 ${group.count}개`, view.showsRest, 'rest', () => { view.showsRest = !view.showsRest; }, 'wl-fold--rest')));
  }
  if (!isRest || view.showsRest) {
    group.entries.forEach((entry, i) => body.push(i ? divider() : null, entryView(ctx, entry)));
    if (group.otherTasks.length) body.push(group.entries.length ? divider() : null, otherTasks(ctx, group.otherTasks, 'standalone', null));
  }
  return card(isRest ? null : LEVEL_WORDS[group.level], group.level, body);
}

/** 잡힌 할 일: the tasks of their own already placed, always open, right above 쉼. */
function placedCard(ctx) {
  const rows = ctx.list.placedTasks;
  if (!rows.length) return null;
  return card('잡힌 할 일', 'placed', rows.map((row, i) => [i ? divider() : null, standaloneTaskRow(ctx, row)]));
}

function entryView(ctx, entry) {
  if (entry.kind === 'routine') return routineRow(ctx, entry.row);
  if (entry.kind === 'project') return projectEntry(ctx, entry.section);
  return standaloneTaskRow(ctx, entry.row);
}

/** "다른 할 일 N개", folded; a project's starts where its tasks' names do. */
function otherTasks(ctx, rows, key, project) {
  const open = view.openedOtherTasks.has(key);
  return [
    fold(`다른 할 일 ${rows.length}개`, open, `other:${key}`, () => {
      if (open) view.openedOtherTasks.delete(key); else view.openedOtherTasks.add(key);
    }, project ? 'wl-fold--task' : ''),
    open ? rows.map((row) => (project ? taskRow(ctx, row, project) : standaloneTaskRow(ctx, row))) : null,
  ];
}

// ---- rows

/** A routine: its line ends with its count, and while it is open its level and its 주 N회 and 최소 follow. */
function routineRow(ctx, row) {
  return h('div', { class: 'wl-row', data: { row: row.id } },
    rowLine(ctx, row, trailingAmount(row)),
    more(isOpen(row) ? [levelControl(ctx, row), countsLine(ctx, row)] : [], changeLine(ctx, row)));
}

/** A project: its line ends with the time of the tasks picked under it, and its tasks follow at its level. */
function projectEntry(ctx, section) {
  const project = section.project;
  return h('div', { class: 'wl-project', role: 'group', 'aria-label': project.title },
    h('div', { class: 'wl-row', data: { row: project.id } },
      rowLine(ctx, project, trailingAmount(project)),
      more(isOpen(project) ? [levelControl(ctx, project)] : [], changeLine(ctx, project))),
    section.tasks.map((row) => [divider(true), taskRow(ctx, row, project)]),
    section.otherTasks.length ? [divider(true), otherTasks(ctx, section.otherTasks, project.id, project)] : null);
}

/** A project's task is picked for the week, or left at 쉼, at its project's level; one already placed says when. */
function taskRow(ctx, row, project) {
  if (row.placedStart) return placedRow(ctx, row, project);
  const picked = row.level !== 'rest';
  return h('div', { class: 'wl-task', data: { row: row.id } },
    h('button', {
      type: 'button', class: 'wl-pick', disabled: !row.canChange, 'aria-pressed': String(picked),
      'aria-label': `${row.title}, ${levelWord(row.level, row.kind)}`, data: { focus: `${row.id}|pick` },
      onclick: () => edit(ctx, { kind: 'picked', row, picked: !picked }),
    }, pickGlyph(picked)),
    h('div', { class: 'wl-task__main' },
      h('span', { class: 'wl-task__name' }, row.title), captions(ctx, row, project), changeLine(ctx, row)),
    amountControl(ctx, row));
}

/** A task already placed later this week: when, and no level, since a placed block is changed in the calendar. */
function placedRow(ctx, row, project) {
  return h('div', { class: 'wl-task', data: { row: row.id } },
    h('span', { class: 'wl-task__glyph', 'aria-hidden': 'true' }, svg('today', 18)),
    h('div', { class: 'wl-task__main' },
      h('span', { class: 'wl-task__name' }, row.title), captions(ctx, row, project)));
}

/** A task of its own: its line ends with its amount, and while it is open its level follows. A placed one has neither. */
function standaloneTaskRow(ctx, row) {
  const line = rowLine(ctx, row, null);
  return h('div', { class: 'wl-row', data: { row: row.id } },
    row.placedStart ? line : h('div', { class: 'wl-row__head' }, line, amountControl(ctx, row)),
    more(isOpen(row) ? [levelControl(ctx, row)] : [], changeLine(ctx, row)));
}

/**
 * A row's line: the kind's icon, the name, its captions, and `trailing` at the end. A row that can change is one
 * button that opens and closes its controls, read with its level.
 */
function rowLine(ctx, row, trailing) {
  const lines = captionLines(ctx.list, row, null);
  const content = [
    h('span', { class: 'wl-line__icon', 'aria-hidden': 'true' }, svg(KIND_ICONS[row.kind], 18)),
    h('span', { class: 'wl-line__text' },
      h('span', { class: 'wl-line__name' }, row.title, h('span', { class: 'wl-sr' }, `, ${KIND_WORDS[row.kind]}`)),
      captionSpans(row, lines)),
    trailing ? amount(trailing) : null,
  ];
  if (!row.canChange) return h('div', { class: 'wl-line' }, content);
  const spoken = row.placedStart ? lines.map((l) => `${l}에 잡혀 있어요`) : lines;
  const label = [row.title, KIND_WORDS[row.kind], ...spoken, trailing && [trailing.label, trailing.value].filter(Boolean).join(' '),
    levelWord(row.level, row.kind)].filter(Boolean).join(', ');
  return h('button', {
    type: 'button', class: 'wl-line', 'aria-expanded': String(isOpen(row)), 'aria-label': label, data: { focus: `${row.id}|line` },
    onclick: () => toggle(row),
  }, content);
}

const captions = (ctx, row, project) => captionSpans(row, captionLines(ctx.list, row, project));
/** A placed task's day and time say 잡혀 있어요 to a screen reader, which the glyph or the card says on screen. */
const captionSpans = (row, lines) => lines.map((line) => h('span', { class: 'wl-caption' }, line,
  row.placedStart ? h('span', { class: 'wl-sr' }, '에 잡혀 있어요') : null));

/** "주 4회", "고른 할 일 3시간", "예상 1시간": the word is quiet and the value reads in the text color. */
const amount = ({ label, value }) => h('span', { class: 'wl-amount' },
  h('span', { class: 'wl-amount__label' }, label), value ? h('span', { class: 'wl-amount__value' }, value) : null);

/** What a row shows under its line, where its name starts; null for nothing. */
function more(controls, change) {
  const children = [...controls, change].filter(Boolean);
  return children.length ? h('div', { class: 'wl-more' }, children) : null;
}

// ---- controls

/** The five words; a project says 보류 for 쉼. */
function levelControl(ctx, row) {
  const control = segmented({
    options: LEVELS.map((level) => [level, levelWord(level, row.kind)]), value: row.level, label: `${row.title} 수준`,
    onChange: (level) => { if (level !== row.level) edit(ctx, { kind: 'level', row, level }, true); },
  });
  control.classList.add('wl-seg');
  [...control.children].forEach((option, i) => { option.dataset.focus = `${row.id}|level:${LEVELS[i]}`; });
  return control;
}

/** "주 N회" and, at 집중 or 유지, "최소 …", each with its −|+, on one line under the level. */
function countsLine(ctx, row) {
  const count = row.amount ?? 0;
  const minimum = row.minimum ?? 0;
  const showsMinimum = row.level === 'focus' || row.level === 'maintain';
  return h('div', { class: 'wl-counts' },
    stepper({
      text: `주 ${count}회`, label: `${row.title} 이번 주 횟수`, value: `${count}회`, key: `${row.id}|count`,
      canMinus: count > 0, canPlus: count < 7,
      minus: () => edit(ctx, { kind: 'count', row, count: count - 1 }, true),
      plus: () => edit(ctx, { kind: 'count', row, count: count + 1 }, true),
    }),
    showsMinimum ? stepper({
      text: minimum > 0 ? `최소 ${minimum}회` : '최소 없음', quiet: true, label: `${row.title} 최소 횟수`,
      value: minimum > 0 ? `${minimum}회` : '없음', key: `${row.id}|minimum`,
      canMinus: minimum > 0, canPlus: minimum < Math.max(0, row.amount ?? 0),
      minus: () => edit(ctx, { kind: 'minimum', row, minimum: minimum > 1 ? minimum - 1 : null }),
      plus: () => edit(ctx, { kind: 'minimum', row, minimum: minimum + 1 }),
    }) : null);
}

/** The −|+ pill of 관리 (iOS CompactStepper): 60 × 28 with a 44-wide reach for each half. */
function stepper({ text, quiet = false, label, value, key, canMinus, canPlus, minus, plus }) {
  return h('div', { class: 'wl-step' },
    h('span', { class: `wl-step__text${quiet ? ' is-quiet' : ''}`, 'aria-hidden': 'true' }, text),
    h('div', { class: 'wl-pill', role: 'group', 'aria-label': `${label} ${value}` },
      h('button', { type: 'button', class: 'wl-pill__btn', 'aria-label': `${label} 줄이기`, disabled: !canMinus,
        data: { focus: `${key}-` }, onclick: minus }, '−'),
      h('button', { type: 'button', class: 'wl-pill__btn', 'aria-label': `${label} 늘리기`, disabled: !canPlus,
        data: { focus: `${key}+` }, onclick: plus }, '+')));
}

/**
 * A task's amount: 남은 시간 for a begun task, kept for this week, and 예상 시간 otherwise, a fact of the task saved at
 * once; the words alone when 예상 cannot be saved here.
 */
function amountControl(ctx, row) {
  const shownAmount = trailingAmount(row);
  if (row.isBegun) {
    return durationMenu(row, shownAmount, `${row.title} 남은 시간`, 'remaining', !row.canChange,
      (minutes) => edit(ctx, { kind: 'remaining', row, minutes }));
  }
  if (ctx.canSaveEstimates) {
    return durationMenu(row, shownAmount, `${row.title} 예상 시간`, 'estimate', false, (minutes) => {
      if (minutes !== row.estimate) { keepFocus(); ctx.onEstimate?.(row, minutes); }
    });
  }
  return h('span', { class: 'wl-static' }, amount(shownAmount));
}

/** 없음 and every quarter hour to 4시간, with the current length where it falls, checked. */
function durationMenu(row, shownAmount, label, key, disabled, choose) {
  const minutes = shownAmount.minutes;
  const node = h('button', {
    type: 'button', class: 'wl-menu', disabled, 'aria-haspopup': 'menu', data: { focus: `${row.id}|${key}` },
    'aria-label': `${label}, ${minutes == null ? '없음' : durationText(minutes)}`,
    onclick: () => openMenu(node, [
      { label: '없음', checked: minutes == null, run: () => choose(null) },
      ...estimateChoices(minutes).map((m) => ({ label: durationText(m), checked: m === minutes, run: () => choose(m) })),
    ], label),
  }, amount(shownAmount), svg('updown', 12));
  return node;
}

/** "이번 주만" and 기본으로, on a row whose week differs from its default. */
function changeLine(ctx, row) {
  if (!row.isThisWeekOnly) return null;
  return h('div', { class: 'wl-change' },
    h('span', { class: 'wl-change__note' }, '이번 주만'),
    h('button', { type: 'button', class: 'wl-change__reset', 'aria-label': `${row.title} 기본으로`, data: { focus: `${row.id}|reset` },
      onclick: () => edit(ctx, { kind: 'reset', row }, true) }, '기본으로'));
}

function fold(text, open, key, change, extra) {
  return h('button', {
    type: 'button', class: `wl-fold${extra ? ` ${extra}` : ''}`, 'aria-expanded': String(open), data: { focus: `fold:${key}` },
    onclick: () => { change(); keepFocus(); refresh(); },
  }, h('span', null, text), shape('svg', { viewBox: '0 0 24 24', width: 14, height: 14, 'aria-hidden': 'true' },
    shape('path', { d: open ? 'M6 15l6-6 6 6' : 'M6 9l6 6 6-6' })));
}

/** A line between items; between a project's tasks it starts where their names do. */
const divider = (task = false) => h('div', { class: `wl-divider${task ? ' wl-divider--task' : ''}`, 'aria-hidden': 'true' });

function shape(tag, attrs, ...children) {
  const node = document.createElementNS('http://www.w3.org/2000/svg', tag);
  for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v);
  node.append(...children);
  return node;
}

/** A filled amber circle with a check when picked, an empty one otherwise. */
function pickGlyph(picked) {
  const box = { viewBox: '0 0 24 24', width: 26, height: 26, 'aria-hidden': 'true' };
  return picked
    ? shape('svg', box, shape('circle', { cx: 12, cy: 12, r: 10, class: 'wl-pick__fill' }), shape('path', { d: 'M7.5 12.5l3 3 6-6.5', class: 'wl-pick__check' }))
    : shape('svg', box, shape('circle', { cx: 12, cy: 12, r: 10 }));
}
