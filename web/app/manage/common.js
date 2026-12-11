// What the 관리 screens share: today's date from the app's clock, a list sheet that redraws after every store change,
// one way to write a change (logged, undoable, failure shown), and the pickers for category and project.

import { PROJECT_STATUSES } from '../../core/model.js';
import { dateKey, stamp } from '../../core/time.js';
import { now } from '../clock.js';
import { store } from '../store.js';
import { button, errorLine, h, openMenu, openSheet, over, svg, timeSelect, toast } from '../ui.js';
import { categoryGlyph } from './category-icons.js';
import { categoryLook, pickerTitle, projectChoices, reorder, subCategories, topCategories } from './logic.js';

export const today = () => dateKey(now());
export const nowIso = () => now().toISOString();
/** The app's now as plans are timed: 'YYYY-MM-DDTHH:MM'. */
export const nowStamp = () => { const d = now(); return stamp(dateKey(d), d.getHours() * 60 + d.getMinutes()); };

/** "‘운동’ 루틴 보관" */
export const said = (name, kind, verb) => `‘${name}’ ${kind} ${verb}`;

/**
 * A full sheet that draws itself again after every store change while it is open. `onAdd` is the + of its bar, named
 * `addLabel`; `direct` gives it the look of a + form opened at one kind, with 닫기 (iOS's DirectAddFlowView). `pull`
 * lets a pull down from its top draw it again, as iOS's refreshable list (C6).
 */
export function liveSheet({ title, render, onClose = null, onBack = null, onAdd = null, addLabel = undefined, headerActions = [], direct = false, closeLabel = undefined, pull = false }) {
  let off = () => {};
  let footer;
  const api = openSheet({ title, full: true, onBack, onAdd, addLabel, headerActions, closeLabel, className: direct ? 'sheet--direct-add' : '', render(body, close, sheet) {
    footer?.remove();
    body.classList.add('m-body');
    render(body, close, sheet);
    footer = body.querySelector('.m-dock');
    if (footer) body.after(footer);
  }, onClose: () => { off(); onClose?.(); } });
  off = store.subscribe(() => api.refresh());
  // The + of the bar is where the first-use guide points when the list is a step (coach.js).
  if (onAdd) api.body.parentElement.querySelector(`:scope > :is(.management-toolbar, .sheet__bar) [aria-label="${addLabel ?? '추가'}"]`)?.setAttribute('data-coach-target', '');
  if (pull) pullToRefresh(api);
  return api;
}

/**
 * A touch pull down from the top of the sheet's list, past 64px, draws it again from the store, with a spinner that
 * opens with the pull (today.js startPullToRead does the same for Today).
 */
function pullToRefresh(api) {
  const PULL = 64;
  const { body } = api;
  const spinner = h('div', { class: 'm-pull', 'aria-hidden': 'true' }, h('span', { class: 'm-pull__spin' }));
  let from = null;
  let pulled = 0;
  body.classList.add('m-pullable');
  body.addEventListener('touchstart', (e) => {
    from = e.touches.length === 1 && body.scrollTop <= 0 ? e.touches[0].clientY : null;
    pulled = 0;
  }, { passive: true });
  body.addEventListener('touchmove', (e) => {
    if (from == null) return;
    pulled = Math.max(0, e.touches[0].clientY - from);
    if (!spinner.isConnected) body.prepend(spinner);
    spinner.style.setProperty('--pull', String(Math.min(pulled, PULL + 16)));
    spinner.classList.toggle('is-ready', pulled >= PULL);
  }, { passive: true });
  const release = () => {
    if (from == null) return;
    from = null;
    if (pulled < PULL) { spinner.remove(); return; }
    api.refresh();
    spinner.classList.add('is-reading');
    body.prepend(spinner);
    setTimeout(() => spinner.remove(), 600);
  };
  body.addEventListener('touchend', release);
  body.addEventListener('touchcancel', release);
}

/** What an empty list shows, as iOS's ContentUnavailableView: its drawing, a bold line, and a quieter one. */
export function unavailable(title, text = null, icon = null) {
  return h('div', { class: 'empty m-unavailable' }, icon ? glyph(icon, 44) : null, h('p', { class: 'm-unavailable__title' }, title),
    text ? h('p', null, text) : null);
}

