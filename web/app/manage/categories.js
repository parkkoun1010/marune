// 관리 › 카테고리 (LS-01..03), as iOS's LifeStructureView: each 카테고리 with its 세부 카테고리 and the projects, tasks,
// and routines in it; the editors, the order, the 보관함, deleting with what moves where, and 카테고리 정리.

import { darkInk } from '../../core/look.js';
import { PALETTE, isSubCategory } from '../../core/model.js';
import { store } from '../store.js';
import { ask, button, field, h, openMenu, openSheet, over, section, svg, textInput, toast } from '../ui.js';
import { renderAreaSetup } from './area-setup.js';
import { catalogIcon, categoryGlyph, categoryIconGroups } from './category-icons.js';
import {
  dragToReorder, glyph, inputRow, liveSheet, menuRow, nowIso, requiredCategory, said, save, swipeAction, tile, toggle, toolButton, unavailable,
} from './common.js';
import * as L from './logic.js';
import { openProject, openProjects } from './projects.js';
import { openRoutineEditor, openRoutines } from './routines.js';
import { openTask } from './tasks.js';

const COLOR_NAMES = ['파랑', '주황', '초록', '자주', '청록', '올리브', '보라', '와인'];
const KINDS = { project: ['프로젝트', 'target'], task: ['할 일', 'checklist'], routine: ['루틴', 'routine'] };

/** iOS's alert when the store refuses a change. */
const refuse = (text) => ask({ title: '문제가 생겼어요', text, confirm: '확인', cancel: null });
const kindWord = (c) => (isSubCategory(c) ? '세부 카테고리' : '카테고리');

/** Draws the sheet again and gives the focus back to what `selector` finds there, as the choice that redrew it had it. */
function redraw(api, selector) {
  api.refresh();
  api.body.querySelector(selector)?.focus({ preventScroll: true });
}

/**
 * 관리 › 카테고리. With no 카테고리 at all, archived ones included, it is 카테고리 정하기 (C7). Its bar has 관리 (C10),
 * 순서 변경 (C27), and + with 카테고리 추가 and 세부 카테고리 추가 (C9); `onAddSaved(key)` runs once a 카테고리 is added
 * from that + (the first-use guide). A pull from the top draws it again (C6).
 */
export function openCategories({ onClose, onAddSaved } = {}) {
  // Off each time the screen opens, and not saved (C13).
  let showsFinished = false;
  const manage = toolButton('moreCircle', '관리', () => openMenu(manage, [
    { label: '프로젝트 관리', icon: glyph('target', 18), run: () => openProjects() },
    { label: '루틴 관리', icon: glyph('routine', 18), run: () => openRoutines() },
    { label: '카테고리 보관함', icon: glyph('archive', 18), run: openArchive },
    { label: '카테고리 연결 점검', icon: glyph('checklist', 18), run: openResolution },
  ], '관리'), { lead: true });
  return liveSheet({
    title: '카테고리',
    onClose,
    pull: true,
    onAdd: (e) => openMenu(e.currentTarget, [
      { label: '카테고리 추가', icon: glyph('grid', 18), run: () => openCategoryEditor(null, onAddSaved) },
      { label: '세부 카테고리 추가', icon: glyph('tag', 18), run: () => openSubEditor(null, null) },
    ], '추가'),
    addLabel: '추가',
    headerActions: [manage, toolButton('reorder', '순서 변경', openReorder)],
    render(body, close, api) {
      const data = store.data;
      if (!data.categories.some((c) => !isSubCategory(c))) return renderAreaSetup(body, api, openCategoryIcons);
      api.setTitle('카테고리');
      const tops = L.topCategories(data);
      if (tops.length) {
        body.append(section(null, h('div', { class: 'row m-switch-row' },
          toggle('끝난 것도 보이기', showsFinished, (on) => { showsFinished = on; redraw(api, '.m-switch'); }))));
      }
      const { active, archived } = L.unresolvedItems(data);
      if (active.length + archived.length) {
        body.append(section(null, h('button', { type: 'button', class: 'row row--tap m-unresolved', onclick: openResolution },
          h('span', { class: 'row__body' },
            h('span', { class: 'm-unresolved__title' }, glyph('grid', 20), '카테고리를 정할 항목이 있어요'),
            h('span', { class: 'row__detail' }, `현재 사용 중 ${active.length}개 · 보관됨 ${archived.length}개`)),
          glyph('chevronRight', 14))));
      }
      if (!data.categories.some((c) => !c.archived)) {
        body.append(unavailable('카테고리가 없어요', '카테고리나 세부 카테고리를 추가해 보세요.', 'grid'));
      }
      const showFinished = () => { showsFinished = true; redraw(api, '.m-switch'); };
      for (const c of tops) body.append(areaSection(c, L.categoryListing(data, c.key, showsFinished), showFinished));
      const loose = L.subCategories(data, null);
      if (loose.length) body.append(section('카테고리 없는 세부 카테고리', loose.map(subRow)));
    },
  });
}

