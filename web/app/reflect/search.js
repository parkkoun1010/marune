// 검색 (CA-12), as iOS's ScheduleSearchView: a sheet with the keyboard up, results as they are typed, and a result opens
// its 일정 상세 over the search, which reads the results again once it is changed and closes (D45). 찾은 것이 없어요
// waits 0.3초, so it does not flicker while Korean is still being composed (D43).

import { recordId } from '../../core/model.js';
import { openItem } from '../shell.js';
import { store } from '../store.js';
import { h, openSheet, svg } from '../ui.js';
import { buildIndex, resultIcon, search } from './logic/search.js';
import { recordIcon } from './mark.js';
import { categoryColor, dayShort, nowStamp, when } from './words.js';

const GLYPH = { light: 'var(--text)', dark: 'var(--midnight)', slate: 'var(--slate)' };

/** A result's row, as iOS's (D44): the kind's icon on its 카테고리's tile, the title, the day and time, and the record's mark. */
function resultRow(entry, nowS) {
  const look = resultIcon(entry, categoryColor(store.data, entry.category));
  let detail, record = null;
  if (entry.type === 'memo') {
    const last = entry.memo.end;
    detail = entry.memo.start === last ? dayShort(entry.memo.start, nowS) : `${dayShort(entry.memo.start, nowS)} – ${dayShort(last, nowS)}`;
  } else {
    detail = when(entry.start, entry.end, nowS);
    record = store.data.records.find((r) => r.id === recordId({ kind: entry.type === 'plan' ? 'block' : 'event', id: entry.id }));
  }
  return h('button', { type: 'button', class: 'result', 'aria-description': '두 번 탭하면 일정 상세가 열려요',
    onclick: (e) => { e.currentTarget.blur(); openItem(entry.type, entry.id); } },
    h('span', { class: 'flow__icon', style: { background: look.fill, color: GLYPH[look.glyph] } }, svg(look.icon, 16)),
    h('span', { class: 'result__body' }, h('span', { class: 'result__title' }, entry.title), h('span', { class: 'result__detail' }, detail)),
    record ? h('span', { class: `result__trailing rec--${record.status}` }, recordIcon(record.status, 22)) : null);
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

  function group(title, entries, nowS) {
    if (!entries.length) return null;
    return h('section', { class: 'results__group' }, title ? h('h2', { class: 'group__title' }, title) : null,
      h('div', { class: 'group__body' }, ...entries.map((e) => resultRow(e, nowS))));
  }

  function draw() {
    clearTimeout(emptyTimer);
    results.textContent = '';
    const nowS = nowStamp();
    const found = search(index, query, nowS);
    if (!found) return;
    if (!found.upcoming.length && !found.past.length) {
      emptyTimer = setTimeout(() => results.append(h('p', { class: 'empty' }, '찾은 것이 없어요')), 300);
      return;
    }
    // As iOS: 다가오는 일정 is named only above 지난 일정, which is always named.
    results.append(...[
      group(found.past.length ? '다가오는 일정' : null, found.upcoming, nowS),
      group('지난 일정', found.past, nowS)].filter(Boolean));
  }

  openSheet({
    title: '검색',
    full: true,
    onClose: () => { clearTimeout(emptyTimer); off?.(); },
    render(body) {
      body.append(input, results);
    },
  });
  // In the tap's own turn, so a phone raises its keyboard.
  input.focus();
  // A change made from a result (a record, a moved 일정) shows when the sheet is back.
  off = store.subscribe(() => { index = buildIndex(store.data, nowStamp()); draw(); });
}
