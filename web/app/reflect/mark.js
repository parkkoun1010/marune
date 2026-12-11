// The record mark of a block in Today's 일, as iOS's MaruneTodayRecordControl (CA-11, NW-03): at a row's end in the list
// and at a block's top right in the time grid. A block takes no record before it ends. Once it has ended, a tap records
// 완료 and a long press (or a right click) offers 일부 and 못 함; once it has a record, a tap opens 완료·일부·못 함 with
// the record checked, 기록 없음, and 다시 잡기 and 다시 계획하기 for what a record left of today's block of a 할 일. 일부
// asks 실제 진행 시간. As iOS, the mark itself is the only sign that a record was made.

import { replanBlock, retakeBlock, retakeOffered } from '../plan/request.js';
import { button, h, openMenu, openSheet, svg } from '../ui.js';
import { partialPick } from './logic/today.js';
import { clearRecord, saveRecord } from './record.js';
import { STATE_NAMES, duration, nowStamp } from './words.js';

/** iOS's long press, as 월's (calendar.js pressMonth). */
const HOLD = 350;
const NS = 'http://www.w3.org/2000/svg';

/** iOS's symbols for a record: circle, checkmark.circle.fill, circle.lefthalf.filled, xmark.circle. */
export function recordIcon(state, size) {
  const node = document.createElementNS(NS, 'svg');
  const set = (el, attrs) => { for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, v); return el; };
  const add = (tag, attrs) => node.append(set(document.createElementNS(NS, tag), attrs));
  set(node, { viewBox: '0 0 24 24', width: size, height: size, 'aria-hidden': 'true' });
  if (state === 'done') {
    add('circle', { cx: 12, cy: 12, r: 10.5, fill: 'currentColor', stroke: 'none' });
    add('path', { d: 'M7.4 12.4l3.1 3.1 6.1-6.5', fill: 'none', stroke: '#05081a', 'stroke-width': 2.2, 'stroke-linecap': 'round', 'stroke-linejoin': 'round' });
    return node;
  }
  add('circle', { cx: 12, cy: 12, r: 9.5, fill: 'none', stroke: 'currentColor', 'stroke-width': 2 });
  if (state === 'partial') add('path', { d: 'M12 2.5a9.5 9.5 0 0 0 0 19Z', fill: 'currentColor', stroke: 'none' });
  if (state === 'missed') add('path', { d: 'M9 9l6 6M15 9l-6 6', fill: 'none', stroke: 'currentColor', 'stroke-width': 2, 'stroke-linecap': 'round' });
  return node;
}

/**
 * The mark of a row ({ ref, title, start, end, minutes, record, recordable, unused }) in the list, or with `height` on a
 * block of the grid, where a block that has not ended shows none.
 */
export function recordMark(row, { height = null } = {}) {
  const onGrid = height != null;
  const state = row.record?.status ?? 'none';
  const size = onGrid ? Math.min(Math.max(height - 4, 9), 20) : 26;
  if (!row.record && !row.recordable) return onGrid ? null : h('span', { class: 'rec rec--later', 'aria-hidden': 'true' }, recordIcon('none', size));
  const node = h('button', {
    type: 'button', class: `rec rec--${state}${onGrid ? ' rec--grid' : ''}`, style: onGrid ? { height: `${Math.min(height, 30)}px` } : null,
  }, recordIcon(state, size));
  const partial = partialPick(row).options.length > 0;
  if (!row.record) {
    node.setAttribute('aria-label', '완료로 기록');
    node.title = '길게 누르면 일부나 못 함으로 기록해요';
    press(node, {
      tap: () => write(node, row, 'done'),
      hold: () => openMenu(node, [
        partial && { label: '일부', icon: recordIcon('partial', 20), run: () => askPartial(node, row) },
        { label: '못 함', icon: recordIcon('missed', 20), run: () => write(node, row, 'missed') },
      ], '기록'),
    });
    return node;
  }
  node.setAttribute('aria-label', `기록: ${STATE_NAMES[state]}`);
  node.setAttribute('aria-haspopup', 'menu');
  const choice = (s, run) => ({ label: STATE_NAMES[s], icon: recordIcon(s, 20), checked: state === s, run });
  const recovery = row.start.slice(0, 10) === nowStamp().slice(0, 10) && recoverable(row);
  const menu = () => openMenu(node, [
    choice('done', () => { if (state !== 'done') write(node, row, 'done'); }),
    partial && choice('partial', () => askPartial(node, row)),
    choice('missed', () => { if (state !== 'missed') write(node, row, 'missed'); }),
    '-',
    { label: '기록 없음', icon: recordIcon('none', 20), run: () => clear(node, row) },
    recovery && '-',
    recovery && { label: '다시 잡기', icon: svg('undo', 20), run: () => retake(row) },
    recovery && { label: '다시 계획하기', icon: svg('today', 20), run: () => replan(row) },
  ], '기록');
  press(node, { tap: menu, hold: menu });
  return node;
}

