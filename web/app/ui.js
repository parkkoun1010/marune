// The app's shared building blocks: elements, buttons, list rows, sections, sheets, pickers, toasts, and Korean
// particles. Every screen builds from these so the app looks and behaves as one (web/app/CONTRACT.md).

import { DAY_NAMES } from '../core/time.js';

/**
 * An element. `props`: class, text, html is not offered; on<event> functions; style (object); data (object); any
 * other key becomes an attribute (false and null leave it out). Children: nodes, strings, arrays, or null.
 */
export function h(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(props ?? {})) {
    if (v == null || v === false) continue;
    if (k === 'class') node.className = v;
    else if (k === 'text') node.textContent = v;
    else if (k === 'style') {
      for (const [prop, val] of Object.entries(v)) {
        if (val == null) continue;
        if (prop.startsWith('--')) node.style.setProperty(prop, val); else node.style[prop] = val;
      }
    }
    else if (k === 'data') Object.assign(node.dataset, v);
    else if (k.startsWith('on') && typeof v === 'function') node.addEventListener(k.slice(2), v);
    else if (k === 'value') node.value = v;
    else if (k === 'checked' || k === 'disabled' || k === 'selected') node[k] = !!v;
    else node.setAttribute(k, v === true ? '' : v);
  }
  append(node, children);
  return node;
}

function append(node, children) {
  for (const c of children.flat(Infinity)) {
    if (c == null || c === false) continue;
    node.append(c instanceof Node ? c : document.createTextNode(String(c)));
  }
}

/** A button. kind: 'primary' (amber), 'decide' (lavender, applying a proposal), 'quiet', 'danger', 'plain' (text). */
export function button(label, onClick, { kind = 'quiet', wide = false, small = false, disabled = false, label: aria, coachTarget = false } = {}) {
  return h('button', {
    type: 'button', class: `btn btn--${kind}${wide ? ' btn--wide' : ''}${small ? ' btn--small' : ''}`,
    onclick: onClick, disabled, 'aria-label': aria, 'data-coach-target': coachTarget,
  }, label);
}

/** A round icon button for bars: icon is one of ICONS' names. */
export function iconButton(icon, label, onClick, { kind = 'plain' } = {}) {
  return h('button', { type: 'button', class: `icon-btn icon-btn--${kind}`, onclick: onClick, 'aria-label': label, title: label }, svg(icon));
}

const ICONS = {
  plus: 'M12 5v14M5 12h14',
  menu: 'M4 6h16M4 12h16M4 18h16',
  gear: 'M12 15.5a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7Z M19.4 13.5l1.6 1.2-1.7 3-1.9-.7a7 7 0 0 1-2 1.2L15 21h-3.4l-.4-1.9a7 7 0 0 1-2-1.2l-1.9.7-1.7-3 1.6-1.2a7 7 0 0 1 0-2.4L5.6 10.8l1.7-3 1.9.7a7 7 0 0 1 2-1.2L11.6 5H15l.4 1.9a7 7 0 0 1 2 1.2l1.9-.7 1.7 3-1.6 1.2a7 7 0 0 1 0 2.4Z',
  undo: 'M9 14 4 9l5-5 M4 9h10.5a5.5 5.5 0 0 1 0 11H11',
  close: 'M6 6l12 12M18 6 6 18',
  back: 'M15 18l-6-6 6-6',
  next: 'M9 18l6-6-6-6',
  pencil: 'M4 20h4L19 9l-4-4L4 16v4Z M13.5 6.5l4 4',
  updown: 'M8 9l4-4 4 4 M8 15l4 4 4-4',
  today: 'M4 7h16v13H4z M4 11h16 M8 3v5 M16 3v5',
  calendarPlus: 'M21 11V6H3v15h10 M7 3v5 M17 3v5 M3 10h18 M17 15v6 M14 18h6',
  memo: 'M4 5h16v14H4z M8 9h8 M8 12h8 M8 15h4',
  pin: 'M9 3h6 M10 3v6l-3 4v1h10v-1l-3-4V3 M12 14v7',
  feedback: 'M20 5H4v11h4v4l5-4h7z M8 9h8 M8 12h5',
  task: 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z M8 12l3 3 5-6',
  plan: 'M9 6h11 M9 12h11 M9 18h11 M4 6h.01 M4 12h.01 M4 18h.01',
  list: 'M9 6h11 M9 12h11 M9 18h11 M4 6h.01 M4 12h.01 M4 18h.01',
  checklist: 'M3.5 6.5 5 8l2.5-3 M3.5 12.5 5 14l2.5-3 M3.5 18.5 5 20l2.5-3 M11 7h9.5 M11 13h9.5 M11 19h9.5',
  timeline: 'M4 4v16h16V4z M4 8h16 M8 4v16 M11 12h6 M11 16h4',
  categories: 'M4 4h6v6H4z M14 4h6v6h-6z M4 14h6v6H4z M14 14h6v6h-6z',
  shield: 'M12 3 5 6v5c0 4 3 7 7 10 4-3 7-6 7-10V6z',
  project: 'M20 12a8 8 0 1 1-16 0 8 8 0 0 1 16 0Z M15 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z',
  routine: 'M20 10a8 8 0 0 0-14-4L3 9 M3 4v5h5 M4 14a8 8 0 0 0 14 4l3-3 M21 20v-5h-5',
  account: 'M16 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0Z M4 20v-2a6 6 0 0 1 6-6h4a6 6 0 0 1 6 6v2',
  download: 'M12 3v11l-4-4 M12 14l4-4 M4 15v5h16v-5',
  bell: 'M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15z M10 20.5a2 2 0 0 0 4 0',
  history: 'M5 6a8 8 0 1 1-1 10 M4 3v5h5 M12 8v4l3 2',
  reflect: 'M5 20V10 M12 20V4 M19 20v-7',
  check: 'M5 12.5l4.5 4.5L19 7.5',
  search: 'M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14Z M20.5 20.5 16 16',
};