/**
 * Writes one change as a 계획 기준 변경 entry that 되돌리기 can take back. Resolves true once stored; a failure shows a
 * toast and resolves false. `undoToast` offers 되돌리기 right away.
 */
export async function save(patch, { label, summary, undoToast = false }) {
  try {
    await store.write(patch, { undo: label, log: { kind: 'baseline', summary } });
  } catch (err) {
    console.error(err);
    toast('저장하지 못했어요. 다시 시도해 주세요.');
    return false;
  }
  if (undoToast) toast(`${summary}했어요.`, { label: '되돌리기', run: undo });
  return true;
}

async function undo() {
  const r = await store.undo();
  toast(r.ok ? '되돌렸어요.' : r.reason === 'empty' ? '되돌릴 변경 사항이 없어요.' : '이후에 수정한 내용이 있어 되돌릴 수 없어요.');
}

/** The colored square of a category (its color at the project-block strength over midnight). */
export function tile(color, size = 20, icon = null) {
  return h('span', { class: 'm-tile', style: { width: `${size}px`, height: `${size}px`, background: over(color, 0.8) }, 'aria-hidden': 'true' },
    icon ? categoryGlyph(icon, Math.round(size * 0.65)) : null);
}

/**
 * A labeled group around buttons (segmented, days, a stepper) or plain text. ui.js's field() is a <label>, which
 * names the first button inside it after the label, so it is kept for inputs and selects.
 */
export function group(label, control, { hint = null } = {}) {
  return h('div', { class: 'field', role: 'group', 'aria-label': label }, h('span', { class: 'field__label', 'aria-hidden': 'true' }, label), control,
    hint ? h('span', { class: 'field__hint' }, hint) : null);
}

/** ui.js's error line that also scrolls itself into view, since a long form can put it below the fold. */
export function errorBox() {
  const line = errorLine();
  const show = line.show;
  line.show = (text) => {
    show(text);
    if (text) line.scrollIntoView({ block: 'nearest' });
  };
  return line;
}

/** Lines under a row's title, one fact each. */
export const lines = (...facts) => {
  const kept = facts.filter(Boolean);
  return kept.length ? h('span', { class: 'm-lines' }, kept.map((f) => h('span', null, f))) : null;
};

/** A row that opens or folds a group, as "보류 3개". */
export function foldRow(title, open, onToggle) {
  return h('button', { type: 'button', class: 'row row--tap m-fold', 'aria-expanded': String(open), onclick: onToggle },
    h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, title)),
    h('span', { class: 'm-fold__mark', 'aria-hidden': 'true' }));
}

/** The screen's main action, kept at the bottom of the sheet within the thumb's reach. */
export const dock = (...buttons) => h('div', { class: 'm-dock' }, buttons);

/** An on/off switch with its label, the whole line a button. */
export function toggle(label, on, onChange) {
  return h('button', { type: 'button', class: 'm-switch', role: 'switch', 'aria-checked': String(on), onclick: () => onChange(!on) },
    h('span', null, label), h('span', { class: 'm-switch__track', 'aria-hidden': 'true' }));
}

/** A select of [value, label] pairs; '' stands for null. */
export function select(options, value, onChange, label = null) {
  return h('select', { class: 'select', 'aria-label': label, onchange: (e) => onChange(e.target.value === '' ? null : e.target.value) },
    options.map(([v, text]) => h('option', { value: v ?? '', selected: (v ?? '') === (value ?? '') }, text)));
}

/**
 * 카테고리 and, when it has any, 세부 카테고리, as one stored key (the 세부 카테고리's when one is chosen). A category the
 * item keeps that is archived is shown last, so a save that does not touch it keeps it. `none` allows no category;
 * `onNew` adds 새 카테고리, which makes one and picks it; as cards (a + form) it is 새 카테고리 만들기 at the end of the
 * cards, as iOS's DirectAddAreaPicker. `subs: false` leaves 세부 카테고리 out (+ 일정 has none, A26).
 */
