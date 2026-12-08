// 검색 (CA-12): a sheet with the keyboard up, results as they are typed, each opening its own screen. 검색 결과 없음
// waits 0.3초, so it does not flicker while Korean is still being composed.

import { recordId } from '../../core/model.js';
import { openItem } from '../shell.js';
import { store } from '../store.js';
import { h, openSheet, toast } from '../ui.js';
import { buildIndex, search } from './logic/search.js';
import { openRecord } from './record.js';
import { categoryColor, dayShort, nowStamp, recordText, when } from './words.js';

const KIND_NAMES = { project: '프로젝트', task: '할 일', routine: '루틴' };
const LIMIT = 60;

/** Opens a result's detail, or its day on Today when details are unavailable. */
function open(entry, close) {
  close();
  if (entry.type === 'plan' || entry.type === 'event') {
    if (openItem(entry.type, entry.id)) return;
    const ref = { kind: entry.type === 'plan' ? 'block' : 'event', id: entry.id };
    const record = store.data.records.find((r) => r.id === recordId(ref)) ?? null;
    const minutes = Math.round((Date.parse(entry.end) - Date.parse(entry.start)) / 60000);
    if (entry.start <= nowStamp()) openRecord({ type: entry.type, id: entry.id, ref, title: entry.title, start: entry.start, end: entry.end, minutes, record });
    else openItem('calendarDate', entry.start.slice(0, 10));
    return;
  }
  if (!openItem(entry.type, entry.id)) toast('관리에서 확인할 수 있어요.');
}

function resultRow(entry, nowS, close) {
  const color = categoryColor(store.data, entry.category);
  let detail, trailing = null;
  if (entry.type === 'memo') {
    const last = entry.memo.end;
    detail = entry.memo.start === last ? dayShort(entry.memo.start, nowS) : `${dayShort(entry.memo.start, nowS)} – ${dayShort(last, nowS)}`;
    trailing = '메모';
  } else if (entry.start) {
    detail = when(entry.start, entry.end, nowS);
    const ref = { kind: entry.type === 'plan' ? 'block' : 'event', id: entry.id };
    const record = store.data.records.find((r) => r.id === recordId(ref));
    if (record) trailing = recordText(record);
  } else {
    detail = KIND_NAMES[entry.type];
  }
  return h('button', { type: 'button', class: 'result', onclick: () => open(entry, close) },
    h('span', { class: 'result__mark', style: { background: color ?? 'var(--slate)' } }),
    h('span', { class: 'result__body' }, h('span', { class: 'result__title' }, entry.title), h('span', { class: 'result__detail' }, detail)),
    trailing ? h('span', { class: 'result__trailing' }, trailing) : null);
}

export function openSearch() {
  let index = buildIndex(store.data, nowStamp());
  let query = '';
  let emptyTimer = null;
  let off = null;
  const results = h('div', { class: 'results', 'aria-live': 'polite' });
  const input = h('input', {
    type: 'search', class: 'search__input', placeholder: '일정, 할 일, 메모 찾기', 'aria-label': '검색', enterkeyhint: 'search',
    autocomplete: 'off', oninput: (e) => { query = e.target.value; draw(); },
  });
  let closeSheet = null;

  function group(title, entries, nowS) {
    if (!entries.length) return null;
    return h('section', { class: 'results__group' }, title ? h('h2', { class: 'group__title' }, title) : null,
      h('div', { class: 'group__body' }, ...entries.slice(0, LIMIT).map((e) => resultRow(e, nowS, closeSheet))));
  }

  function draw() {
    clearTimeout(emptyTimer);
    results.textContent = '';
    const nowS = nowStamp();
    const found = search(index, query, nowS);
    if (!found) return;
    const total = found.upcoming.length + found.items.length + found.past.length;
    if (!total) {
      emptyTimer = setTimeout(() => results.append(h('p', { class: 'empty' }, '검색 결과 없음')), 300);
      return;
    }
    const named = [found.upcoming, found.items, found.past].filter((g) => g.length).length > 1;
    results.append(...[
      group(named ? '다가오는 일정' : null, found.upcoming, nowS),
      group(named ? '항목' : null, found.items, nowS),
      group(named ? '지난 일정' : null, found.past, nowS)].filter(Boolean));
  }

  openSheet({
    title: '검색',
    full: true,
    onClose: () => { clearTimeout(emptyTimer); off?.(); },
    render(body, close) {
      closeSheet = close;
      body.append(input, results);
    },
  });
  // In the tap's own turn, so a phone raises its keyboard.
  input.focus();
  // A change made from a result (a record, a moved 일정) shows when the sheet is back.
  off = store.subscribe(() => { index = buildIndex(store.data, nowStamp()); draw(); });
}
