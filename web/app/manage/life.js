// 관리 › 보호 일정 (RL-01) as iOS's LifeFrameListView and LifeFrameEditorView, and + › 보호 일정 as DirectAddFlowView's
// lifeFrameEditor: the list in 고정 and 유동 with + in its bar, the editor of one item, and the + form that adds one
// item per group of days. What each says and may save is life-logic.js's; no change may leave a night without 수면.

import { newId } from '../../core/model.js';
import { DAY_NAMES } from '../../core/time.js';
import { openAdd } from '../shell.js';
import { store } from '../store.js';
import { ask, button, dateInput, field, h, section, segmented, svg, timeSelect } from '../ui.js';
import {
  addedView, categoryPicker, durationWheel, glyph, liveSheet, lockedCategory, projectPicker, said, today, toggle, unavailable,
} from './common.js';
import * as F from './life-logic.js';
import * as L from './logic.js';
import * as S from './start-logic.js';

document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL('./life.css', import.meta.url).href }));

// A press on the form ends a name's composing; the form that name changes is drawn again once the press is over, so
// the press still reaches what it pressed (nameField).
let pressing = false;
addEventListener('pointerdown', () => { pressing = true; }, true);
for (const type of ['pointerup', 'pointercancel']) addEventListener(type, () => { pressing = false; }, true);

/** 관리 › 보호 일정: 고정 and 유동, each row opening its editor; + in the bar opens + › 보호 일정 at once (C48). */
export function openLife({ onClose, onAddSaved } = {}) {
  const api = liveSheet({
    title: '보호 일정',
    onClose,
    onAdd: () => openLifeEditor(null, { onSaved: onAddSaved }),
    // A pull from the top reads the list again, as iOS's refreshable list (C6).
    pull: true,
    render(body) {
      const { fixed, flexible } = L.lifeList(store.data);
      if (!fixed.length && !flexible.length) {
        body.append(unavailable('보호 일정이 없어요', '추가 버튼에서 보호 일정을 만들 수 있어요.', 'shield'));
        return;
      }
      if (fixed.length) body.append(section('고정', fixed.map(lifeRow)));
      if (flexible.length) body.append(section('유동', flexible.map(lifeRow)));
    },
  });
  // The first-use guide waits for an item added from this + (coach.js).
  if (onAddSaved) api.body.parentElement.querySelector('[data-coach-target]')?.setAttribute('data-life-add', '');
  return api;
}

/** A row as iOS's LifeFrameRow: the name, its days and time, its 기간, and the chevron. */
function lifeRow(f) {
  const x = L.lifeText(f);
  return h('button', { type: 'button', class: 'row row--tap', onclick: () => openLifeItem(f) },
    h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, L.isSleep(f) ? '수면' : f.title),
      h('span', { class: 'row__detail' }, `${x.days} ${x.time}`),
      x.period ? h('span', { class: 'life-row-item__period' }, x.period) : null),
    h('span', { class: 'row__trailing' }, glyph('chevronRight', 14)));
}

/** A stored item's editor; with `f` null, + › 보호 일정 (`onBack` goes back to +, `onSaved` follows an add). */
export function openLifeEditor(f = null, { onSaved = null, onBack = null } = {}) {
  return f ? openLifeItem(f) : openLifeAdd({ onBack, onSaved });
}

/**
 * One stored item as iOS's LifeFrameEditorView: name, 고정 or 유동, days, times, 이동 시간, project, 카테고리, and
 * 기간. 저장 stays off until something changes and nothing is wrong; 지우기 asks first. Neither can be taken back.
 */