export function categoryPicker(data, value, onChange, { none = false, onNew = null, cards = false, subs: withSubs = true } = {}) {
  const look = categoryLook(data, value);
  const top = look.key;
  const tops = topCategories(data);
  const options = [...(none ? [[null, '없음']] : top ? [] : [[null, '고르기']]), ...tops.map((c) => [c.key, c.name])];
  if (top && !tops.some((c) => c.key === top)) options.push([top, `${categoryLook(data, top).name} (보관됨)`]);
  const subs = top ? subCategories(data, top) : [];
  const sub = value && value !== top ? data.categories.find((c) => c.key === value) : null;
  const subOptions = [[null, '없음'], ...subs.map((c) => [c.key, c.name])];
  if (sub && !subs.some((c) => c.key === sub.key)) subOptions.push([sub.key, `${sub.name} (보관됨)`]);
  const create = cards && onNew ? h('button', { type: 'button', class: 'm-create', onclick: onNew }, glyph('plus', 16), '새 카테고리 만들기') : null;
  // The cards have no 고르기: nothing is checked until one is picked.
  if (cards && (tops.length || create)) return h('div', { class: 'form' },
    pickCards('카테고리', options.filter(([key, name]) => key != null || name !== '고르기'), top, onChange, (key) => {
      // A 카테고리 with no icon draws a circle, as every iOS screen does (LifeAreaIconTile with symbolName ?? "circle").
      const { color, icon } = categoryLook(data, key);
      return key ? tile(color, 28, icon ?? 'circle') : null;
    }, null, [tops.length ? null : h('p', { class: 'note' }, '먼저 이 항목이 속할 카테고리를 만들어 주세요.'), create]),
    withSubs && subOptions.length > 1 ? pickCards('세부 카테고리', subOptions, sub?.key ?? null, (key) => onChange(key ?? top)) : null);
  return h('div', { class: 'form' },
    h('label', { class: 'field' }, h('span', { class: 'field__label' }, '카테고리'),
      h('span', { class: 'm-pick' }, tile(look.color, 20, look.icon), select(options, top, (key) => onChange(key), '카테고리'))),
    subOptions.length > 1 ? h('label', { class: 'field' }, h('span', { class: 'field__label' }, '세부 카테고리'),
      select(subOptions, sub?.key ?? null, (key) => onChange(key ?? top), '세부 카테고리')) : null,
    onNew ? h('div', { class: 'm-inline' }, button('새 카테고리', onNew, { kind: 'plain', small: true })) : null);
}

/** The category an item follows from its project, as one row that cannot be changed here. */
export function lockedCategory(data, key, note = '프로젝트의 카테고리를 따라요.') {
  const look = categoryLook(data, key);
  return h('div', { class: 'field' }, h('span', { class: 'field__label' }, '카테고리'),
    h('span', { class: 'm-locked' }, tile(look.color, 20, look.icon), h('span', null, look.name ?? '없음')),
    h('span', { class: 'field__hint' }, note));
}

/**
 * 프로젝트: 없음, then the projects an item may join; one it keeps that is done or archived is shown last. `related`
 * draws + 할 일's cards (iOS's DirectAddProjectPicker): 관련 프로젝트, 프로젝트 없이 추가, and each title with its 카테고리.
 */
export function projectPicker(data, value, onChange, { cards = false, related = false } = {}) {
  const { offered, current } = projectChoices(data, value);
  if (!offered.length && !current && !related) return null;
  const categoryNote = (key) => {
    const category = categoryLook(data, data.projects.find((p) => p.key === key)?.category).name;
    return category ? `카테고리 · ${category}` : null;
  };
  if (related) {
    const listed = [[null, '프로젝트 없이 추가'], ...offered.map((p) => [p.key, p.title]), ...(current ? [[current.key, pickerTitle(current)]] : [])];
    return pickCards('관련 프로젝트', listed, value, onChange, null, (key) => (key == null ? '카테고리를 직접 고르기' : categoryNote(key)));
  }
  // As cards (iOS's LifeFrameProjectPicker) a title has no (보류).
  const options = [[null, '없음'], ...offered.map((p) => [p.key, p.status === 'hold' && !cards ? `${p.title} (보류)` : p.title])];
  if (current) options.push([current.key, `${current.title} (${current.archived ? '보관됨' : PROJECT_STATUSES[current.status]})`]);
  if (cards) return pickCards('프로젝트', options, value, onChange, null, categoryNote);
  return h('label', { class: 'field' }, h('span', { class: 'field__label' }, '프로젝트'), select(options, value, onChange, '프로젝트'));
}