export function svg(name, size = 22) {
  const ns = 'http://www.w3.org/2000/svg';
  const node = document.createElementNS(ns, 'svg');
  node.setAttribute('viewBox', '0 0 24 24');
  node.setAttribute('width', size);
  node.setAttribute('height', size);
  node.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', ICONS[name]);
  node.append(path);
  return node;
}

/** One row of a list: a color mark, a title, an optional second line and trailing text; a button when onClick is set. */
export function row({ title, detail = null, trailing = null, color = null, onClick = null, muted = false }) {
  const tag = onClick ? 'button' : 'div';
  return h(tag, { class: `row${onClick ? ' row--tap' : ''}${muted ? ' row--muted' : ''}`, type: onClick ? 'button' : null, onclick: onClick },
    color ? h('span', { class: 'row__mark', style: { background: color } }) : null,
    h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, title), detail ? h('span', { class: 'row__detail' }, detail) : null),
    trailing != null ? h('span', { class: 'row__trailing' }, trailing) : null);
}

/** A titled group of rows or content. */
export function section(title, ...children) {
  return h('section', { class: 'group' }, title ? h('h2', { class: 'group__title' }, title) : null, h('div', { class: 'group__body' }, ...children));
}

/** What a list shows when it has nothing: one plain sentence and, optionally, the action that fills it. */
export function emptyState(text, action = null) {
  return h('div', { class: 'empty' }, h('p', null, text), action);
}

let fieldCount = 0;

/**
 * A labeled form field around any control. A text box, select, or text area sits in a <label>; a group of buttons
 * (segmented, daysPicker, a stepper) is a role="group" named by the label, since a <label> would name its first button.
 */
export function field(label, control, { hint = null } = {}) {
  const id = `field-${++fieldCount}`;
  const caption = h('span', { class: 'field__label', id }, label);
  const hintNode = hint ? h('span', { class: 'field__hint', id: `${id}-hint` }, hint) : null;
  if (control instanceof HTMLInputElement || control instanceof HTMLSelectElement || control instanceof HTMLTextAreaElement) {
    control.setAttribute('aria-labelledby', id);
    if (hint) control.setAttribute('aria-describedby', `${id}-hint`);
    return h('label', { class: 'field' }, caption, control, hintNode);
  }
  return h('div', { class: 'field', role: 'group', 'aria-labelledby': id }, caption, control, hintNode);
}

export function textInput({ value = '', placeholder = '', max = 100, onInput = null } = {}) {
  return h('input', { type: 'text', value, placeholder, maxlength: max, autocomplete: 'off', oninput: onInput && ((e) => onInput(e.target.value)) });
}

/** Two scroll wheels on the 15-minute grid. Keep an existing off-grid minute and any allowed 24:00. */
export function timeSelect({ value, from = 0, to = 1425, step = 15, onChange = null }) {
  const choices = new Set([value]);
  for (let m = from; m <= to; m += step) choices.add(m);
  if ((value - from) % step !== 0) {
    for (let m = value % 60; m <= to; m += 60) if (m >= from) choices.add(m);
  }
  const byHour = new Map();
  for (const m of [...choices].sort((a, b) => a - b)) {
    const hour = Math.floor(m / 60);
    if (!byHour.has(hour)) byHour.set(hour, []);
    byHour.get(hour).push(m % 60);
  }

  let hour = Math.floor(value / 60);
  let minute = value % 60;
  const picker = h('div', { class: 'time-wheel', role: 'group' });
  const hours = scrollTimeColumn('시', (nextHour) => {
    hour = nextHour;
    const available = byHour.get(hour);
    if (!available.includes(minute)) minute = available.reduce((best, m) => Math.abs(m - minute) < Math.abs(best - minute) ? m : best);
    minutes.setOptions(available, minute);
    changed('시');
  });
  const minutes = scrollTimeColumn('분', (nextMinute) => { minute = nextMinute; changed('분'); });
  hours.setOptions([...byHour.keys()], hour);
  minutes.setOptions(byHour.get(hour), minute);
  picker.append(hours.node, h('span', { class: 'time-wheel__colon', 'aria-hidden': 'true' }, ':'), minutes.node);
  return picker;

  function changed(unit) {
    const scope = picker.closest('.sheet__body, #start');
    const restoreFocus = scope && picker.contains(document.activeElement);
    const index = restoreFocus ? [...scope.querySelectorAll('.time-wheel')].indexOf(picker) : -1;
    onChange?.(hour * 60 + minute);
    if (restoreFocus && !picker.isConnected) {
      scope.querySelectorAll('.time-wheel')[index]?.querySelector(`[data-time-unit="${unit}"]`)?.focus({ preventScroll: true });
    }
  }
}

