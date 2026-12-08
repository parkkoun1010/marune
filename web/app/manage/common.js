// What the 관리 screens share: today's date from the app's clock, a list sheet that redraws after every store change,
// one way to write a change (logged, undoable, failure shown), and the pickers for category, project, and 할 수 있는 시간.

import { PROJECT_STATUSES } from '../../core/model.js';
import { dateKey } from '../../core/time.js';
import { now } from '../clock.js';
import { store } from '../store.js';
import { button, daysPicker, errorLine, h, openSheet, over, segmented, svg, timeSelect, toast } from '../ui.js';
import { categoryGlyph } from './category-icons.js';
import { AVAILABILITY, categoryLook, projectChoices, reorder, subCategories, topCategories, windowRows, windowsOf } from './logic.js';

export const today = () => dateKey(now());
export const nowIso = () => now().toISOString();

/** "‘운동’ 루틴 보관" */
export const said = (name, kind, verb) => `‘${name}’ ${kind} ${verb}`;

/** A full sheet that draws itself again after every store change while it is open. */
export function liveSheet({ title, render, onClose = null, onBack = null }) {
  let off = () => {};
  let footer;
  const api = openSheet({ title, full: true, onBack, render(body, close, sheet) {
    footer?.remove();
    body.classList.add('m-body');
    render(body, close, sheet);
    footer = body.querySelector('.m-dock');
    if (footer) body.after(footer);
  }, onClose: () => { off(); onClose?.(); } });
  off = store.subscribe(() => api.refresh());
  return api;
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

/** Quieter actions at the end of a list. */
export const endLinks = (...buttons) => h('div', { class: 'm-links' }, buttons.filter(Boolean));

/** An on/off switch with its label, the whole line a button. */
export function toggle(label, on, onChange) {
  return h('button', { type: 'button', class: 'm-switch', role: 'switch', 'aria-checked': String(on), onclick: () => onChange(!on) },
    h('span', null, label), h('span', { class: 'm-switch__track', 'aria-hidden': 'true' }));
}

/** − value + for a small count or a length. */
export function stepper({ text, label, onMinus, onPlus, minusOff = false, plusOff = false }) {
  return h('div', { class: 'm-stepper', role: 'group', 'aria-label': label },
    h('span', { class: 'm-stepper__value' }, text),
    h('span', { class: 'm-stepper__buttons' },
      h('button', { type: 'button', class: 'm-stepper__btn', onclick: onMinus, disabled: minusOff, 'aria-label': `${label} 줄이기` }, '−'),
      h('button', { type: 'button', class: 'm-stepper__btn', onclick: onPlus, disabled: plusOff, 'aria-label': `${label} 늘리기` }, '+')));
}

/** A select of [value, label] pairs; '' stands for null. */
export function select(options, value, onChange, label = null) {
  return h('select', { class: 'select', 'aria-label': label, onchange: (e) => onChange(e.target.value === '' ? null : e.target.value) },
    options.map(([v, text]) => h('option', { value: v ?? '', selected: (v ?? '') === (value ?? '') }, text)));
}

/**
 * 카테고리 and, when it has any, 세부 카테고리, as one stored key (the 세부 카테고리's when one is chosen). A category the
 * item keeps that is archived is shown last, so a save that does not touch it keeps it. `none` allows no category;
 * `onNew` adds 새 카테고리, which makes one and picks it.
 */
export function categoryPicker(data, value, onChange, { none = false, onNew = null, cards = false } = {}) {
  const look = categoryLook(data, value);
  const top = look.key;
  const tops = topCategories(data);
  const options = [...(none ? [[null, '없음']] : top ? [] : [[null, '고르기']]), ...tops.map((c) => [c.key, c.name])];
  if (top && !tops.some((c) => c.key === top)) options.push([top, `${categoryLook(data, top).name} (보관됨)`]);
  const subs = top ? subCategories(data, top) : [];
  const sub = value && value !== top ? data.categories.find((c) => c.key === value) : null;
  const subOptions = [[null, '없음'], ...subs.map((c) => [c.key, c.name])];
  if (sub && !subs.some((c) => c.key === sub.key)) subOptions.push([sub.key, `${sub.name} (보관됨)`]);
  if (cards && tops.length) return h('div', { class: 'form' },
    pickCards('카테고리', options, top, onChange, (key) => {
      const { color, icon } = categoryLook(data, key);
      return color || icon ? tile(color, 28, icon) : null;
    }),
    subOptions.length > 1 ? pickCards('세부 카테고리', subOptions, sub?.key ?? null, (key) => onChange(key ?? top)) : null);
  return h('div', { class: 'form' },
    h('label', { class: 'field' }, h('span', { class: 'field__label' }, '카테고리'),
      h('span', { class: 'm-pick' }, tile(look.color, 20, look.icon), select(options, top, (key) => onChange(key), '카테고리'))),
    subOptions.length > 1 ? h('label', { class: 'field' }, h('span', { class: 'field__label' }, '세부 카테고리'),
      select(subOptions, sub?.key ?? null, (key) => onChange(key ?? top), '세부 카테고리')) : null,
    onNew ? h('div', { class: 'm-inline' }, button('새 카테고리', onNew, { kind: 'plain', small: true })) : null);
}

/** The category an item follows from its project, as one row that cannot be changed here. */
export function lockedCategory(data, key, note = '프로젝트의 카테고리 사용') {
  const look = categoryLook(data, key);
  return h('div', { class: 'field' }, h('span', { class: 'field__label' }, '카테고리'),
    h('span', { class: 'm-locked' }, tile(look.color, 20, look.icon), h('span', null, look.name ?? '없음')),
    h('span', { class: 'field__hint' }, note));
}

/** 프로젝트: 없음, then the projects an item may join; one it keeps that is done or archived is shown last. */
export function projectPicker(data, value, onChange, { cards = false } = {}) {
  const { offered, current } = projectChoices(data, value);
  if (!offered.length && !current) return null;
  const options = [[null, '없음'], ...offered.map((p) => [p.key, p.status === 'hold' ? `${p.title} (보류)` : p.title])];
  if (current) options.push([current.key, `${current.title} (${current.archived ? '보관됨' : PROJECT_STATUSES[current.status]})`]);
  if (cards) return pickCards('프로젝트', options, value, onChange, null, (key) => {
    const category = categoryLook(data, data.projects.find((p) => p.key === key)?.category).name;
    return category ? `카테고리 · ${category}` : null;
  });
  return h('label', { class: 'field' }, h('span', { class: 'field__label' }, '프로젝트'), select(options, value, onChange, '프로젝트'));
}

let pickCardGroup = 0;
function pickCards(label, options, value, onChange, mark, note) {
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
    }));
}