let pickCardGroup = 0;
function pickCards(label, options, value, onChange, mark, note, extra = null) {
  const name = `pick-${++pickCardGroup}`;
  return h('fieldset', { class: 'm-pick-cards', 'aria-label': label },
    h('span', { class: 'm-pick-cards__label', 'aria-hidden': 'true' }, label),
    options.map(([key, title]) => {
      const focusKey = `${label}-${key ?? ''}`;
      const detail = note?.(key);
      return h('label', { class: 'm-pick-card' },
        h('input', { type: 'radio', name, value: key ?? '', checked: key === value,
          data: { focusKey }, onchange: (event) => {
            const sheet = event.target.closest('.sheet__body');
            onChange(key);
            sheet.querySelector(`[data-focus-key="${CSS.escape(focusKey)}"]`)?.focus({ preventScroll: true });
          } }),
        h('span', { class: 'm-pick-card__check', 'aria-hidden': 'true' }, svg('check', 13)), mark?.(key),
        h('span', { class: 'm-pick-card__copy' }, title, detail ? h('small', null, detail) : null));
    }), extra);
}

/**
 * 카테고리 as iOS's RequiredLifeAreaPicker: its caption, a box that opens the 카테고리 menu (amber until one is picked),
 * and 새 카테고리 만들기, which runs `onNew` (making one and picking it).
 */
export function requiredCategory(data, value, pick, onNew) {
  const look = categoryLook(data, value);
  const box = h('button', { type: 'button', class: `m-required__box${look.key ? '' : ' m-required__box--empty'}`, 'aria-haspopup': 'menu',
    'aria-label': `카테고리 ${look.name ?? '카테고리를 선택해 주세요'}` },
  look.key ? tile(look.color, 26, look.icon ?? 'circle') : glyph('grid', 18), h('span', null, look.name ?? '카테고리를 선택해 주세요'), glyph('updown', 14));
  box.addEventListener('click', () => openMenu(box, topCategories(store.data).map((c) => ({
    label: c.name, icon: tile(c.color, 20, c.icon ?? 'circle'), checked: c.key === look.key, run: () => pick(c.key),
  })), '카테고리'));
  return h('div', { class: 'row m-required' }, h('span', { class: 'm-required__caption' }, '카테고리'), box,
    h('button', { type: 'button', class: 'm-create', onclick: onNew }, glyph('plus', 16), '새 카테고리 만들기'));
}

export function textArea({ value = '', max = 2000, placeholder = '', onInput }) {
  return h('textarea', { maxlength: max, placeholder, rows: 3, oninput: (e) => onInput(e.target.value) }, value);
}

/** A form line of one text field, named by its placeholder as iOS's TextField is. */
export function inputRow(input, label) {
  input.setAttribute('aria-label', label);
  return h('div', { class: 'row m-input-row' }, input);
}

/** A row of a reorder list: the name, then ↑ and ↓, each a full touch target. */
function reorderRow(title, lead, onUp, onDown) {
  return h('div', { class: 'row m-order' }, lead, h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, title)),
    h('button', { type: 'button', class: 'm-order__btn', onclick: onUp, disabled: !onUp, 'aria-label': `${title} 위로` }, '↑'),
    h('button', { type: 'button', class: 'm-order__btn', onclick: onDown, disabled: !onDown, 'aria-label': `${title} 아래로` }, '↓'));
}

/**
 * Lets `handle` drag `row` up and down among its siblings, as iOS's onMove: on release `move(index)` gets the row's new
 * place among them. 순서 변경 (C27) and 카테고리 정하기 (S29) use it.
 */
export function dragToReorder(row, handle, move) {
  handle.addEventListener('pointerdown', (e) => {
    if (e.button !== 0) return;
    e.preventDefault();
    handle.setPointerCapture(e.pointerId);
    const list = row.parentElement;
    row.classList.add('is-dragging');
    // The row goes before the first other row whose middle is below the pointer. The rows it passes move around it:
    // moving the row itself would take it out of the page for a moment and lose the pointer.
    const follow = (ev) => {
      const rows = [...list.children];
      const from = rows.indexOf(row);
      const others = rows.filter((n) => n !== row);
      const at = others.findIndex((n) => {
        const r = n.getBoundingClientRect();
        return ev.clientY < r.top + r.height / 2;
      });
      const to = at === -1 ? others.length : at;
      if (to < from) row.after(...rows.slice(to, from));
      else if (to > from) row.before(...rows.slice(from + 1, to + 1));
    };
    const drop = () => {
      handle.removeEventListener('pointermove', follow);
      handle.removeEventListener('pointerup', drop);
      handle.removeEventListener('pointercancel', drop);
      row.classList.remove('is-dragging');
      move([...list.children].indexOf(row));
    };
    handle.addEventListener('pointermove', follow);
    handle.addEventListener('pointerup', drop);
    handle.addEventListener('pointercancel', drop);
  });
}