function scrollTimeColumn(unit, onChange) {
  let values = [];
  let selected = 0;
  let timer;
  let ready = false;
  const node = h('div', { class: 'time-wheel__column', role: 'spinbutton', tabindex: '0', 'aria-label': unit, data: { timeUnit: unit } });
  const number = (value) => String(value).padStart(2, '0');
  const clamp = (index) => Math.max(0, Math.min(values.length - 1, index));
  const rowHeight = () => node.firstElementChild?.offsetHeight ?? 0;

  function show(index) {
    node.querySelector('[data-current]')?.removeAttribute('data-current');
    node.children[index]?.setAttribute('data-current', '');
  }
  function announce() {
    node.setAttribute('aria-valuenow', values[selected]);
    node.setAttribute('aria-valuetext', `${number(values[selected])}${unit}`);
  }
  function commit(index) {
    clearTimeout(timer);
    if (!node.isConnected) return;
    const previous = selected;
    selected = clamp(index);
    node.scrollTop = selected * rowHeight();
    show(selected);
    announce();
    if (selected !== previous) onChange(values[selected]);
  }
  function centeredIndex() { return clamp(Math.round(node.scrollTop / (rowHeight() || 1))); }

  node.addEventListener('scroll', () => {
    if (!ready) return;
    show(centeredIndex());
    clearTimeout(timer);
    timer = setTimeout(() => commit(centeredIndex()), 130);
  }, { passive: true });
  node.addEventListener('scrollend', () => { if (ready) commit(centeredIndex()); });
  node.addEventListener('click', (event) => {
    const option = event.target.closest('[data-wheel-index]');
    if (option) {
      node.focus({ preventScroll: true });
      commit(Number(option.dataset.wheelIndex));
    }
  });
  node.addEventListener('keydown', (event) => {
    const next = { ArrowUp: selected + 1, ArrowDown: selected - 1, Home: 0, End: values.length - 1 }[event.key];
    if (next == null) return;
    event.preventDefault();
    commit(next);
  });

  return { node, setOptions(options, value) {
    clearTimeout(timer);
    ready = false;
    values = options;
    selected = values.indexOf(value);
    node.replaceChildren(...values.map((v, i) => h('div', { class: 'time-wheel__number', 'aria-hidden': 'true', data: { wheelIndex: i } }, number(v))));
    node.setAttribute('aria-valuemin', values[0]);
    node.setAttribute('aria-valuemax', values.at(-1));
    show(selected);
    announce();
    requestAnimationFrame(() => {
      node.scrollTop = selected * rowHeight();
      ready = true;
    });
  } };
}

/** A length in minutes as a select, from `min` to `max` by `step`. */
export function durationSelect({ value, min = 15, max = 240, step = 15, none = null, onChange = null }) {
  const select = h('select', { class: 'select', onchange: onChange && ((e) => onChange(e.target.value === '' ? null : Number(e.target.value))) });
  if (none) select.append(h('option', { value: '', selected: value == null }, none));
  for (let m = min; m <= max; m += step) select.append(h('option', { value: String(m), selected: m === value }, durationText(m)));
  return select;
}

export function durationText(minutes) {
  const hrs = Math.trunc(minutes / 60), m = minutes % 60;
  return hrs > 0 && m > 0 ? `${hrs}시간 ${m}분` : hrs > 0 ? `${hrs}시간` : `${m}분`;
}

/** A date as the browser's date picker: value 'YYYY-MM-DD' or ''. */
export function dateInput({ value = '', min = null, onChange = null } = {}) {
  return h('input', { type: 'date', class: 'select', value, min, onchange: onChange && ((e) => onChange(e.target.value || null)) });
}

/** The seven days as toggles, Monday first: value is a list of 0..6. */
export function daysPicker({ value = [], onChange = null }) {
  const chosen = new Set(value);
  const root = h('div', { class: 'days', role: 'group', 'aria-label': '요일' });
  DAY_NAMES.forEach((name, d) => {
    const b = h('button', { type: 'button', class: 'days__day', 'aria-pressed': String(chosen.has(d)), 'aria-label': name }, name[0]);
    b.addEventListener('click', () => {
      if (chosen.has(d)) chosen.delete(d); else chosen.add(d);
      b.setAttribute('aria-pressed', String(chosen.has(d)));
      onChange?.([...chosen].sort((x, y) => x - y));
    });
    root.append(b);
  });
  return root;
}