/** 할 수 있는 시간: 평소 칸만, 언제든, or 직접 정하기 with rows of days and a time span each. */
export function availabilityField(availability, onChange) {
  const rows = windowRows(availability);
  const setRows = (next) => onChange(windowsOf(next));
  const labeled = (select, label) => { select.setAttribute('aria-label', label); return select; };
  // A row lives in its days, so its last day stays: 이 줄 빼기 removes a row.
  const rowEditor = (r, i) => h('div', { class: 'm-window' },
    daysPicker({ value: r.days, onChange: (days) => setRows(days.length ? rows.map((x, k) => (k === i ? { ...x, days } : x)) : rows) }),
    h('div', { class: 'pair' },
      labeled(timeSelect({ value: r.start, onChange: (start) => setRows(rows.map((x, k) => (k === i ? { ...x, start } : x))) }), '시작'),
      labeled(timeSelect({ value: r.end, from: 15, to: 1440, onChange: (end) => setRows(rows.map((x, k) => (k === i ? { ...x, end } : x))) }), '끝')),
    rows.length > 1 ? button('이 줄 빼기', () => setRows(rows.filter((_, k) => k !== i)), { kind: 'plain', small: true }) : null);
  return h('div', { class: 'field' }, h('span', { class: 'field__label' }, '할 수 있는 시간'),
    segmented({
      options: AVAILABILITY, value: availability.kind, label: '할 수 있는 시간',
      onChange: (kind) => onChange(kind === 'windows' ? windowsOf([{ days: [0, 1, 2, 3, 4, 5, 6], start: 9 * 60, end: 21 * 60 }]) : { kind }),
    }),
    availability.kind === 'windows' ? h('div', { class: 'm-windows' }, rows.map(rowEditor),
      button('줄 더하기', () => setRows([...rows, { days: [5, 6], start: 10 * 60, end: 18 * 60 }]), { kind: 'plain', small: true })) : null);
}

export function textArea({ value = '', max = 2000, placeholder = '', onInput }) {
  return h('textarea', { maxlength: max, placeholder, rows: 3, oninput: (e) => onInput(e.target.value) }, value);
}

/** A row of a reorder list: the name, then ↑ and ↓, each a full touch target. */
function reorderRow(title, lead, onUp, onDown) {
  return h('div', { class: 'row m-order' }, lead, h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, title)),
    h('button', { type: 'button', class: 'm-order__btn', onclick: onUp, disabled: !onUp, 'aria-label': `${title} 위로` }, '↑'),
    h('button', { type: 'button', class: 'm-order__btn', onclick: onDown, disabled: !onDown, 'aria-label': `${title} 아래로` }, '↓'));
}

/** The rows of one list in its shown order; ↑ and ↓ write the move at once. */
export function reorderRows(collection, list, { name, lead = () => null, summary }) {
  const move = (doc, offset) => async () => {
    const patch = reorder(collection, list, doc.key ?? doc.id, offset);
    if (patch) await save(patch, { label: '순서 변경', summary });
  };
  return list.map((d, i) => reorderRow(name(d), lead(d), i > 0 ? move(d, -1) : null, i < list.length - 1 ? move(d, 1) : null));
}

/** An archived thing with 복원 and 영구 삭제. */
export function archivedCard({ title, lead = null, detail = null, onRestore, onDelete }) {
  return h('div', { class: 'm-card' },
    h('div', { class: 'm-card__head' }, lead, h('span', { class: 'm-card__title' }, title)),
    detail ? h('p', { class: 'note' }, detail) : null,
    h('div', { class: 'm-card__actions' }, button('복원', onRestore, { kind: 'quiet', small: true }), button('영구 삭제', onDelete, { kind: 'danger', small: true })));
}

/** The small glyph that tells a project, a task, a routine, and a 세부 카테고리 apart in a mixed list. */
const KIND_PATHS = {
  project: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18Z M12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8Z',
  task: 'M5 4h14v16H5z M8.5 12l2.5 2.5 4.5-5',
  routine: 'M4 12a8 8 0 0 1 13.7-5.6L20 9 M20 4v5h-5 M20 12a8 8 0 0 1-13.7 5.6L4 15 M4 20v-5h5',
  sub: 'M3.5 12.5V4h8.5l8.5 8.5-8 8L3.5 12.5Z M8 8h.01',
};
export function kindGlyph(kind) {
  const ns = 'http://www.w3.org/2000/svg';
  const node = document.createElementNS(ns, 'svg');
  node.setAttribute('viewBox', '0 0 24 24');
  node.setAttribute('class', 'm-glyph');
  node.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', KIND_PATHS[kind]);
  node.append(path);
  return node;
}