function openLifeItem(f) {
  let d = F.editDraft(f, today());
  let showsTravel = f.travelBefore + f.travelAfter > 0;
  let working = false;
  // What a refused 지우기 or a failed write said; it goes once the draft changes, as iOS's errorMessage.
  let problem = null;
  let sync = () => {};
  return liveSheet({
    title: L.isSleep(f) ? '수면' : f.title,
    render(body, close, api) {
      const data = store.data;
      const v = F.editView(d);
      const redraw = () => redrawKeeping(api);
      const change = (next, drawn = true) => {
        d = next;
        problem = null;
        if (drawn) redraw();
        else sync();
      };
      const message = h('p', { class: 'life-error', role: 'alert' });
      const dropped = h('p', { class: 'life-caption' });
      const saveButton = button(working ? '저장하는 중…' : '저장', submit, { kind: 'primary', wide: true });
      sync = () => {
        const r = F.editResult(store.data, d);
        const text = problem ?? r.message;
        message.replaceChildren(...(text ? [alertMark(), h('span', null, text)] : []));
        message.hidden = !text;
        dropped.textContent = r.dropped ?? '';
        dropped.hidden = !r.dropped;
        saveButton.disabled = working || !r.canSave;
      };
      async function submit() {
        const r = F.editResult(store.data, d);
        if (working || !r.canSave) return;
        working = true;
        redraw();
        const ok = await write({ put: { life: [r.doc] } }, '보호 일정 편집', said(r.doc.title, '보호 일정', '수정'));
        working = false;
        if (ok) close();
        else {
          problem = '저장하지 못했어요. 다시 시도해 주세요.';
          redraw();
        }
      }
      // One that would leave a night without 수면 is refused before it asks (C61).
      async function remove() {
        if (working) return;
        problem = F.deleteRefusal(store.data, f.id);
        if (problem) return sync();
        if (!await ask({ title: '이 보호 일정을 지울까요?', text: '지난 날짜의 캘린더에서도 사라져요.', confirm: '지우기', danger: true })) return;
        working = true;
        redraw();
        const ok = await write({ remove: { life: [f.id] } }, '보호 일정 삭제', said(f.title, '보호 일정', '삭제'));
        working = false;
        if (ok) close();
        else {
          problem = '지우지 못했어요. 다시 시도해 주세요.';
          redraw();
        }
      }
      const toggleDay = (day) => change({ ...d, days: d.days.includes(day) ? d.days.filter((x) => x !== day) : [...d.days, day].sort((a, b) => a - b) });
      const surface = h('div', { class: 'life-panel' },
        levelPills(v.level, (level) => change(F.selectLevel(d, level))),
        caption(v.note),
        chips(d.days, toggleDay),
        v.sleep ? caption(F.SLEEP_NIGHT_NOTE) : null,
        d.need != null ? field(v.needTitle, durationWheel(d.need, (m, raised) => change({ ...d, need: m }, raised), 23)) : null,
        v.offersBand ? keyed(toggle('시간대 정하기', d.band, (on) => change({ ...d, band: on })), 'band') : null,
        v.showsTimes ? h('div', { class: 'pair' },
          field(v.startTitle, timeSelect({ value: d.start, onChange: (m) => change({ ...d, start: m }, false) })),
          field(v.endTitle, timeSelect({ value: d.end, onChange: (m) => change({ ...d, end: m }, false) }))) : null,
        v.keepsTravel ? [h('hr', { class: 'life-divider' }),
          // Turning it off clears both lengths, as iOS's switch does.
          keyed(toggle('이동 시간 정하기', showsTravel, (on) => {
            showsTravel = on;
            change(on ? d : { ...d, travelBefore: 0, travelAfter: 0 });
          }), 'travel'),
          showsTravel ? h('div', { class: 'pair' },
            field('가기 전 이동', durationWheel(d.travelBefore, (m) => change({ ...d, travelBefore: m }, false), 4, 0)),
            field('끝난 뒤 이동', durationWheel(d.travelAfter, (m) => change({ ...d, travelAfter: m }, false), 4, 0))) : null] : null);
      body.append(h('div', { class: 'form life-form' },
        nameField(d.title, { onName: (title) => { d = { ...d, title }; problem = null; }, changes: () => F.editView(d).sleep !== v.sleep, redraw, sync: () => sync() }),
        surface,
        projectPicker(data, d.project, (key) => change(F.withProject(d, projectOf(store.data, key))), { cards: true }),
        lifeCategory(data, d, L.categoryLook(data, f.category).key, (key) => change({ ...d, category: key })),
        v.sleep ? null : h('div', { class: 'life-panel' },
          keyed(toggle('기간 정하기', d.period.on, (on) => change({ ...d, period: { ...d.period, on } })), 'period'),
          d.period.on ? [
            dateRow('시작일', d.period.start, (key) => change({ ...d, period: { ...d.period, start: key } }, false)),
            dateRow('종료일', d.period.end, (key) => change({ ...d, period: { ...d.period, end: key } }, false))] : null),
        dropped, message, saveButton,
        h('button', { type: 'button', class: 'life-delete', disabled: working, onclick: remove }, '보호 일정 지우기')));
      sync();
    },
  });
}