/** One choice among a few: options [[value, label]]. */
export function segmented({ options, value, onChange = null, label = null }) {
  const root = h('div', { class: 'seg', role: 'radiogroup', 'aria-label': label });
  for (const [v, text] of options) {
    const b = h('button', { type: 'button', class: 'seg__opt', role: 'radio', 'aria-checked': String(v === value) }, text);
    b.addEventListener('click', () => {
      for (const o of root.children) o.setAttribute('aria-checked', String(o === b));
      onChange?.(v);
    });
    root.append(b);
  }
  return root;
}

/** A line of error text under a form, hidden while empty. */
export function errorLine() {
  const p = h('p', { class: 'error', role: 'alert', hidden: true });
  p.show = (text) => { p.textContent = text ?? ''; p.hidden = !text; };
  return p;
}

// ---- sheets

const stack = [];
// What lies under a pushed screen on top (#app but its tab bar), made inert by updateModalAccess.
const underPushed = new Set();

function updateModalAccess() {
  const top = stack.at(-1);
  for (const id of ['app', 'start']) document.getElementById(id).inert = stack.length > 0 && !top.pushed;
  for (const node of underPushed) node.inert = false;
  underPushed.clear();
  if (top?.pushed) {
    for (const node of document.getElementById('app').children) {
      if (node.id !== 'tabbar' && !node.inert) { node.inert = true; underPushed.add(node); }
    }
  }
  for (const entry of stack) entry.panel.inert = entry !== top;
  document.body.classList.toggle('has-sheet', stack.length > 0);
}

/**
 * Opens a sheet over the app. render(body, close) fills it; `full` covers the screen (editors and lists) and keeps a
 * bar with the title and 닫기. Returns { close, refresh, setTitle, setBack } where refresh() runs render again, and
 * setBack(run) turns the bar's button into 이전 running `run` instead of closing, until setBack(null). Esc and the
 * backdrop close the top sheet. A `pushed` sheet, and 관리 and the screens it opens, lie inside the tab under the bar of
 * tabs, which stays live as iOS's navigation push (N5); shell.js keeps them per tab (stowPushed, restorePushed).
 */
export function openSheet({ title = '', render, full = false, management = null, onClose = null, closeLabel = '닫기', headerActions = [], className = '', onBack = null, onAdd = null, addLabel = '추가', pushed = false }) {
  const layer = document.getElementById('layer');
  const body = h('div', { class: 'sheet__body' });
  const heading = h('h2', { class: 'sheet__title', id: `sheet-${stack.length}` }, title);
  const screen = management ?? (full && !onBack ? stack.at(-1)?.managementRoot : null);
  const add = onAdd || screen ? iconButton('plus', addLabel, onAdd ?? screen.onAdd) : null;
  let back = null;
  let locked = false; // setBar's lock: Esc, the backdrop, and a swipe down leave the sheet open
  let edits = []; // setBar's lead and trail
  const leave = button(onBack ? '이전' : closeLabel, () => (back ? back() : onBack ? goBack() : dismiss()), { kind: 'plain', small: true });
  const toolbar = screen ? h('div', { class: 'management-toolbar' },
    iconButton('back', closeLabel === '완료' ? '완료' : '이전', dismiss),
    h('div', { class: 'management-toolbar__actions' }, headerActions, add))
    : h('div', { class: 'sheet__bar' }, heading, headerActions, add, leave);
  const inTab = pushed || Boolean(screen);
  const panel = h('div', { class: ['sheet', full && 'sheet--full', screen && 'sheet--management', onBack && 'sheet--direct-add', className].filter(Boolean).join(' '), role: 'dialog', 'aria-modal': inTab ? null : 'true', 'aria-labelledby': heading.id, tabindex: '-1' },
    toolbar, screen ? heading : null, body);
  if (panel.classList.contains('sheet--direct-add')) panel.prepend(grabber(panel, body, () => dismiss()));
  else if (!inTab) swipeSheet(panel, body, () => slide(panel, () => dismiss()));
  const backdrop = h('div', { class: 'backdrop', onclick: dismiss });
  const wrap = h('div', { class: `sheet-wrap${inTab ? ' sheet-wrap--pushed' : ''}` }, backdrop, panel);
  const opener = document.activeElement;
  let open = true;
  // Esc, the backdrop, and a swipe down close all of a + sheet, as iOS's swipe down does; only 이전 goes back to +.
  // It is false when setBar's lock keeps the sheet open.
  function dismiss() {
    if (locked) return false;
    close({ immediate: Boolean(screen) });
    return true;
  }
  function goBack() {
    close({ immediate: true });
    onBack();
  }
  function close({ immediate = false } = {}) {
    if (!open) return;
    open = false;
    // A pushed screen a tab keeps while another tab shows is off the stack.
    if (stack.includes(entry)) stack.splice(stack.indexOf(entry), 1);
    if (immediate) wrap.remove();
    else {
      wrap.inert = true;
      wrap.classList.add('is-leaving');
      setTimeout(() => wrap.remove(), 180);
    }
    updateModalAccess();
    onClose?.();
    if (opener instanceof HTMLElement && opener.isConnected && !opener.closest('[inert]')) opener.focus({ preventScroll: true });
  }
  function refresh() {
    const top = body.scrollTop;
    body.textContent = '';
    render(body, close, api);
    body.scrollTop = top;
  }
  const api = {
    close, refresh, body,
    setTitle: (t) => { heading.textContent = t; },
    setBack: (run) => { back = run; leave.textContent = run || onBack ? '이전' : closeLabel; },
    /**
     * iOS's toolbar while a sheet edits in place (일정 상세): `lead` before the title and `trail` in 닫기's place, and
     * `lock`, as interactiveDismissDisabled, keeps Esc, the backdrop, and a swipe down from closing it and disables 닫기.
     * setBar() puts the bar back.
     */
    setBar: ({ lead = null, trail = null, lock = false } = {}) => {
      edits.forEach((node) => node.remove());
      edits = [lead, trail].filter(Boolean);
      if (lead) heading.before(lead);
      if (trail) leave.before(trail);
      leave.hidden = Boolean(trail);
      leave.disabled = lock;
      locked = lock;
    },
  };
  const entry = { close, dismiss, panel, wrap, pushed: inTab, isOpen: () => open, managementRoot: management };
  stack.push(entry);
  layer.append(wrap);
  updateModalAccess();
  render(body, close, api);
  // A render that focused one of its own fields keeps it (the iPhone keyboard stays up).
  requestAnimationFrame(() => { if (stack.at(-1) === entry && !panel.contains(document.activeElement)) panel.focus({ preventScroll: true }); });
  return api;
}

