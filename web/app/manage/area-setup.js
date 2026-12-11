// 카테고리 정하기 (S29), as iOS's LifeAreaSetupView: while no 카테고리 exists at all, 관리 › 카테고리 offers six to start
// from, each with its icon, its name, and a switch that keeps it. 이 설정으로 시작하기 makes the ones kept in their
// order, with the presets' colors in that order. 편집 in the bar shows each row's handle, which drags it (onMove).
import { PALETTE, newId } from '../../core/model.js';
import { now } from '../clock.js';
import { ask, button, h, svg, textInput } from '../ui.js';
import { dock, dragToReorder, save, tile } from './common.js';

document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL('./start.css', import.meta.url).href }));

// iOS's DefaultLifeAreaDrafts. The web's icon set names the same symbols with .fill.
const DEFAULTS = [
  ['창작', 'paintpalette.fill'], ['커리어·학업', 'graduationcap.fill'], ['건강', 'heart.fill'],
  ['생활', 'house.fill'], ['관계', 'person.2.fill'], ['휴식', 'bed.double.fill'],
];

const states = new WeakMap(); // per open sheet, so a redraw keeps what was typed

function stateOf(sheet) {
  if (!states.has(sheet)) states.set(sheet, { editing: false, items: DEFAULTS.map(([name, icon]) => ({ name, icon, included: true })) });
  return states.get(sheet);
}

/** The color a kept draft gets: the presets in order; none for one left out, or past the eighth. */
const colorOf = (items, item) => (item.included ? PALETTE[items.filter((x) => x.included).indexOf(item)] ?? null : null);

/** Draws the setup into 관리 › 카테고리's sheet. `pickIcon({ icon, color }, pick)` is its icon picker. */
export function renderAreaSetup(body, sheet, pickIcon) {
  const state = stateOf(sheet);
  const { items } = state;
  const redraw = () => sheet.refresh();
  const moveTo = (i, to) => {
    if (to === i) return;
    items.splice(to, 0, ...items.splice(i, 1));
    redraw();
  };
  sheet.setTitle('카테고리 정하기');
  // iOS's toolbar has 편집 (완료 while editing) at its trailing end: in 관리 after the bar's buttons, on a sheet with 닫기
  // just before it. Each draw puts in a new one; start.css hides it once the sheet is no longer the setup.
  const panel = body.closest('.sheet');
  panel.querySelector('.m-setup__edit')?.remove();
  const edit = button(state.editing ? '완료' : '편집', () => { state.editing = !state.editing; redraw(); }, { kind: 'plain', small: true });
  edit.classList.add('m-setup__edit');
  const actions = panel.querySelector('.management-toolbar__actions');
  if (actions) actions.append(edit);
  else panel.querySelector('.sheet__bar')?.lastElementChild?.before(edit);
  body.append(
    h('p', { class: 'm-setup__intro' }, '지금 중요한 카테고리를 골라 주세요. 이름과 아이콘은 나중에 바꿀 수 있어요.'),
    h('section', { class: 'group m-setup' },
      h('h2', { class: 'group__title' }, '기본 카테고리'),
      h('div', { class: 'group__body' }, items.map((item, i) => {
        const color = colorOf(items, item);
        const name = textInput({ value: item.name, max: 40, onInput: (v) => { item.name = v; } });
        name.setAttribute('aria-label', '카테고리 이름');
        const row = h('div', { class: `m-setup__row${item.included ? '' : ' is-out'}${state.editing ? ' m-drag' : ''}` },
          h('div', { class: 'm-setup__line' },
            h('button', { type: 'button', class: 'm-setup__icon', 'aria-label': '아이콘 선택',
              onclick: () => pickIcon({ icon: item.icon, color }, (icon) => { item.icon = icon; redraw(); }) }, tile(color, 36, item.icon)),
            name,
            h('button', { type: 'button', class: 'm-switch m-setup__switch', role: 'switch', 'aria-checked': String(item.included),
              'aria-label': `${item.name}, 포함`, onclick: () => { item.included = !item.included; redraw(); } },
            h('span', { class: 'm-switch__track', 'aria-hidden': 'true' }))),
          h('div', { class: 'm-setup__meta' }, h('span', null, `현재 순서 ${i + 1}`)));
        if (state.editing) {
          const handle = h('button', { type: 'button', class: 'm-drag__handle', 'aria-label': `${item.name} 순서 변경` }, svg('menu', 20));
          handle.addEventListener('keydown', (e) => {
            const to = { ArrowUp: i - 1, ArrowDown: i + 1 }[e.key];
            if (to == null || to < 0 || to >= items.length) return;
            e.preventDefault();
            state.focus = to;
            moveTo(i, to);
          });
          dragToReorder(row, handle, (to) => moveTo(i, to));
          row.append(handle);
        }
        return row;
      }))),
    dock(button('이 설정으로 시작하기', () => complete(sheet), { kind: 'primary', wide: true, coachTarget: true, disabled: !items.some((x) => x.included) })));
  // A move by key draws the list again; the handle that moved keeps the focus.
  if (state.focus != null) body.querySelectorAll('.m-setup .m-drag__handle')[state.focus]?.focus({ preventScroll: true });
  state.focus = null;
}

async function complete(sheet) {
  const kept = stateOf(sheet).items.filter((x) => x.included);
  const problem = !kept.length ? '시작하려면 카테고리를 하나 이상 골라 주세요.'
    : kept.some((x) => !x.name.trim()) ? '카테고리 이름을 입력해 주세요.' : null;
  if (problem) return ask({ title: '문제가 생겼어요', text: problem, confirm: '확인', cancel: null });
  const at = now().toISOString();
  const categories = kept.map((x, order) => ({
    key: newId('c'), name: x.name.trim(), color: PALETTE[order] ?? null, icon: x.icon, parent: null, archived: false, order, createdAt: at,
  }));
  if (await save({ put: { categories } }, { label: '카테고리 정하기', summary: `카테고리 ${categories.length}개 추가` })) states.delete(sheet);
}