/** A 카테고리 as iOS's section: its head, its own items, what it says when it lists none, then each 세부 카테고리. */
function areaSection(c, listing, showFinished) {
  const rows = listing.items.map((item) => itemRow(item, false));
  if (listing.empty?.kind === 'noItems') rows.push(h('p', { class: 'row m-area__empty' }, '아직 항목이 없어요.'));
  if (listing.empty?.kind === 'allFinished') {
    rows.push(h('div', { class: 'row m-area__empty' }, h('span', null, '진행 중인 항목이 없어요.'),
      h('button', { type: 'button', class: 'm-area__show', onclick: showFinished }, `끝난 것 ${listing.empty.count}개 보기`)));
  }
  for (const g of listing.groups) rows.push(subRow(g.sub), ...g.items.map((item) => itemRow(item, true)));
  return h('section', { class: 'group m-area-group', 'aria-label': c.name }, areaHead(c, listing.counts), h('div', { class: 'group__body' }, rows));
}

/** The head of a 카테고리 (iOS's LifeAreaSectionHeader): its tile and name, its menu, and what it lists. */
function areaHead(c, counts) {
  const more = h('button', { type: 'button', class: 'icon-btn icon-btn--plain m-area__more', 'aria-label': `${c.name} 카테고리 작업`, 'aria-haspopup': 'menu' },
    glyph('moreCircle', 22));
  more.addEventListener('click', () => openMenu(more, [
    { label: '카테고리 편집', icon: svg('pencil', 18), run: () => { const now = store.find('categories', c.key); if (now) openCategoryEditor(now); } },
    { label: '세부 카테고리 추가', icon: glyph('tagPlus', 18), run: () => openSubEditor(null, c.key) },
    '-',
    { label: '보관', icon: glyph('archive', 18), run: () => archive(c) },
  ], `${c.name} 카테고리 작업`));
  return h('div', { class: 'm-area' },
    h('div', { class: 'm-area__line' }, tile(c.color, 26, c.icon ?? 'circle'), h('h2', { class: 'm-area__name' }, c.name), more),
    h('p', { class: 'm-area__counts' }, `세부 카테고리 ${counts.subs} · 프로젝트 ${counts.projects} · 할 일 ${counts.tasks} · 루틴 ${counts.routines}`));
}

/** A project, task, or routine (iOS's CategoryItemRowView); a finished one is muted and says 완료 or 보관됨. */
function itemRow(item, nested) {
  const [kind, icon] = KINDS[item.kind];
  const open = () => {
    if (item.kind === 'project') openProject(item.id);
    else if (item.kind === 'task') openTask(item.id);
    else {
      const r = store.find('routines', item.id);
      if (r) openRoutineEditor(r);
    }
  };
  return h('button', {
    type: 'button', class: `row row--tap m-item${nested ? ' m-item--nested' : ''}${item.finished ? ' is-finished' : ''}`,
    'aria-label': [`${kind} ${item.title}`, item.badge, item.detail].filter(Boolean).join(', '), onclick: open,
  }, glyph(icon, 20), h('span', { class: 'm-item__title' }, item.title),
  item.badge ? h('span', { class: 'm-item__badge' }, item.badge) : null,
  h('span', { class: 'm-item__detail' }, item.detail ?? ''), glyph('chevronRight', 14));
}

/** A 세부 카테고리 (iOS's CategoryRow): a tap edits it; a swipe offers 보관, and a long press 편집 and 보관 (C17). */
function subRow(s) {
  const edit = () => { const now = store.find('categories', s.key); if (now) openSubEditor(now); };
  const row = h('button', { type: 'button', class: 'row row--tap m-subrow', 'aria-label': `${s.name} 세부 카테고리 편집`, onclick: edit },
    glyph('tag', 20), h('span', { class: 'row__title' }, s.name));
  onHold(row, () => openMenu(row, [
    { label: '편집', icon: svg('pencil', 18), run: edit },
    { label: '보관', icon: glyph('archive', 18), run: () => archive(s) },
  ], s.name));
  return swipeAction(row, { label: '보관', icon: 'archive', tone: 'orange', run: () => archive(s) });
}