/**
 * The grabber of a + sheet (iOS's drag indicator over detents of 530pt and the whole screen): dragged up it opens the
 * sheet to the whole screen, dragged down it brings it back to 530 or, from there, closes it. A tap does the same as
 * a drag one step, so it works with a keyboard too. A finger does the same from anywhere on the sheet (swipeSheet), and
 * at 530 a swipe up opens the sheet before `body` scrolls, as SwiftUI's default presentationContentInteraction does.
 */
function grabber(panel, body, dismiss) {
  const handle = h('button', { type: 'button', class: 'sheet__grabber', 'aria-label': '크게 보기', 'aria-expanded': 'false' });
  const set = (expanded) => {
    panel.classList.toggle('is-expanded', expanded);
    handle.setAttribute('aria-expanded', String(expanded));
    handle.setAttribute('aria-label', expanded ? '작게 보기' : '크게 보기');
  };
  // The sheet follows a drag `dy` from where it started, and on release settles on a detent or closes.
  const follow = () => {
    const height = panel.getBoundingClientRect().height;
    const max = parseFloat(getComputedStyle(panel).maxHeight) || innerHeight;
    panel.style.transition = 'none';
    return {
      move: (dy) => { panel.style.height = `${Math.max(120, Math.min(max, height - dy))}px`; },
      end: (dy) => {
        const closes = dy > 80 && (!panel.classList.contains('is-expanded') || height - dy < Math.min(530, max) - 80);
        if (closes && dismiss()) { slideOut(panel); return; }
        panel.style.transition = '';
        panel.style.height = '';
        if (dy < -40) set(true);
        else if (dy > 80 && !closes) set(false);
      },
    };
  };
  let drag = null;
  let moved = false;
  handle.addEventListener('pointerdown', (e) => {
    if (e.button !== 0) return;
    drag = { y: e.clientY, sheet: follow() };
    moved = false;
    handle.setPointerCapture(e.pointerId);
  });
  handle.addEventListener('pointermove', (e) => {
    if (!drag) return;
    const dy = e.clientY - drag.y;
    if (Math.abs(dy) > 6) moved = true;
    drag.sheet.move(dy);
  });
  const end = (e) => {
    if (!drag) return;
    drag.sheet.end(moved ? e.clientY - drag.y : 0);
    drag = null;
  };
  handle.addEventListener('pointerup', end);
  handle.addEventListener('pointercancel', end);
  handle.addEventListener('click', () => { if (!moved) set(!panel.classList.contains('is-expanded')); moved = false; });
  swipeSheet(panel, body, follow, () => !panel.classList.contains('is-expanded'));
  return handle;
}

/**
 * Lets a finger move a modal sheet from anywhere on it, as iOS's sheets: a swipe down moves it once `body` is at its top,
 * and a swipe up only while `grows()`, before `body` scrolls. A swipe that starts on a scroller inside `body` (a time
 * wheel) or on something that drags by itself (touch-action: none, as the grabber and 순서 변경's handles) stays with it,
 * and a sideways one does nothing to the sheet. `follow()` starts the sheet following: `move(dy)`, then `end(dy)`.
 */