/** The rows of one list in its shown order; ↑ and ↓ write the move at once. */
export function reorderRows(collection, list, { name, lead = () => null, summary }) {
  const move = (doc, offset) => async () => {
    const patch = reorder(collection, list, doc.key ?? doc.id, offset);
    if (patch) await save(patch, { label: '순서 변경', summary });
  };
  return list.map((d, i) => reorderRow(name(d), lead(d), i > 0 ? move(d, -1) : null, i < list.length - 1 ? move(d, 1) : null));
}

// ---- the 프로젝트 and 할 일 screens as iOS draws them (2026-12-10)

/** Drawings in the place of the SF Symbols iOS uses: [path, filled] pairs on a 24 grid. */
const GLYPHS = {
  plus: [['M12 5v14M5 12h14']],
  more: [['M5.5 12h.01 M12 12h.01 M18.5 12h.01']],
  archive: [['M3.5 4.5h17v4.5h-17z M5 9v10.5h14V9 M10 13h4']],
  reorder: [['M8 19.5v-15 M4.5 8 8 4.5 11.5 8 M16 4.5v15 M12.5 16l3.5 3.5 3.5-3.5']],
  routine: [['M4 12a8 8 0 0 1 13.7-5.6L20 9 M20 4v5h-5 M20 12a8 8 0 0 1-13.7 5.6L4 15 M4 20v-5h5']],
  calendar: [['M4 5.5h16v14.5H4z M4 10h16 M8 3v4 M16 3v4']],
  calendarPlus: [['M20 11V5.5H4V20h8 M4 10h16 M8 3v4 M16 3v4 M18 14v6 M15 17h6']],
  calendarMinus: [['M20 11V5.5H4V20h8 M4 10h16 M8 3v4 M16 3v4 M15 17h6']],
  checklist: [['M10 6.5h10 M10 12h10 M10 17.5h10 M3.5 6.5 5 8l2.5-2.5 M3.5 12 5 13.5 7.5 11 M3.5 17.5 5 19l2.5-2.5']],
  diamond: [['M12 3.5 19.5 12 12 20.5 4.5 12z', true]],
  link: [['M10.5 13.5a3.5 3.5 0 0 0 5 0l3-3a3.5 3.5 0 0 0-5-5l-1 1 M13.5 10.5a3.5 3.5 0 0 0-5 0l-3 3a3.5 3.5 0 0 0 5 5l1-1']],
  chevronDown: [['M6.5 9.5 12 15l5.5-5.5']],
  chevronUp: [['M6.5 14.5 12 9l5.5 5.5']],
  chevronLeft: [['M14.5 6.5 9 12l5.5 5.5']],
  chevronRight: [['M9.5 6.5 15 12l-5.5 5.5']],
  updown: [['M8.5 9.5 12 6l3.5 3.5 M8.5 14.5 12 18l3.5-3.5']],
  todo: [['M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18Z']],
  doing: [['M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18Z'], ['M12 3a9 9 0 0 0 0 18Z', true]],
  hold: [['M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18Z M10 9v6 M14 9v6']],
  done: [['M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18Z', true], ['M8 12.5l2.7 2.7L16 9.8']],
  grid: [['M4 4h6.5v6.5H4z M13.5 4H20v6.5h-6.5z M4 13.5h6.5V20H4z M13.5 13.5H20V20h-6.5z']],
  restore: [['M9 14 4.5 9.5 9 5 M4.5 9.5H15a4.5 4.5 0 0 1 0 9h-3']],
  trash: [['M4.5 6.5h15 M9.5 6.5V4.5h5v2 M6.5 6.5l1 13h9l1-13 M10.5 10.5v6 M13.5 10.5v6']],
  target: [['M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18Z M12 16.5a4.5 4.5 0 1 0 0-9 4.5 4.5 0 0 0 0 9Z M12 12h.01']],
  // 관리 › 카테고리 (2026-12-10): tag, tag.badge.plus, checkmark.circle, and ellipsis.circle.
  tag: [['M3.5 12.5V4h8.5l8.5 8.5-8 8L3.5 12.5Z M8 8h.01']],
  tagPlus: [['M3.5 11.5V4h7.5l7 7 M3.5 11.5l7.5 7.5 M7.5 7.5h.01 M18 14v6 M15 17h6']],
  checkCircle: [['M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18Z M8 12.5l2.7 2.7L16 9.8']],
  moreCircle: [['M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18Z M8 12h.01 M12 12h.01 M16 12h.01']],
  // 관리 › 보호 일정's empty list (iOS's shield).
  shield: [['M12 3 5 6v5c0 4 3 7 7 10 4-3 7-6 7-10V6z']],
};