/** A long press, or the context menu (a right click), runs `run`; the click that ends a long press opens nothing. */
function onHold(node, run) {
  let timer = null;
  let start = [0, 0];
  let held = false;
  const stop = () => { clearTimeout(timer); timer = null; };
  node.addEventListener('pointerdown', (e) => {
    held = false;
    if (e.button !== 0) return;
    start = [e.clientX, e.clientY];
    stop();
    timer = setTimeout(() => { timer = null; held = true; run(); }, 500);
  });
  node.addEventListener('pointermove', (e) => { if (timer && Math.hypot(e.clientX - start[0], e.clientY - start[1]) > 10) stop(); });
  for (const type of ['pointerup', 'pointercancel', 'pointerleave']) node.addEventListener(type, stop);
  node.addEventListener('click', (e) => {
    if (!held) return;
    held = false;
    e.preventDefault();
    e.stopImmediatePropagation();
  }, true);
  node.addEventListener('contextmenu', (e) => {
    e.preventDefault();
    // A phone's long press asks for this menu too, before or after the timer.
    if (held) return;
    if (timer) held = true;
    stop();
    run();
  });
}

/** 보관 after iOS's question (C29); what still uses it refuses it in iOS's alert (C30, C31). */
async function archive(c) {
  const word = kindWord(c);
  const ok = await ask({ title: `‘${c.name}’ ${word}를 보관할까요?`, text: '항목은 삭제되지 않아요. 보관함에서 다시 복원할 수 있어요.', confirm: '보관하기' });
  const now = ok && store.find('categories', c.key);
  if (!now || now.archived) return;
  const refusal = L.archiveRefusal(store.data, now.key);
  if (refusal) return refuse(refusal);
  await save({ put: { categories: [{ ...now, archived: true }] } }, { label: `${word} 보관`, summary: said(now.name, word, '보관') });
}

// ---- editors

/** iOS's inline title between its toolbar's two sides: `lead` (취소, 닫기) and `trail` (저장, 완료), either one may be null. */
function inlineBar(api, lead, trail) {
  api.setBar({ lead: lead ?? h('span'), trail: trail ?? h('span') });
  api.body.parentElement.classList.add('m-editor');
}

const barButton = (label, run, disabled = false) => button(label, run, { kind: 'plain', small: true, disabled });

/** 취소 and 저장 around the title, as iOS's editors; 저장 is off while `ready()` is false (C19, C20). */
function editorBar(api, close, submit, ready) {
  const saveButton = barButton('저장', submit, !ready());
  inlineBar(api, barButton('취소', () => close()), saveButton);
  return saveButton;
}

/** 카테고리 추가 and 카테고리 편집 (iOS's LifeAreaEditorView): 아이콘, 이름, and 색. `onSaved(key)` runs after adding one. */
export function openCategoryEditor(c = null, onSaved = null) {
  const draft = { name: c?.name ?? '', color: c ? c.color : L.nextColor(store.data), icon: c?.icon ?? 'circle' };
  const ready = () => Boolean(draft.name.trim());
  liveSheet({
    title: c ? '카테고리 편집' : '카테고리 추가',
    render(body, close, api) {
      const data = store.data;
      const submit = async () => {
        if (!ready()) return;
        const name = draft.name.trim();
        let doc;
        if (c) {
          const now = store.find('categories', c.key);
          if (!now) return close();
          // One with no icon keeps none while 원 stays, so a change of the color alone stays one (iOS's updateLifeArea).
          const icon = now.icon == null && draft.icon === 'circle' ? null : draft.icon;
          if (now.name === name && now.color === draft.color && (now.icon ?? null) === icon) return close();
          const { icon: _, ...rest } = now;
          doc = { ...rest, name, color: draft.color, ...(icon ? { icon } : {}) };
        } else doc = L.newCategory(store.data, { name, color: draft.color, icon: draft.icon }, nowIso());
        if (await save({ put: { categories: [doc] } }, { label: c ? '카테고리 편집' : '카테고리 추가', summary: said(name, '카테고리', c ? '수정' : '추가') })) {
          close();
          if (!c) onSaved?.(doc.key);
        }
      };
      const saveButton = editorBar(api, close, submit, ready);
      const name = textInput({ value: draft.name, max: 40, placeholder: '이름', onInput: (v) => { draft.name = v; saveButton.disabled = !ready(); } });
      name.setAttribute('aria-label', '이름');
      const pickIcon = (icon) => { draft.icon = icon; redraw(api, '.m-icon-field'); };
      body.append(
        section('카테고리 정보', h('div', { class: 'row m-info' }, iconField(draft.icon, draft.color, pickIcon), name)),
        section('색', colorChoice(draft.color, L.colorsInUse(data, c?.key), (color) => { draft.color = color; redraw(api, 'button.m-swatch[aria-checked="true"], .m-swatch.is-on input'); })));
    },
  });
}

const iconLabel = (name) => categoryIconGroups.flatMap(([, icons]) => icons).find(([key]) => key === catalogIcon(name))?.[1] ?? null;