function swipeSheet(panel, body, follow, grows = () => false) {
  // Touch events, not pointer ones: only a touchmove can still keep `body` from scrolling once the swipe's way is known.
  let swipe = null;
  panel.addEventListener('touchstart', (e) => {
    swipe = null;
    if (e.touches.length !== 1 || dragsItself(e.target, panel)) return;
    swipe = { x: e.touches[0].clientX, y: e.touches[0].clientY, scroller: scrollerOf(e.target, panel), sheet: null, dy: 0 };
  }, { passive: true });
  panel.addEventListener('touchmove', (e) => {
    if (!swipe || e.touches.length !== 1) return;
    const dx = e.touches[0].clientX - swipe.x;
    const dy = e.touches[0].clientY - swipe.y;
    if (!swipe.sheet) {
      if (Math.abs(dx) < 8 && Math.abs(dy) < 8) return;
      const { scroller } = swipe;
      const takes = Math.abs(dy) > Math.abs(dx) && (!scroller || scroller === body)
        && (dy < 0 ? grows() : !scroller || scroller.scrollTop <= 0);
      if (!takes) { swipe = null; return; }
      swipe.sheet = follow();
    }
    if (e.cancelable) e.preventDefault();
    swipe.dy = dy;
    swipe.sheet.move(dy);
  }, { passive: false });
  const lift = () => {
    swipe?.sheet?.end(swipe.dy);
    swipe = null;
  };
  panel.addEventListener('touchend', lift);
  panel.addEventListener('touchcancel', lift);
}

/**
 * How a modal sheet other than +'s follows a swipe (swipeSheet): it slides down with the finger and, let go past a
 * quarter of its height, closes, unless `dismiss()` is false (setBar's lock, as interactiveDismissDisabled).
 */
function slide(panel, dismiss) {
  const height = panel.getBoundingClientRect().height;
  panel.style.transition = 'none';
  return {
    move: (dy) => { panel.style.transform = `translateY(${Math.max(0, dy)}px)`; },
    end: (dy) => {
      if (dy > Math.min(160, height / 4) && dismiss()) { slideOut(panel); return; }
      panel.style.transition = '';
      panel.style.transform = '';
    },
  };
}

/** A sheet a swipe closed goes on down off the screen from where the finger let it go, as iOS's, in place of the sink. */
function slideOut(panel) {
  panel.style.animation = 'none';
  panel.style.transition = 'transform 0.18s ease-in';
  panel.style.transform = 'translateY(100%)';
}

/** The nearest element from `node` up to `root` (not included) that scrolls up and down, or null. */
function scrollerOf(node, root) {
  for (let el = node instanceof Element ? node : node.parentElement; el && el !== root; el = el.parentElement) {
    if (el.scrollHeight > el.clientHeight + 1 && /auto|scroll/.test(getComputedStyle(el).overflowY)) return el;
  }
  return null;
}

/** Whether `node`, or an element above it up to `root` (not included), drags by itself (touch-action: none). */
function dragsItself(node, root) {
  for (let el = node instanceof Element ? node : node.parentElement; el && el !== root; el = el.parentElement) {
    if (getComputedStyle(el).touchAction === 'none') return true;
  }
  return false;
}

export function closeAllSheets() {
  while (stack.length) stack.at(-1).close({ immediate: true });
}

/** Takes the pushed screens on top off the screen and returns them, for a tab to keep while another tab shows. */
export function stowPushed() {
  const kept = [];
  while (stack.at(-1)?.pushed) {
    const entry = stack.pop();
    entry.wrap.remove();
    kept.unshift(entry);
  }
  updateModalAccess();
  return kept;
}

/** Puts back what stowPushed took, under any sheet open now; one closed meanwhile stays closed. */
export function restorePushed(kept) {
  const open = kept.filter((entry) => entry.isOpen());
  stack.unshift(...open);
  document.getElementById('layer').prepend(...open.map((entry) => entry.wrap));
  updateModalAccess();
}

/** Closes the pushed screens on top, as a tap on the tab shown goes back to its first screen (N3). */
export function popPushed() {
  while (stack.at(-1)?.pushed) stack.at(-1).close({ immediate: true });
}

addEventListener('keydown', (e) => {
  const top = stack.at(-1);
  if (!top) return;
  if (e.key === 'Escape') { e.preventDefault(); top.dismiss(); return; }
  if (e.key !== 'Tab') return;
  // Under a pushed screen the bar of tabs stays live, so Tab reaches it too.
  const stops = [...top.panel.querySelectorAll('button, a[href], input, select, textarea, summary, [tabindex]'),
    ...(top.pushed ? document.querySelectorAll('#tabbar button') : [])]
    .filter((node) => node.tabIndex >= 0 && !node.matches(':disabled') && !node.closest('[inert]') && node.getClientRects().length);
  const active = document.activeElement;
  if (!stops.length || !stops.includes(active) || active === (e.shiftKey ? stops[0] : stops.at(-1))) {
    e.preventDefault();
    (e.shiftKey ? stops.at(-1) ?? top.panel : stops[0] ?? top.panel).focus();
  }
});