export function glyph(name, size = 18) {
  const ns = 'http://www.w3.org/2000/svg';
  const node = document.createElementNS(ns, 'svg');
  node.setAttribute('viewBox', '0 0 24 24');
  node.setAttribute('width', size);
  node.setAttribute('height', size);
  node.setAttribute('aria-hidden', 'true');
  node.setAttribute('class', `m-icon m-icon--${name}`);
  for (const [d, filled] of GLYPHS[name]) {
    const path = document.createElementNS(ns, 'path');
    path.setAttribute('d', d);
    if (filled) path.setAttribute('class', 'm-icon__fill');
    node.append(path);
  }
  return node;
}

/** A button of a sheet's bar with a drawing, named by `label` (an iOS toolbar item); `lead` puts it first. */
export function toolButton(icon, label, onClick, { lead = false } = {}) {
  return h('button', { type: 'button', class: `icon-btn icon-btn--plain${lead ? ' m-bar-lead' : ''}`, 'aria-label': label, title: label, onclick: onClick },
    glyph(icon, 22));
}

/**
 * One line of a summary, as iOS's ProjectMenuRow: the name, then the value as a button that opens `items()` (openMenu's
 * items) where it stands. `text` is the value as words when `value` is not.
 */
export function menuRow(name, value, items, { text = null, tone = null } = {}) {
  const open = h('button', { type: 'button', class: `m-menu-row__value${tone ? ` m-menu-row__value--${tone}` : ''}`,
    'aria-haspopup': 'menu', 'aria-label': `${name} ${text ?? value}` }, value, glyph('updown', 14));
  open.addEventListener('click', () => openMenu(open, items(), name));
  return h('div', { class: 'row m-menu-row' }, h('span', { class: 'm-menu-row__name' }, name), open);
}

/** A line that follows something else and cannot be changed here, with the link mark (iOS's lockedRow). */
export function lockedRow(name, value, lead = null) {
  return h('div', { class: 'row m-menu-row' }, h('span', { class: 'm-menu-row__name' }, name),
    h('span', { class: 'm-menu-row__value m-menu-row__value--locked', 'aria-label': `${name} ${value}, 프로젝트를 따라요` }, lead, value, glyph('link', 14)));
}

/** 마감 as iOS's rows: the value opens a calendar below it, where a day saves, with 오늘로 정하기 or 마감 없애기. */
export function deadlineRows({ text, value, open, onToggle, onPick, onToday, onClear }) {
  return [
    h('div', { class: 'row m-menu-row' }, h('span', { class: 'm-menu-row__name' }, '마감'),
      h('button', { type: 'button', class: 'm-menu-row__value', 'aria-expanded': String(open), 'aria-label': `마감 ${text}`, onclick: onToggle },
        text, glyph(open ? 'chevronUp' : 'chevronDown', 14))),
    open ? h('div', { class: 'm-deadline' }, calendarPicker(value, today(), onPick),
      value ? h('button', { type: 'button', class: 'm-create', onclick: onClear }, glyph('calendarMinus', 18), '마감 없애기')
        : h('button', { type: 'button', class: 'm-create', onclick: onToday }, glyph('calendarPlus', 18), '오늘로 정하기')) : null,
  ];
}