/** The icon tile with its ⌄ badge before the name (iOS's LifeAreaIconField); it opens 아이콘. */
function iconField(icon, color, pick) {
  const label = iconLabel(icon);
  return h('button', { type: 'button', class: 'm-icon-field', 'aria-label': label ? `아이콘, ${label}` : '아이콘', 'aria-haspopup': 'dialog',
    onclick: () => openCategoryIcons({ icon, color }, pick) },
  tile(color, 40, icon), h('span', { class: 'm-icon-field__badge', 'aria-hidden': 'true' }, glyph('chevronDown', 10)));
}

/**
 * 아이콘 (iOS's LifeAreaIconPicker): the catalog's six groups, where a tap picks and closes. The current icon sits on
 * its color with a ring, the others on the raised surface; one the catalog does not have, such as 원, comes first as
 * 지금 아이콘 (C23–C25). 카테고리 정하기 opens it too: `pick(icon)` gets the choice.
 */
function openCategoryIcons({ icon, color }, pick) {
  const current = catalogIcon(icon) ?? (icon || 'circle');
  openSheet({ title: '아이콘', full: true, render(body, close, api) {
    body.classList.add('m-body');
    // 닫기 leads, as iOS's cancellationAction.
    inlineBar(api, barButton('닫기', () => close()), null);
    const groups = [...(catalogIcon(icon) ? [] : [['지금 아이콘', [[current, '지금 아이콘']]]]), ...categoryIconGroups];
    for (const [title, icons] of groups) {
      body.append(h('section', { class: 'm-icons', 'aria-label': title }, h('h3', { class: 'm-icons__title' }, title),
        h('div', { class: 'm-icons__grid' }, icons.map(([key, label]) => {
          const on = key === current;
          return h('button', { type: 'button', class: `m-icons__cell${on ? ' is-current' : ''}`, 'aria-label': label, 'aria-pressed': String(on),
            onclick: () => { close({ immediate: true }); pick(key); } },
          h('span', { class: 'm-icons__tile', style: on ? { background: over(color, 0.8), color: color && darkInk(color, 0.8) ? 'var(--midnight)' : null } : null },
            categoryGlyph(key, 36)));
        }))));
    }
  } });
}

/**
 * 색 (iOS's LifeAreaColorChoice): the eight presets, the chosen one ringed and checked, a dot under one another
 * 카테고리 uses, and 직접 고르기 for any other color through the system picker (C22).
 */
function colorChoice(value, used, onChange) {
  const chosen = value?.toUpperCase() ?? null;
  const custom = chosen && !PALETTE.includes(chosen) ? chosen : null;
  return h('div', { class: 'row m-swatches', role: 'radiogroup', 'aria-label': '색' },
    PALETTE.map((p, i) => h('button', { type: 'button', class: 'm-swatch', role: 'radio', 'aria-checked': String(chosen === p),
      'aria-label': used.has(p) ? `${COLOR_NAMES[i]}, 다른 카테고리가 쓰는 색` : COLOR_NAMES[i], onclick: () => onChange(p) },
    h('span', { class: 'm-swatch__dot', style: { backgroundColor: over(p, 0.8), color: darkInk(p, 0.8) ? 'var(--midnight)' : null } },
      chosen === p ? svg('check', 13) : null),
    h('span', { class: `m-swatch__used${used.has(p) ? ' is-on' : ''}` }))),
    // The system picker in a rainbow ring, with the picked color inside it (iOS's ColorPicker).
    h('label', { class: `m-swatch${custom ? ' is-on' : ''}` },
      h('span', { class: 'm-swatch__dot m-swatch__dot--any', style: custom ? { '--any': over(custom, 0.8) } : null },
        h('input', { type: 'color', value: (custom ?? PALETTE[0]).toLowerCase(), 'aria-label': custom ? '직접 고르기, 선택됨' : '직접 고르기',
          onchange: (e) => onChange(e.target.value.toUpperCase()) })),
      h('span', { class: 'm-swatch__used' })));
}

/**
 * 세부 카테고리 추가 and 세부 카테고리 편집 (iOS's ActivityCategoryEditorView): 이름 and 카테고리, 카테고리 없음 or an
 * active one. An edit may move it unless what uses it holds it there (C26). `parent` is where a new one starts.
 */