/** Whether a row offers 다시 잡기 and 다시 계획하기: time a record left, on a block of a 할 일 (iOS's planningTargetForBlock). */
export const recoverable = (row) => row.unused > 0 && retakeOffered(row.id);

/** 다시 잡기 (D39): Plan, with a 시간 잡기 request for the block's 할 일 fixed to the minutes a record left unused. */
export const retake = (row) => retakeBlock(row.id, row.unused);

/** 다시 계획하기 (D38): Plan, with a new 시간 잡기 request for the block's 할 일. */
export const replan = (row) => replanBlock(row.id);

/** A tap, and a long press or a right click (or the menu key). The click that ends a long press does nothing. */
function press(node, { tap, hold }) {
  let timer = null, held = false, x = 0, y = 0;
  const stop = () => { clearTimeout(timer); timer = null; };
  node.addEventListener('pointerdown', (e) => {
    held = false;
    stop();
    if (e.button !== 0) return;
    x = e.clientX; y = e.clientY;
    timer = setTimeout(() => { timer = null; held = true; navigator.vibrate?.(10); hold(); }, HOLD);
  });
  node.addEventListener('pointermove', (e) => { if (timer && Math.hypot(e.clientX - x, e.clientY - y) > 8) stop(); });
  for (const type of ['pointerup', 'pointercancel', 'pointerleave']) node.addEventListener(type, stop);
  node.addEventListener('click', (e) => {
    e.stopPropagation();
    if (held) { held = false; return; }
    tap();
  });
  node.addEventListener('contextmenu', (e) => {
    e.preventDefault();
    e.stopPropagation();
    stop();
    if (!held) hold();
  });
}

/** iOS's 실행 결과 기록 중 on the mark until Today draws again. */
function busy(node) {
  node.disabled = true;
  node.classList.add('is-saving');
  node.setAttribute('aria-label', '실행 결과 기록 중');
  node.replaceChildren(h('span', { class: 'rec__spin', 'aria-hidden': 'true' }));
}

async function write(node, row, status, minutes = null) {
  busy(node);
  await saveRecord(row, status, minutes);
}

async function clear(node, row) {
  busy(node);
  await clearRecord(row);
}

/** 실제 진행 시간, as iOS's sheet: 5분 steps up to the plan, from a recorded 일부 or else 5분, with 취소 and 기록. */
function askPartial(node, row) {
  const pick = partialPick(row);
  let minutes = pick.selected;
  openSheet({
    title: '실제 진행 시간',
    render(body, close) {
      const select = h('select', { class: 'select', 'aria-label': '실제 진행 시간' },
        pick.options.map((m) => h('option', { value: String(m), selected: m === minutes }, duration(m))));
      select.addEventListener('change', () => { minutes = Number(select.value); });
      body.append(h('p', { class: 'sheet__text' }, '실제로 얼마나 했는지 골라 주세요.'), select,
        h('div', { class: 'actions actions--pair' },
          button('취소', () => close(), { kind: 'quiet' }),
          button('기록', () => { close(); write(node, row, 'partial', minutes); }, { kind: 'primary' })));
    },
  });
}