/**
 * + › 보호 일정 as iOS's lifeFrameEditor: a name, 고정 or 유동, the days in groups each with its own times, project,
 * 카테고리, and 기간. 추가 waits until every group can be kept (A16); each group is one item, added next to what is
 * stored, and the form ends on 보호 일정을 추가했어요 (A62).
 */
function openLifeAdd({ onBack, onSaved }) {
  let d = F.addDraft();
  let period = F.periodOf(null, null, today());
  const travelOpen = new Set();
  let submitting = false;
  let added = false;
  // What a refused 추가 said; as on iOS it stays until the next 추가.
  let problem = null;
  let sync = () => {};
  return liveSheet({
    title: '보호 일정',
    onBack,
    direct: !onBack,
    render(body, close, api) {
      if (added) {
        api.setTitle('');
        // 하나 더 추가 goes to +, also from 관리 › 보호 일정's + (iOS's backToMenu).
        addedView(body, { message: '보호 일정을 추가했어요', later: () => close(), another: () => { close({ immediate: true }); (onBack ?? openAdd)(); } });
        return;
      }
      const data = store.data;
      const v = F.addView(d);
      const redraw = () => redrawKeeping(api);
      const hint = h('p', { class: 'note' }, '이름을 입력하고 요일과 시간을 정해 주세요.');
      const add = button(submitting ? '추가하는 중…' : '추가', submit, { kind: 'primary', wide: true });
      sync = () => {
        const ready = Boolean(F.addItems(d, period));
        hint.hidden = ready;
        add.disabled = submitting || !ready;
      };
      async function submit() {
        const items = F.addItems(d, period);
        if (submitting || !items) return;
        submitting = true;
        problem = null;
        redraw();
        // iOS's form lets a 기간 that ends before it starts through, and its store refuses it.
        const docs = F.periodInverted(items) ? null : F.additions(store.data.life, items.map((x) => ({ id: newId('l'), ...x })));
        const ok = docs != null && (!docs.length || await write({ put: { life: docs } }, '보호 일정 추가', said(items[0].title, '보호 일정', '추가')));
        submitting = false;
        if (ok) {
          added = true;
          onSaved?.();
        } else problem = F.ADD_FAILURE;
        redraw();
      }
      body.append(h('div', { class: 'form life-form' },
        h('p', { class: 'direct-intro' }, '계획에서 먼저 비워 두는 시간이에요.'),
        nameField(d.title, { onName: (title) => { d = F.withTitle(d, title); }, changes: () => F.addView(d).sleep !== v.sleep, redraw, sync: () => sync() }),
        h('div', { class: 'life-level' }, levelPills(d.level, (level) => { d = { ...d, level }; redraw(); }), caption(v.note)),
        v.offersBand ? h('div', { class: 'life-panel' }, keyed(toggle('시간대 정하기', d.band, (on) => { d = { ...d, band: on }; redraw(); }), 'band')) : null,
        dayGroups(v, redraw),
        projectPicker(data, d.project, (key) => { d = F.withProject(d, projectOf(store.data, key)); redraw(); }, { cards: true }),
        lifeCategory(data, d, null, (key) => { d = { ...d, category: key }; redraw(); }),
        v.sleep ? null : h('div', { class: 'life-panel' },
          keyed(toggle('기간 정하기', period.on, (on) => { period = { ...period, on }; redraw(); }), 'period'),
          period.on ? [
            dateRow('시작일', period.start, (key) => { period = { ...period, start: key }; sync(); }),
            dateRow('종료일', period.end, (key) => { period = { ...period, end: key }; sync(); })] : null),
        problem ? h('p', { class: 'life-error', role: 'alert' }, alertMark(), h('span', null, problem)) : null,
        hint, add));
      sync();
    },
  });

  /** The days in groups as iOS's FirstRunDayGroupEditor: 매일, 평일/주말, or 요일별 지정, each group with its times. */
  function dayGroups(v, redraw) {
    const p = d.pattern;
    const left = S.unassigned(p);
    const others = (r) => new Set(p.rows.filter((x) => x !== r).flatMap((x) => x.days));
    // A row by its id in the draft as it is now, since typing a name can move 평일/주말's rows before this is drawn.
    const edit = (r, apply, drawn = false) => {
      const row = d.pattern.rows.find((x) => x.id === r.id);
      if (row) apply(row);
      if (drawn) redraw();
      else sync();
    };
    const setPattern = (next) => {
      d = { ...d, pattern: next };
      redraw();
    };
    return h('div', { class: 'life-groups' },
      modePicker(p.mode, (mode) => {
        travelOpen.clear();
        setPattern(S.selectMode(d.pattern, mode));
      }),
      v.dayNote ? caption(v.dayNote) : null,
      p.rows.map((r) => {
        const title = S.rowTitle(p, r);
        const travel = travelOpen.has(r.id) || r.travelBefore > 0 || r.travelAfter > 0;
        const need = F.rowNeed(r);
        // A row with no length of its own shows its range as its length, so a new time draws it again.
        const time = (key) => (m) => edit(r, (row) => { row[key] = m; }, v.ranges && r.need == null);
        return h('section', { class: 'life-panel', 'aria-label': title },
          h('header', { class: 'life-row__head' }, h('h3', null, title),
            p.mode === 'custom' && p.rows.length > 1 ? h('button', { type: 'button', class: 'life-row__delete', onclick: () => {
              travelOpen.delete(r.id);
              setPattern({ ...d.pattern, rows: d.pattern.rows.filter((x) => x.id !== r.id) });
            } }, '삭제') : null),
          p.mode === 'custom' ? chips(r.days, (day) => edit(r, (row) => {
            row.days = row.days.includes(day) ? row.days.filter((x) => x !== day) : [...row.days, day].sort((a, b) => a - b);
          }, true), { taken: others(r), key: `row-${r.id}` }) : null,
          v.ranges ? field(v.needTitle, durationWheel(need, (m, raised) => edit(r, (row) => { row.need = m; }, raised), 23)) : null,
          v.ranges && need === 0 ? h('p', { class: 'life-warn' }, '시간을 선택해 주세요.') : null,
          v.showsTimes ? h('div', { class: 'pair' },
            field(v.startTitle, timeSelect({ value: r.start, onChange: time('start') })),
            field(v.endTitle, timeSelect({ value: r.end, onChange: time('end') }))) : null,
          v.travelRows ? [h('hr', { class: 'life-divider' }),
            keyed(toggle('이 시간 패턴에 이동시간 추가', travel, (on) => edit(r, (row) => {
              if (on) travelOpen.add(r.id);
              else {
                travelOpen.delete(r.id);
                row.travelBefore = 0;
                row.travelAfter = 0;
              }
            }, true)), `travel-${r.id}`),
            travel ? [h('div', { class: 'pair' },
              field('가기 전 이동', durationWheel(r.travelBefore, (m) => edit(r, (row) => { row.travelBefore = m; }), 4, 0)),
              field('끝난 뒤 이동', durationWheel(r.travelAfter, (m) => edit(r, (row) => { row.travelAfter = m; }), 4, 0))),
            caption('이동시간은 이 요일과 시간에만 붙어요.')] : null] : null);
      }),
      p.mode === 'custom' && left.length ? [
        h('button', { type: 'button', class: 'life-add-row', data: { focusKey: 'add-row' }, onclick: () => setPattern(F.addRow(d.pattern)) },
          glyph('plus', 16), '시간 패턴 추가'),
        caption(`아직 시간을 정하지 않은 요일: ${left.map((day) => DAY_NAMES[day][0]).join('·')}`)] : null);
  }
}