export function openSubEditor(sub = null, parent = null) {
  const draft = { name: sub?.name ?? '', parent: sub ? sub.parent ?? null : parent };
  const ready = () => Boolean(draft.name.trim());
  liveSheet({
    title: sub ? '세부 카테고리 편집' : '세부 카테고리 추가',
    render(body, close, api) {
      const data = store.data;
      const submit = async () => {
        if (!ready()) return;
        const name = draft.name.trim();
        if (!sub) {
          const doc = L.newCategory(store.data, { name, parent: draft.parent, sub: true }, nowIso());
          if (await save({ put: { categories: [doc] } }, { label: '세부 카테고리 추가', summary: said(name, '세부 카테고리', '추가') })) close();
          return;
        }
        const now = store.find('categories', sub.key);
        if (!now) return close();
        if (now.name === name && (now.parent ?? null) === draft.parent) return close();
        const refusal = L.subMoveRefusal(store.data, now.key, draft.parent);
        if (refusal) return refuse(refusal);
        if (await save(L.subPatch(store.data, now.key, { name, parent: draft.parent }), { label: '세부 카테고리 편집', summary: said(name, '세부 카테고리', '수정') })) close();
      };
      const saveButton = editorBar(api, close, submit, ready);
      const name = textInput({ value: draft.name, max: 40, placeholder: '이름', onInput: (v) => { draft.name = v; saveButton.disabled = !ready(); } });
      const current = L.topCategories(data).find((c) => c.key === draft.parent) ?? null;
      const choose = (key) => () => { draft.parent = key; redraw(api, '.m-menu-row__value'); };
      body.append(
        section('세부 카테고리 정보',
          inputRow(name, '이름'),
          menuRow('카테고리', h('span', { class: 'm-menu-row__pick' }, current ? tile(current.color, 20, current.icon ?? 'circle') : null, current?.name ?? '카테고리 없음'),
            () => [
              { label: '카테고리 없음', checked: draft.parent == null, run: choose(null) },
              ...L.topCategories(store.data).map((c) => ({ label: c.name, icon: tile(c.color, 20, c.icon ?? 'circle'), checked: c.key === draft.parent, run: choose(c.key) })),
            ], { text: current?.name ?? '카테고리 없음' })),
        h('p', { class: 'm-footnote' }, '연결된 프로젝트, 할 일, 루틴의 카테고리와 맞지 않으면 다른 카테고리로 옮길 수 없어요.'));
    },
  });
}

/**
 * + 's 새 카테고리 만들기 (iOS's inline sheet in DirectAddFlowView, A64): 새 카테고리 and 이 카테고리 만들기, with 취소.
 * It takes the first free preset and no icon; `onCreated(key)` picks it in the form.
 */
export function openNewCategory(onCreated) {
  let name = '';
  openSheet({ title: '새 카테고리 만들기', render(body, close, api) {
    body.classList.add('m-body');
    inlineBar(api, barButton('취소', () => close()), null);
    const make = button('이 카테고리 만들기', create, { kind: 'primary', wide: true, disabled: !name.trim() });
    const input = textInput({ value: name, max: 40, placeholder: '예: 창작, 연구, 여행', onInput: (v) => { name = v; make.disabled = !name.trim(); } });
    body.append(h('div', { class: 'form m-new-area' }, field('새 카테고리', input), make));
    requestAnimationFrame(() => input.focus({ preventScroll: true }));
    async function create() {
      if (!name.trim()) return;
      make.disabled = true;
      const key = await makeArea(name, null);
      close();
      if (key) onCreated(key);
      else toast('카테고리를 만들지 못했어요. 이름을 확인해 주세요.');
    }
  } });
}

// ---- order

/** 순서 변경 (iOS's LifeStructureReorderView): each row's handle drags it, or moves it with ↑ and ↓; a move saves at once. */
function openReorder() {
  let focus = null;
  liveSheet({
    title: '순서 변경',
    render(body, close, api) {
      inlineBar(api, null, barButton('완료', () => close()));
      const data = store.data;
      const tops = L.topCategories(data);
      const group = (title, docs, lead, summary) => section(title, docs.map((d, i) => dragRow(docs, i, lead(d), summary, () => { focus = d.key; })));
      // 카테고리 is there even with none active, as iOS's section is.
      body.append(group('카테고리', tops, (c) => categoryGlyph(c.icon ?? 'circle', 20), '카테고리 순서 변경'));
      for (const c of tops) {
        const subs = L.subCategories(data, c.key);
        if (subs.length) body.append(group(`${c.name} 세부 카테고리`, subs, () => glyph('tag', 20), `${c.name}의 세부 카테고리 순서 변경`));
      }
      const loose = L.subCategories(data, null);
      if (loose.length) body.append(group('카테고리 없는 세부 카테고리', loose, () => glyph('tag', 20), '카테고리 없는 세부 카테고리 순서 변경'));
      // A move by key draws the list again; the handle that moved keeps the focus.
      if (focus) body.querySelector(`[data-drag="${CSS.escape(focus)}"]`)?.focus({ preventScroll: true });
      focus = null;
    },
  });
}