/** A month in place, as iOS's graphical DatePicker in Korean (Sunday first). A day calls onPick('YYYY-MM-DD'). */
export function calendarPicker(value, todayKey, onPick) {
  let month = (value ?? todayKey).slice(0, 7);
  const root = h('div', { class: 'm-calendar' });
  const shift = (n) => {
    const [y, m] = month.split('-').map(Number);
    const d = new Date(y, m - 1 + n, 1);
    month = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
    draw();
  };
  function draw() {
    const [y, m] = month.split('-').map(Number);
    const cells = Array.from({ length: new Date(y, m - 1, 1).getDay() }, () => h('span'));
    for (let d = 1; d <= new Date(y, m, 0).getDate(); d++) {
      const key = `${month}-${String(d).padStart(2, '0')}`;
      cells.push(h('button', { type: 'button', class: 'm-calendar__day', 'aria-pressed': String(key === value?.slice(0, 10)),
        'aria-current': key === todayKey ? 'date' : null, 'aria-label': `${m}월 ${d}일`, onclick: () => onPick(key) }, String(d)));
    }
    root.replaceChildren(
      h('div', { class: 'm-calendar__head' }, h('span', { class: 'm-calendar__month' }, `${y}년 ${m}월`),
        h('button', { type: 'button', class: 'm-calendar__nav', 'aria-label': '이전 달', onclick: () => shift(-1) }, glyph('chevronLeft', 20)),
        h('button', { type: 'button', class: 'm-calendar__nav', 'aria-label': '다음 달', onclick: () => shift(1) }, glyph('chevronRight', 20))),
      h('div', { class: 'm-calendar__grid' }, ['일', '월', '화', '수', '목', '금', '토'].map((w) => h('span', { class: 'm-calendar__dow' }, w)), cells));
  }
  draw();
  return root;
}

/** 메모 as iOS's ProjectNotesSection: the text, or 없음, and the pencil that edits it. */
export function notesSection(text, onEdit) {
  return h('section', { class: 'group' }, h('h2', { class: 'group__title' }, '메모'),
    h('div', { class: 'group__body' }, h('div', { class: 'row m-notes' },
      h('span', { class: `m-notes__text${text ? '' : ' m-notes__text--none'}` }, text || '없음'),
      h('button', { type: 'button', class: 'icon-btn icon-btn--plain', 'aria-label': '메모 편집', title: '메모 편집', onclick: onEdit }, svg('pencil', 18)))));
}

/** The 메모 sheet: one field, 취소 and 저장; `save(text)` resolves true once stored, which closes it. */
export function openNotesSheet(value, save) {
  let text = value ?? '';
  openSheet({
    title: '메모', closeLabel: '취소',
    render(body, close) {
      body.classList.add('m-body');
      body.append(h('div', { class: 'form' },
        textArea({ value: text, placeholder: '메모', onInput: (v) => { text = v; } }),
        h('div', { class: 'actions' }, button('저장', async () => { if (await save(text.trim())) close(); }, { kind: 'primary', wide: true }))));
      requestAnimationFrame(() => body.querySelector('textarea')?.focus());
    },
  });
}

/**
 * The sheet's title as a button that offers 이름 바꾸기, which edits the name where it stands (iOS's renamable
 * navigation title): Enter or leaving the field saves a changed name that is not empty, Esc keeps the old one.
 */
export function renamable(api, title, onRename) {
  const heading = api.body.parentElement.querySelector('.sheet__title');
  if (!heading || heading.querySelector('input')) return;
  const open = h('button', { type: 'button', class: 'm-title', 'aria-haspopup': 'menu' }, title, glyph('chevronDown', 16));
  open.addEventListener('click', () => openMenu(open, [{ label: '이름 바꾸기', icon: svg('pencil', 18), run: edit }], title));
  heading.replaceChildren(open);
  function edit() {
    const input = h('input', { type: 'text', class: 'm-title__input', value: title, maxlength: 100, 'aria-label': '이름' });
    let done = false;
    const finish = (keep) => {
      if (done) return;
      done = true;
      const next = input.value.trim();
      heading.replaceChildren(open);
      if (keep && next && next !== title) onRename(next);
    };
    input.addEventListener('keydown', (e) => {
      if (e.key === 'Enter') { e.preventDefault(); finish(true); }
      if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); finish(false); }
    });
    input.addEventListener('blur', () => finish(true));
    heading.replaceChildren(input);
    input.focus();
    input.select();
  }
}

/**
 * A row that slides left to show one action, as iOS's swipeActions (보관, 삭제). Tab reaches the action after the row,
 * and focusing it slides the row open. A slide does not open the row.
 */