/** Writes a change as common.js's save() does, but leaves a failure for the form to say, as iOS's forms do. */
async function write(patch, label, summary) {
  try {
    await store.write(patch, { undo: label, log: { kind: 'baseline', summary } });
    return true;
  } catch (err) {
    console.error(err);
    return false;
  }
}

/**
 * 이름, as iOS's MaruneTextInput. Whether the name is 수면 changes the form (`changes()`), which is then drawn again:
 * not while the IME composes, and after a press is over; otherwise only what depends on the name changes (`sync`).
 */
function nameField(value, { onName, changes, redraw, sync }) {
  const input = h('input', { type: 'text', value, maxlength: 40, placeholder: '예: 수업, 저녁, 수면', autocomplete: 'off', data: { focusKey: 'name' } });
  const later = () => (pressing ? setTimeout(later, 50) : setTimeout(() => (changes() ? redraw() : sync()), 0));
  const settle = () => (changes() ? later() : sync());
  input.addEventListener('input', (e) => {
    onName(input.value);
    if (e.isComposing) sync();
    else settle();
  });
  input.addEventListener('compositionend', settle);
  return field('이름', input);
}

/** Draws the form again, keeping the focus on the control that had it (its data-focus-key) and a field's caret. */
function redrawKeeping(api) {
  const active = document.activeElement;
  const key = api.body.contains(active) ? active.dataset.focusKey : null;
  const caret = active?.selectionStart != null ? [active.selectionStart, active.selectionEnd] : null;
  api.refresh();
  const next = key ? api.body.querySelector(`[data-focus-key="${CSS.escape(key)}"]`) : null;
  if (!next) return;
  next.focus({ preventScroll: true });
  if (caret) next.setSelectionRange?.(...caret);
}