/** A row of 순서 변경: the icon, the name, and the handle that moves `docs[index]` within `docs`. */
function dragRow(docs, index, lead, summary, keepFocus) {
  const d = docs[index];
  const move = async (to) => {
    const patch = L.moveTo('categories', docs, index, to);
    if (patch) await save(patch, { label: '순서 변경', summary });
  };
  const handle = h('button', { type: 'button', class: 'm-drag__handle', 'aria-label': `${d.name} 순서 변경`, data: { drag: d.key } }, svg('menu', 20));
  const row = h('div', { class: 'row m-drag' }, lead, h('span', { class: 'row__title' }, d.name), handle);
  handle.addEventListener('keydown', (e) => {
    const to = { ArrowUp: index - 1, ArrowDown: index + 1 }[e.key];
    if (to == null) return;
    e.preventDefault();
    keepFocus();
    move(to);
  });
  dragToReorder(row, handle, move);
  return row;
}

// ---- 보관함 and delete

/** 보관함 (iOS's ArchiveView): the archived 카테고리 and 세부 카테고리, each with what it holds, 복원, and 영구 삭제. */
function openArchive() {
  liveSheet({
    title: '보관함',
    render(body) {
      const data = store.data;
      const tops = L.topCategories(data, true);
      const subs = data.categories.filter((c) => isSubCategory(c) && c.archived).sort(L.kept);
      body.append(
        section('카테고리', tops.length ? tops.map((c) => archivedRow(data, c, categoryGlyph(c.icon ?? 'circle', 20), () => openDeleteReview(c)))
          : h('p', { class: 'row m-none' }, '보관된 카테고리가 없어요.')),
        section('세부 카테고리', subs.length ? subs.map((s) => archivedRow(data, s, glyph('tag', 20), () => deleteSub(s)))
          : h('p', { class: 'row m-none' }, '보관된 세부 카테고리가 없어요.')));
    },
  });
}

function archivedRow(data, c, icon, onDelete) {
  return h('div', { class: 'row m-archived' },
    h('span', { class: 'row__body' },
      h('span', { class: 'row__title m-archived__name' }, icon, c.name),
      h('span', { class: 'row__detail' }, L.archivedCategoryLine(data, c)),
      h('span', { class: 'm-archived__actions' },
        h('button', { type: 'button', class: 'btn btn--quiet btn--small', onclick: () => restore(c) }, glyph('restore', 16), '복원'),
        h('button', { type: 'button', class: 'btn btn--plain btn--small m-archived__delete', onclick: onDelete }, glyph('trash', 16), '영구 삭제'))));
}

/** 복원 without a question, last in its list (C34); a 세부 카테고리 whose 카테고리 is archived stays (C35). */
async function restore(c) {
  const now = store.find('categories', c.key);
  if (!now?.archived) return;
  const refusal = L.restoreRefusal(store.data, now.key);
  if (refusal) return refuse(refusal);
  const word = kindWord(now);
  await save({ put: { categories: [L.restoredCategory(store.data, now)] } }, { label: `${word} 복원`, summary: said(now.name, word, '복원') });
}

/** 세부 카테고리 영구 삭제 (C40). 되돌리기 follows it, so iOS's 되돌릴 수 없어요 is not said (decision 12). */
async function deleteSub(s) {
  const { projects, tasks, routines } = L.subUsage(store.data, s.key);
  const ok = await ask({ title: `‘${s.name}’ 세부 카테고리를 영구 삭제할까요?`,
    text: `연결된 프로젝트 ${projects}개, 할 일 ${tasks}개, 루틴 ${routines}개는 삭제되지 않아요. 세부 카테고리만 ‘없음’으로 바뀌어요.`, confirm: '영구 삭제', danger: true });
  if (ok && store.find('categories', s.key)) {
    await save(L.deleteSubPatch(store.data, s.key), { label: '세부 카테고리 삭제', summary: said(s.name, '세부 카테고리', '삭제'), undoToast: true });
  }
}

/**
 * 삭제 전 확인 (iOS's LifeAreaDeletionReviewView): what moves to which active 카테고리, the 세부 카테고리 that stay
 * (C37), the 일정 that let it go, then the delete (C36, C38, C39). 되돌리기 follows it, so iOS's 되돌릴 수 없어요 is not
 * said (decision 12).
 */