export function swipeAction(row, { label, icon, tone, run }) {
  const action = h('button', { type: 'button', class: `m-swipe__action m-swipe__action--${tone}`, 'aria-label': label, onclick: () => { shut(); run(); } },
    glyph(icon, 22), h('span', { class: 'm-swipe__label' }, label));
  const wrap = h('div', { class: 'm-swipe' }, row, action);
  const WIDTH = 88;
  let drag = null;
  let open = false;
  let slid = false;
  const place = (x, animate) => {
    row.style.transition = animate ? '' : 'none';
    row.style.transform = x ? `translateX(${x}px)` : '';
    wrap.classList.toggle('is-shown', Boolean(x));
  };
  const shut = () => { open = false; wrap.classList.remove('is-open'); place(0, true); };
  row.addEventListener('pointerdown', (e) => {
    if (e.button !== 0) return;
    drag = { x: e.clientX, y: e.clientY, id: e.pointerId, moving: false, dx: 0 };
    slid = false;
  });
  row.addEventListener('pointermove', (e) => {
    if (!drag || e.pointerId !== drag.id) return;
    const mx = e.clientX - drag.x;
    const my = e.clientY - drag.y;
    if (!drag.moving) {
      if (Math.abs(my) > 10 && Math.abs(my) > Math.abs(mx)) { drag = null; return; }
      if (Math.abs(mx) < 10) return;
      drag.moving = true;
      row.setPointerCapture(e.pointerId);
    }
    drag.dx = Math.min(0, Math.max(-WIDTH - 32, (open ? -WIDTH : 0) + mx));
    place(drag.dx, false);
  });
  const end = () => {
    if (!drag) return;
    if (drag.moving) {
      slid = true;
      open = drag.dx < -WIDTH / 2;
      wrap.classList.toggle('is-open', open);
      place(open ? -WIDTH : 0, true);
    }
    drag = null;
  };
  row.addEventListener('pointerup', end);
  row.addEventListener('pointercancel', end);
  row.addEventListener('click', (e) => {
    if (!slid && !open) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    if (!slid) shut();
    slid = false;
  }, true);
  action.addEventListener('focus', () => { open = true; wrap.classList.add('is-open'); place(-WIDTH, true); });
  // It slides back when the action loses focus or the focus leaves the row.
  wrap.addEventListener('focusout', (e) => { if (open && (e.target === action || !wrap.contains(e.relatedTarget))) shut(); });
  return wrap;
}

/**
 * 필요한 시간 as iOS's QuarterHourDurationPicker: hours 0 to `maxHours`, then quarter hours, at least `least` (a choice of
 * 0시간 00분 reads 15분; 이동 시간 passes 0). `onChange(minutes)`.
 */
export function durationWheel(value, onChange, maxHours = 12, least = 15) {
  // The second argument says the wheel's own choice was raised to `least`, so the caller can draw it again.
  const wheel = timeSelect({ value, from: 0, to: maxHours * 60 + 45, onChange: (m) => onChange(Math.max(least, m), m < least) });
  wheel.classList.add('m-duration');
  wheel.querySelector('.time-wheel__colon').textContent = '시간';
  wheel.querySelector('[data-time-unit="시"]').setAttribute('aria-label', '시간');
  wheel.append(h('span', { class: 'time-wheel__colon', 'aria-hidden': 'true' }, '분'));
  return wheel;
}

/**
 * The sheet once a 할 일 is added, as iOS's: the check, `message`, `detail`, and 나중에, which closes it. `findTime`
 * puts 시간 잡기 before 나중에 (W24, W43, A52). With `another` (a 프로젝트, 루틴, or 보호 일정 from +) it has 하나 더
 * 추가, which goes back to +, and 완료 in 나중에's place.
 */
export function addedView(body, { message, detail = null, later, another = null, findTime = null }) {
  body.append(h('div', { class: 'add-done' },
    h('span', { class: 'add-done__mark' }, svg('check', 32)),
    h('p', { class: 'add-done__title', role: 'status' }, message),
    detail ? h('p', { class: 'note' }, detail) : null,
    findTime ? button('시간 잡기', findTime, { kind: 'primary', wide: true }) : null,
    another ? button('하나 더 추가', another, { kind: 'primary', wide: true }) : null,
    button(another ? '완료' : '나중에', later, { kind: 'plain' })));
}