/** Asks one question in a small sheet. Resolves true for the confirming answer. `cancel: null` leaves one button, an alert. */
export function ask({ title, text = null, confirm = '확인', cancel = '취소', danger = false }) {
  return new Promise((resolve) => {
    let answered = false;
    openSheet({
      title,
      onClose: () => { if (!answered) resolve(false); },
      render(body, close) {
        if (text) body.append(h('p', { class: 'sheet__text' }, text));
        body.append(h('div', { class: 'actions' },
          button(confirm, () => { answered = true; resolve(true); close(); }, { kind: danger ? 'danger' : 'primary', wide: true }),
          cancel == null ? null : button(cancel, () => close(), { kind: 'quiet', wide: true })));
      },
    });
  });
}

// ---- menu

/**
 * A menu by `anchor`, as iOS's Menu: items [{ label, icon, checked, run }], '-' for a line between groups, and null or
 * false for none; `checked` (true or false) makes a choice that shows a check when true. A choice closes the menu and
 * runs; a press outside, Esc, Tab, or scrolling closes it. The arrow keys move between the choices.
 */
export function openMenu(anchor, items, label = '') {
  const scrim = h('div', { class: 'menu-scrim' });
  const panel = h('div', { class: 'menu', role: 'menu', 'aria-label': label || null });
  const choices = [];
  for (const item of items) {
    if (!item) continue;
    if (item === '-') { if (choices.length) panel.append(h('div', { class: 'menu__line', role: 'separator' })); continue; }
    const node = h('button', {
      type: 'button', class: `menu__item${item.danger ? ' menu__item--danger' : ''}`, tabindex: '-1', disabled: item.disabled,
      role: item.checked == null ? 'menuitem' : 'menuitemradio', 'aria-checked': item.checked == null ? null : String(item.checked),
      onclick: () => { close(); item.run(); },
    }, h('span', { class: 'menu__check' }, item.checked ? svg('check', 16) : null), h('span', { class: 'menu__label' }, item.label), item.icon ?? null);
    if (!item.disabled) choices.push(node);
    panel.append(node);
  }
  let open = true;
  function close() {
    if (!open) return;
    open = false;
    const focused = panel.contains(document.activeElement);
    scrim.remove();
    panel.remove();
    removeEventListener('scroll', onScroll, true);
    removeEventListener('resize', close);
    if (focused && anchor.isConnected) anchor.focus({ preventScroll: true });
  }
  const onScroll = (e) => { if (!panel.contains(e.target)) close(); };
  // A press outside closes it, and the click that ends that press must not reach what lay under the menu.
  scrim.addEventListener('pointerdown', (e) => {
    e.preventDefault();
    close();
    const stop = (c) => { c.preventDefault(); c.stopPropagation(); done(); };
    const done = () => { removeEventListener('click', stop, true); clearTimeout(timer); };
    addEventListener('click', stop, true);
    const timer = setTimeout(done, 700);
  });
  panel.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' || e.key === 'Tab') { e.preventDefault(); e.stopPropagation(); close(); return; }
    const at = choices.indexOf(document.activeElement);
    const to = { ArrowDown: at + 1, ArrowUp: at - 1, Home: 0, End: choices.length - 1 }[e.key];
    if (to == null) return;
    e.preventDefault();
    e.stopPropagation();
    choices[(to + choices.length) % choices.length]?.focus();
  });
  document.body.append(scrim, panel);
  const r = anchor.getBoundingClientRect(), m = panel.getBoundingClientRect();
  const below = r.bottom + 6;
  Object.assign(panel.style, {
    left: `${Math.max(8, Math.min(r.right - m.width, innerWidth - m.width - 8))}px`,
    top: `${below + m.height <= innerHeight - 8 ? below : Math.max(8, r.top - m.height - 6)}px`,
  });
  addEventListener('scroll', onScroll, true);
  addEventListener('resize', close);
  choices[0]?.focus({ preventScroll: true });
  return { close };
}

/**
 * A month's calendar under `anchor` to pick a date from, as iOS's graphical DatePicker in a popover: named `label`,
 * Sunday first, ‹ › for the month, today's date in amber and the picked one circled. A pick runs `onPick(date)` and
 * the calendar stays open on it, as iOS's popover does; a press outside or Esc closes it.
 */