function openDeleteReview(c) {
  let target = null;
  let saving = false;
  liveSheet({
    title: '삭제 전 확인',
    render(body, close, api) {
      inlineBar(api, barButton('취소', () => close()), null);
      const data = store.data;
      const now = data.categories.find((x) => x.key === c.key);
      if (!now) {
        close();
        return;
      }
      const impact = L.deleteImpact(data, c.key);
      if (!impact.targets.some((t) => t.key === target)) target = null;
      const remove = async () => {
        if (saving) return;
        let patch;
        try {
          patch = L.deletePatch(store.data, c.key, target);
        } catch {
          return refuse('연결된 항목을 옮길 활성 카테고리를 선택해 주세요.');
        }
        saving = true;
        api.refresh();
        const done = await save(patch, { label: '카테고리 삭제', summary: said(now.name, '카테고리', '삭제'), undoToast: true });
        saving = false;
        if (done) close();
        else api.refresh();
      };
      body.append(section(null, h('p', { class: 'row' }, `‘${now.name}’ 카테고리를 삭제할까요?`)));
      if (impact.movable) {
        const line = (item, icon, kind) => h('div', { class: 'row m-moving' }, glyph(icon, 20), h('span', { class: 'row__title' }, item.title),
          h('span', { class: 'row__trailing' }, item.archived ? '보관됨' : kind));
        body.append(section('다른 카테고리로 옮길 항목', impact.projects.map((p) => line(p, 'target', '프로젝트')),
          impact.routines.map((r) => line(r, 'routine', '루틴')), impact.tasks.map((t) => line(t, 'checkCircle', '할 일'))));
        const chosen = impact.targets.find((t) => t.key === target);
        body.append(section('옮길 카테고리',
          menuRow('활성 카테고리 선택', chosen?.name ?? '선택해 주세요', () => [
            { label: '선택해 주세요', checked: target == null, run: () => { target = null; redraw(api, '.m-menu-row__value'); } },
            ...impact.targets.map((t) => ({ label: t.name, checked: t.key === target, run: () => { target = t.key; redraw(api, '.m-menu-row__value'); } })),
          ]),
          impact.targets.length ? null : h('p', { class: 'row m-warn' }, '먼저 남겨둘 활성 카테고리를 하나 만들어야 삭제할 수 있어요.')));
      }
      if (impact.subs.length) {
        body.append(section(null, h('p', { class: 'row' }, `세부 카테고리 ${impact.subs.length}개는 지우지 않고, 안의 항목과 함께 카테고리로 보관함에 남겨요.`)));
      }
      if (impact.detached) {
        body.append(section('함께 정리되는 연결', h('p', { class: 'row m-moving' }, glyph('calendarMinus', 20),
          h('span', { class: 'row__title' }, `일정 ${impact.detached}개의 카테고리 연결 해제`))));
      }
      const label = impact.movable ? '옮기고 카테고리 삭제' : impact.detached ? '연결을 정리하고 카테고리 삭제' : '카테고리 영구 삭제';
      body.append(h('div', { class: 'actions' }, button(label, remove, { kind: 'danger', wide: true, disabled: saving || (impact.movable > 0 && !target) })),
        h('p', { class: 'm-footnote' }, '위의 이동과 연결 해제도 함께 적용돼요.'));
    },
  });
}

// ---- 카테고리 정리

/**
 * 카테고리 정리 (iOS's LifeAreaResolutionView, C41): each project and routine with no 카테고리, the current ones and
 * then the archived ones, with its 카테고리 to pick or make; 이대로 정리하기 saves them all once each has one.
 */