const keyed = (node, key) => {
  node.dataset.focusKey = key;
  return node;
};

const caption = (text) => h('p', { class: 'life-caption' }, text);

/** 고정 and 유동, as iOS's FirstRunPillSelector. */
function levelPills(level, onPick) {
  const pills = segmented({ label: '고정 또는 유동', value: level, options: [['fixed', '고정'], ['flexible', '유동']], onChange: onPick });
  pills.classList.add('life-pills');
  [...pills.children].forEach((b, i) => { b.dataset.focusKey = `level-${i}`; });
  return pills;
}

/** 매일, 평일/주말, or 요일별 지정, as iOS's FirstRunModePicker: the one picked has a check. */
function modePicker(mode, onPick) {
  const options = [['everyDay', '매일'], ['weekdayWeekend', '평일/주말'], ['custom', '요일별 지정']];
  const seg = segmented({ label: '요일 나누기', value: mode, options, onChange: onPick });
  seg.classList.add('life-pattern');
  [...seg.children].forEach((b, i) => {
    b.dataset.focusKey = `mode-${options[i][0]}`;
    if (options[i][0] === mode) b.prepend(svg('check', 12));
  });
  return seg;
}

/** The seven days, Monday first, as iOS's FirstRunWeekdayChips; a day in `taken` that this row has not is off. */
function chips(value, onToggle, { taken = new Set(), key = 'day' } = {}) {
  return h('div', { class: 'life-chips', role: 'group', 'aria-label': '요일' }, DAY_NAMES.map((name, day) => {
    const on = value.includes(day);
    return h('button', { type: 'button', class: 'life-chip', 'aria-pressed': String(on), 'aria-label': name,
      disabled: taken.has(day) && !on, data: { focusKey: `${key}-${day}` }, onclick: () => onToggle(day) }, name[0]);
  }));
}

/** A date as iOS's DatePicker row: its name, then the date; a cleared field keeps the date it had. */
function dateRow(label, value, onPick) {
  return h('label', { class: 'life-date' }, h('span', null, label), dateInput({ value, onChange: (v) => { if (v) onPick(v); } }));
}

/** The project picked with its top 카테고리, since a 보호 일정 item keeps no 세부 카테고리; null for 없음. */
function projectOf(data, key) {
  const p = key ? data.projects.find((x) => x.key === key) : null;
  return p ? { key: p.key, category: L.categoryLook(data, p.category).key } : null;
}

/**
 * 카테고리 as iOS's LifeFrameCategoryPicker, shown when there is one to pick: 없음 and the 카테고리, or the project's,
 * locked, when it is one of them or `kept`, the stored item's own.
 */
function lifeCategory(data, d, kept, onPick) {
  const tops = L.topCategories(data);
  const project = d.project ? data.projects.find((p) => p.key === d.project) : null;
  const lockedTo = project ? L.categoryLook(data, project.category).key : null;
  if (lockedTo && (lockedTo === kept || tops.some((c) => c.key === lockedTo))) return h('div', { class: 'life-panel' }, lockedCategory(data, lockedTo));
  return tops.length ? categoryPicker(data, d.category, onPick, { none: true, cards: true, subs: false }) : null;
}

/** iOS's exclamationmark.circle.fill before what went wrong. */
function alertMark() {
  const ns = 'http://www.w3.org/2000/svg';
  const node = document.createElementNS(ns, 'svg');
  const set = (el, attrs) => Object.entries(attrs).forEach(([k, v]) => el.setAttribute(k, v));
  set(node, { viewBox: '0 0 24 24', width: '14', height: '14', 'aria-hidden': 'true' });
  const circle = document.createElementNS(ns, 'circle');
  set(circle, { cx: '12', cy: '12', r: '10', fill: 'currentColor' });
  const mark = document.createElementNS(ns, 'path');
  set(mark, { d: 'M12 7v6.2M12 16.8v.2', stroke: '#05081a', 'stroke-width': '2.4', 'stroke-linecap': 'round' });
  node.append(circle, mark);
  return node;
}