export function openDatePicker(anchor, { value, today, label, onPick }) {
  let picked = value;
  let month = value.slice(0, 7);
  const scrim = h('div', { class: 'menu-scrim' });
  const panel = h('div', { class: 'datepick', role: 'dialog', 'aria-label': label });
  function draw() {
    const [y, m] = month.split('-').map(Number);
    const turn = (n) => {
      const d = new Date(y, m - 1 + n, 1);
      month = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
      draw();
      panel.querySelector(`[aria-label="${n < 0 ? '이전 달' : '다음 달'}"]`)?.focus({ preventScroll: true });
    };
    panel.textContent = '';
    panel.append(
      h('div', { class: 'datepick__head' }, h('p', { class: 'datepick__title', 'aria-live': 'polite' }, `${y}년 ${m}월`),
        h('div', { class: 'datepick__nav' }, iconButton('back', '이전 달', () => turn(-1)), iconButton('next', '다음 달', () => turn(1)))),
      h('div', { class: 'datepick__week', 'aria-hidden': 'true' }, ['일', '월', '화', '수', '목', '금', '토'].map((d) => h('span', null, d))),
      h('div', { class: 'datepick__days' }, Array.from({ length: new Date(y, m - 1, 1).getDay() }, () => h('span')),
        Array.from({ length: new Date(y, m, 0).getDate() }, (_, i) => {
          const key = `${month}-${String(i + 1).padStart(2, '0')}`;
          return h('button', {
            type: 'button', class: `datepick__day${key === today ? ' is-today' : ''}`, 'aria-pressed': String(key === picked),
            'aria-label': `${y}년 ${m}월 ${i + 1}일`, onclick: () => {
              picked = key;
              draw();
              panel.querySelector('[aria-pressed="true"]')?.focus({ preventScroll: true });
              onPick(key);
            },
          }, h('span', null, String(i + 1)));
        })));
  }
  function close() {
    scrim.remove();
    panel.remove();
    removeEventListener('resize', close);
    removeEventListener('keydown', onKey, true);
    if (anchor.isConnected) anchor.focus({ preventScroll: true });
  }
  const onKey = (e) => {
    if (e.key !== 'Escape') return;
    e.preventDefault();
    e.stopPropagation();
    close();
  };
  // As the menu's: a press outside closes it, and the click that ends that press must not reach what lay under it.
  scrim.addEventListener('pointerdown', (e) => {
    e.preventDefault();
    close();
    const stop = (c) => { c.preventDefault(); c.stopPropagation(); done(); };
    const done = () => { removeEventListener('click', stop, true); clearTimeout(timer); };
    addEventListener('click', stop, true);
    const timer = setTimeout(done, 700);
  });
  draw();
  document.body.append(scrim, panel);
  const r = anchor.getBoundingClientRect(), p = panel.getBoundingClientRect();
  const below = r.bottom + 6;
  Object.assign(panel.style, {
    left: `${Math.max(8, Math.min(r.left + r.width / 2 - p.width / 2, innerWidth - p.width - 8))}px`,
    top: `${below + p.height <= innerHeight - 8 ? below : Math.max(8, r.top - p.height - 6)}px`,
  });
  addEventListener('resize', close);
  addEventListener('keydown', onKey, true);
  panel.querySelector('[aria-pressed="true"]')?.focus({ preventScroll: true });
  return { close };
}

// ---- toast

let toastTimer = null;

/** A short message with an optional action ({ label, run }). */
export function toast(text, action = null) {
  showToast(text, action, 2500, false);
}

/**
 * What the last change on Today's calendar did, as iOS's notice bar at the bottom of it (CalendarGridNoticeBar): for
 * 6 seconds, with 되돌리기 when `undo` is given (T53, T54). A new notice or toast takes its place.
 */
export function notice(text, undo = null) {
  showToast(text, undo && { label: '되돌리기', run: undo }, 6000, true);
}

/** Takes the notice away, as a new press on the calendar does; a toast stays. */
export function endNotice() {
  if (document.getElementById('toast')?.classList.contains('toast--notice')) hideToast();
}

function showToast(text, action, ms, isNotice) {
  const root = document.getElementById('toast');
  root.textContent = '';
  root.classList.toggle('toast--notice', isNotice);
  root.append(h('span', null, text));
  if (action) root.append(button(action.label, () => { hideToast(); action.run(); }, { kind: 'plain', small: true }));
  root.hidden = false;
  root.classList.add('is-on');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(hideToast, ms);
}

function hideToast() {
  const root = document.getElementById('toast');
  clearTimeout(toastTimer);
  root.classList.remove('is-on');
  root.hidden = true;
}

// ---- words

function closes(word) {
  const code = String(word).trim().slice(-1).charCodeAt(0);
  return code >= 0xac00 && code <= 0xd7a3 ? (code - 0xac00) % 28 : -1;
}
/** The particle after `word`: josa('운동', '을/를') is '을'. Pairs: 을/를, 이/가, 은/는, 과/와, 으로/로. */
export function josa(word, pair) {
  const [withBatchim, without] = pair.split('/');
  const c = closes(word);
  if (pair === '으로/로') return c > 0 && c !== 8 ? withBatchim : without;
  return c > 0 ? withBatchim : without;
}

/** Saves text as a file the browser downloads. */
export function download(text, filename, type = 'application/json') {
  const url = URL.createObjectURL(new Blob([text], { type }));
  const a = h('a', { href: url, download: filename });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

/** A category color over midnight at a strength, as the app fills blocks (0.80 projects, 0.52 routines). */
export function over(hex, alpha) {
  if (!hex) return `rgba(122, 140, 196, ${alpha * 0.6})`;
  const c = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
  const mid = [5, 8, 26];
  return `rgb(${c.map((v, i) => Math.round(alpha * v + (1 - alpha) * mid[i])).join(', ')})`;
}