function openResolution() {
  const picks = {};
  let saving = false;
  let error = null;
  const sheet = liveSheet({
    title: '카테고리 정리',
    render(body) {
      const data = store.data;
      const { active, archived } = L.unresolvedItems(data);
      const open = new Set(L.topCategories(data).map((c) => c.key));
      for (const [id, key] of Object.entries(picks)) if (!open.has(key)) delete picks[id];
      body.append(h('div', { class: 'm-resolve__head' }, h('h3', null, '어느 카테고리에 둘까요?'), h('p', null, '모든 항목에 카테고리를 정해 주세요.')));
      if (!active.length && !archived.length) {
        body.append(unavailable('모두 정리됐어요', '모든 프로젝트와 루틴에 카테고리가 있어요.', 'done'));
      } else {
        const card = (item, isArchived) => {
          const id = `${item.kind}:${item.key}`;
          const pick = (key) => { picks[id] = key; error = null; redraw(sheet, `[data-item="${CSS.escape(id)}"] .m-required__box`); };
          return h('div', { class: `m-resolve__card${isArchived ? ' is-archived' : ''}`, data: { item: id } },
            h('p', { class: 'm-resolve__item' }, glyph(item.kind === 'project' ? 'target' : 'routine', 20), item.title),
            requiredCategory(data, picks[id] ?? null, pick, () => openNewArea((name, icon) => createFor(name, icon, pick))));
        };
        body.append(resolveSection('현재 사용 중', '지금 계획에 쓰이는 프로젝트와 루틴', active.map((x) => card(x, false)), false));
        if (archived.length) body.append(resolveSection('보관한 항목', '지금 계획에 쓰이지 않는 항목', archived.map((x) => card(x, true)), true));
        const ready = !saving && [...active, ...archived].every((x) => picks[`${x.kind}:${x.key}`]);
        body.append(h('div', { class: 'actions' }, button(saving ? '정리하는 중…' : '이대로 정리하기', confirm, { kind: 'primary', wide: true, disabled: !ready })));
      }
      if (error) body.append(h('p', { class: 'error m-resolve__error' }, error));
    },
  });
  async function createFor(name, icon, pick) {
    const key = await makeArea(name, icon);
    if (!key) {
      error = '새 카테고리를 만들지 못했어요. 이름을 확인해 주세요.';
      sheet.refresh();
      return false;
    }
    pick(key);
    return true;
  }
  async function confirm() {
    let patch;
    try {
      patch = L.resolvePatch(store.data, picks);
    } catch {
      error = '그사이 항목이 바뀌었어요. 최신 상태를 다시 확인해 주세요.';
      sheet.refresh();
      return;
    }
    saving = true;
    sheet.refresh();
    const count = Object.values(patch.put).reduce((n, list) => n + list.length, 0);
    try {
      await store.write(patch, { undo: '카테고리 정리', log: { kind: 'baseline', summary: `항목 ${count}개의 카테고리 정리` } });
      error = null;
      for (const id of Object.keys(picks)) delete picks[id];
    } catch (err) {
      console.error(err);
      error = '카테고리 연결을 저장하지 못했어요. 다시 시도해 주세요.';
    }
    saving = false;
    sheet.refresh();
  }
}

function resolveSection(title, caption, cards, archived) {
  return h('section', { class: 'm-resolve' },
    h('div', { class: 'm-resolve__section' },
      h('div', null, h('h3', { class: 'm-resolve__title' }, title), h('p', { class: 'm-resolve__caption' }, caption)),
      archived ? h('span', { class: 'm-resolve__badge' }, glyph('archive', 14), '보관됨') : null),
    cards);
}

/**
 * 새 카테고리 (iOS's NewLifeAreaSheet): 아이콘 and 이름, 취소 and 만들기. `create(name, icon)` resolves true once made.
 * `color` tints the tile: 카테고리 정리 passes none, as on iOS, and an editor the first free preset.
 */
function openNewArea(create, color = null) {
  const draft = { name: '', icon: null };
  let saving = false;
  openSheet({ title: '새 카테고리', full: true, render(body, close, api) {
    body.classList.add('m-body');
    const ready = () => !saving && Boolean(draft.name.trim());
    const make = button('만들기', async () => {
      if (!ready()) return;
      saving = true;
      make.disabled = true;
      if (await create(draft.name.trim(), draft.icon)) close();
      saving = false;
      make.disabled = !ready();
    }, { kind: 'plain', small: true, disabled: !ready() });
    inlineBar(api, barButton('취소', () => close()), make);
    const name = textInput({ value: draft.name, max: 40, placeholder: '예: 연구, 창작, 여행', onInput: (v) => { draft.name = v; make.disabled = !ready(); } });
    name.setAttribute('aria-label', '이름');
    body.append(section('카테고리 정보', h('div', { class: 'row m-info' }, iconField(draft.icon ?? 'circle', color, (icon) => { draft.icon = icon; redraw(api, '.m-icon-field'); }), name)),
      h('p', { class: 'm-footnote' }, '아이콘을 누르면 고를 수 있어요.'));
  } });
}

/**
 * 새 카테고리 만들기 in a project's or a routine's editor (iOS's NewLifeAreaSheet, which ProjectEditorView and
 * RoutineEditorView open over the first free preset): it makes the 카테고리 and `pick(key)` picks it.
 */
export function openNewAreaFor(pick) {
  openNewArea(async (name, icon) => {
    const key = await makeArea(name, icon);
    if (key) pick(key);
    else toast('새 카테고리를 만들지 못했어요. 이름을 확인해 주세요.');
    return Boolean(key);
  }, L.nextColor(store.data));
}

/** Makes a 카테고리 in the first free preset, with `icon` or none; its key, or null when it could not be saved. */
async function makeArea(name, icon) {
  const doc = L.newCategory(store.data, { name, color: L.nextColor(store.data), icon }, nowIso());
  try {
    await store.write({ put: { categories: [doc] } }, { undo: '카테고리 추가', log: { kind: 'baseline', summary: said(doc.name, '카테고리', '추가') } });
    return doc.key;
  } catch (err) {
    console.error(err);
    return null;
  }
}
