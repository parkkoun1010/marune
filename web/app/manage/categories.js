// 관리 › 카테고리 (LS-01..03): each category with its 세부 카테고리 and the projects, tasks, and routines in it; the
// editors, the order, the 보관함, and deleting with what moves where.

import { PALETTE } from '../../core/model.js';
import { store } from '../store.js';
import { ask, button, emptyState, field, h, openSheet, over, section, textInput, toast } from '../ui.js';
import { categoryIconGroups } from './category-icons.js';
import {
  archivedCard, dock, endLinks, errorBox, kindGlyph, liveSheet, nowIso, reorderRows, said, save, select, tile,
} from './common.js';
import * as L from './logic.js';
import { openProject } from './projects.js';
import { openRoutineEditor } from './routines.js';
import { openTask } from './tasks.js';

const COLOR_NAMES = ['파랑', '주황', '초록', '자주', '청록', '올리브', '보라', '와인'];

export function openCategories({ onClose, onAddSaved } = {}) {
  const addCategory = () => openCategoryEditor(null, onAddSaved);
  return liveSheet({
    title: '카테고리',
    onClose,
    render(body) {
      const data = store.data;
      const tops = L.topCategories(data);
      const archive = L.topCategories(data, true).length || data.categories.some((c) => c.parent && c.archived)
        ? button('보관함', openArchive, { kind: 'plain' }) : null;
      if (!tops.length) {
        body.append(emptyState('카테고리 없음', button('카테고리 추가', addCategory, { coachTarget: true, kind: 'primary' })), endLinks(archive));
        return;
      }
      for (const c of tops) {
        const listing = L.categoryListing(data, c.key);
        const rows = [
          ...listing.items.map((item) => itemRow(item)),
          ...listing.groups.flatMap((g) => [subRow(g.sub), ...g.items.map((item) => itemRow(item, true))]),
        ];
        if (listing.empty) rows.push(h('p', { class: 'm-quiet' }, '표시할 항목 없음'));
        body.append(h('section', { class: 'group' },
          h('button', { type: 'button', class: 'm-head', onclick: () => openCategoryEditor(c), 'aria-label': `${c.name} 편집` },
            tile(c.color, 24, c.icon ?? 'circle'), h('span', { class: 'm-head__name' }, c.name), h('span', { class: 'm-head__edit' }, '편집')),
          h('div', { class: 'group__body' }, rows)));
      }
      body.append(
        endLinks(button('세부 카테고리 추가', () => openSubEditor(null, tops[0].key), { kind: 'plain' }),
          tops.length > 1 || tops.some((c) => L.subCategories(data, c.key).length > 1) ? button('순서 바꾸기', openReorder, { kind: 'plain' }) : null,
          archive),
        dock(button('카테고리 추가', addCategory, { coachTarget: true, kind: 'primary', wide: true })));
    },
  });
}

function itemRow(item, nested = false) {
  const open = () => (item.kind === 'project' ? openProject(item.id)
    : item.kind === 'task' ? openTask(item.id) : openRoutineEditor(store.find('routines', item.id)));
  return h('button', { type: 'button', class: `row row--tap m-item${nested ? ' m-item--nested' : ''}`, onclick: open },
    kindGlyph(item.kind),
    h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, item.title), item.detail ? h('span', { class: 'row__detail' }, item.detail) : null),
    item.badge ? h('span', { class: 'row__trailing' }, item.badge) : null);
}

function subRow(sub) {
  return h('button', { type: 'button', class: 'row row--tap m-item m-sub', onclick: () => openSubEditor(sub) },
    kindGlyph('sub'), h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, sub.name)));
}

// ---- editors

/** Adds or edits a category. `onSaved(key)` runs after adding one. */
export function openCategoryEditor(c = null, onSaved = null) {
  const draft = { name: c?.name ?? '', color: c ? c.color : L.nextColor(store.data), icon: c?.icon ?? 'circle' };
  liveSheet({
    title: c ? '카테고리 편집' : '카테고리 추가',
    render(body, close, api) {
      const data = store.data;
      const error = errorBox();
      const submit = async () => {
        const problem = L.categoryProblem(draft.name, false);
        if (problem) return error.show(problem);
        if (c && c.name === draft.name.trim() && c.color === draft.color && (c.icon ?? 'circle') === draft.icon) return close();
        const doc = c ? { ...c, ...draft, name: draft.name.trim() } : L.newCategory(data, draft, nowIso());
        if (await save({ put: { categories: [doc] } }, { label: c ? '카테고리 편집' : '카테고리 추가', summary: said(doc.name, '카테고리', c ? '수정' : '추가') })) {
          close();
          if (!c) onSaved?.(doc.key);
        }
      };
      const archive = async () => {
        const refusal = L.archiveRefusal(data, c.key);
        if (refusal) return error.show(refusal);
        if (await save({ put: { categories: [{ ...c, archived: true }] } }, { label: '카테고리 보관', summary: said(c.name, '카테고리', '보관'), undoToast: true })) close();
      };
      const iconButton = h('button', { type: 'button', class: 'm-category-icon', 'aria-label': '아이콘 고르기',
        'aria-haspopup': 'dialog', onclick: () => openCategoryIcons(draft, (icon) => {
          draft.icon = icon;
          api.refresh();
          api.body.querySelector('.m-category-icon')?.focus({ preventScroll: true });
        }) }, tile(draft.color, 40, draft.icon));
      body.append(h('div', { class: 'form' },
        h('div', { class: 'm-category-info' }, iconButton,
          field('이름', textInput({ value: draft.name, max: 40, placeholder: '예: 학업, 건강', onInput: (v) => { draft.name = v; } }))),
        h('div', { class: 'field' }, h('span', { class: 'field__label' }, '색'),
          colorPicker(draft.color, L.colorsInUse(data, c?.key), (color) => { draft.color = color; api.refresh(); })),
        error,
        c && !c.archived ? h('div', { class: 'actions' }, button('보관', archive, { kind: 'danger', wide: true })) : null),
        dock(button('저장', submit, { kind: 'primary', wide: true })));
    },
  });
}

function openCategoryIcons({ icon, color }, pick) {
  openSheet({ title: '아이콘 선택', render(body, close) {
    const groups = [['기본', [['circle', '원']]], ...categoryIconGroups];
    for (const [title, choices] of groups) body.append(section(title,
      h('div', { class: 'm-category-icons' }, choices.map(([key, label]) => h('button', {
        type: 'button', class: 'm-category-icon', 'aria-label': label, 'aria-pressed': String(icon === key), title: label,
        onclick: () => { close({ immediate: true }); pick(key); },
      }, tile(color, 36, key))))));
  } });
}

/** The eight presets, a dot under one another category uses, and any color through the system picker. */
function colorPicker(value, used, onChange) {
  const custom = value && !PALETTE.includes(value.toUpperCase());
  return h('div', { class: 'm-colors', role: 'radiogroup', 'aria-label': '색' },
    PALETTE.map((p, i) => h('button', {
      type: 'button', class: 'm-color', role: 'radio', 'aria-checked': String(value?.toUpperCase() === p),
      'aria-label': used.has(p) ? `${COLOR_NAMES[i]}, 다른 카테고리가 쓰는 색` : COLOR_NAMES[i], style: { background: over(p, 0.8) }, onclick: () => onChange(p),
    }, used.has(p) ? h('span', { class: 'm-color__dot' }) : null)),
    h('label', { class: 'm-color m-color--any', role: 'radio', 'aria-checked': String(!!custom), style: custom ? { background: over(value, 0.8) } : null },
      h('input', { type: 'color', value: value ?? PALETTE[0], 'aria-label': '직접 고르기', onchange: (e) => onChange(e.target.value.toUpperCase()) })));
}

/** Adds a 세부 카테고리 under `parent`, or edits one (its name), which can be archived here. */
export function openSubEditor(sub = null, parent = null) {
  const draft = { name: sub?.name ?? '', parent: sub?.parent ?? parent };
  liveSheet({
    title: sub ? '세부 카테고리 편집' : '세부 카테고리 추가',
    render(body, close) {
      const data = store.data;
      const error = errorBox();
      const submit = async () => {
        const problem = L.categoryProblem(draft.name, true);
        if (problem) return error.show(problem);
        if (sub && sub.name === draft.name.trim()) return close();
        const doc = sub ? { ...sub, name: draft.name.trim() } : L.newCategory(data, draft, nowIso());
        if (await save({ put: { categories: [doc] } }, { label: sub ? '세부 카테고리 편집' : '세부 카테고리 추가', summary: said(doc.name, '세부 카테고리', sub ? '수정' : '추가') })) close();
      };
      const archive = async () => {
        const refusal = L.archiveRefusal(data, sub.key);
        if (refusal) return error.show(refusal);
        if (await save({ put: { categories: [{ ...sub, archived: true }] } }, { label: '세부 카테고리 보관', summary: said(sub.name, '세부 카테고리', '보관'), undoToast: true })) close();
      };
      body.append(h('div', { class: 'form' },
        field('이름', textInput({ value: draft.name, max: 40, placeholder: '예: 시험 준비', onInput: (v) => { draft.name = v; } })),
        sub ? null : field('카테고리', select(L.topCategories(data).map((c) => [c.key, c.name]), draft.parent, (key) => { draft.parent = key; }, '카테고리')),
        error,
        sub && !sub.archived ? h('div', { class: 'actions' }, button('보관', archive, { kind: 'danger', wide: true })) : null),
        dock(button('저장', submit, { kind: 'primary', wide: true })));
    },
  });
}

// ---- order, 보관함, delete

function openReorder() {
  liveSheet({
    title: '순서 바꾸기',
    render(body) {
      const data = store.data;
      const tops = L.topCategories(data);
      body.append(section(null, reorderRows('categories', tops, { name: (c) => c.name, lead: (c) => tile(c.color, 20, c.icon ?? 'circle'), summary: '카테고리 순서 변경' })));
      for (const c of tops) {
        const subs = L.subCategories(data, c.key);
        if (subs.length > 1) body.append(section(c.name, reorderRows('categories', subs, { name: (s) => s.name, summary: `${c.name}의 세부 카테고리 순서 변경` })));
      }
    },
  });
}

function openArchive() {
  liveSheet({
    title: '카테고리 보관함',
    render(body) {
      const data = store.data;
      const tops = L.topCategories(data, true);
      const subs = data.categories.filter((c) => c.parent != null && c.archived).sort(L.kept);
      if (!tops.length && !subs.length) {
        body.append(emptyState('보관된 카테고리 없음'));
        return;
      }
      const restore = (c) => async () => {
        const refusal = L.restoreRefusal(store.data, c.key);
        if (refusal) return toast(refusal);
        await save({ put: { categories: [L.restoredCategory(store.data, c)] } }, { label: '카테고리 복원', summary: said(c.name, c.parent ? '세부 카테고리' : '카테고리', '복원') });
      };
      if (tops.length) {
        body.append(section('카테고리', tops.map((c) => archivedCard({
          title: c.name, lead: tile(c.color, 20, c.icon ?? 'circle'), detail: impactText(L.deleteImpact(data, c.key).moving),
          onRestore: restore(c), onDelete: () => openDeleteReview(c),
        }))));
      }
      if (subs.length) {
        body.append(section('세부 카테고리', subs.map((s) => archivedCard({
          title: s.name, detail: data.categories.find((c) => c.key === s.parent)?.name ?? null,
          onRestore: restore(s), onDelete: () => deleteSub(s),
        }))));
      }
    },
  });
}

function impactText(moving) {
  const parts = [['프로젝트', moving.projects], ['루틴', moving.routines], ['할 일', moving.tasks], ['보호 일정', moving.life], ['일정', moving.events], ['메모', moving.memos]]
    .filter(([, list]) => list.length).map(([word, list]) => `${word} ${list.length}개`);
  return parts.length ? parts.join(', ') : null;
}

async function deleteSub(s) {
  const ok = await ask({ title: `‘${s.name}’ 세부 카테고리를 영구 삭제할까요?`, text: '연결된 항목은 그대로 두고 세부 카테고리 지정만 풀어요.', confirm: '영구 삭제', danger: true });
  if (ok) await save(L.deleteSubPatch(store.data, s.key), { label: '세부 카테고리 삭제', summary: said(s.name, '세부 카테고리', '삭제'), undoToast: true });
}

/** 삭제 전 확인: what moves to which kept category, then the delete (LS-02). */
function openDeleteReview(c) {
  let target = null;
  liveSheet({
    title: '삭제 전 확인',
    render(body, close, api) {
      const data = store.data;
      if (!data.categories.some((x) => x.key === c.key)) return close();
      const impact = L.deleteImpact(data, c.key);
      const m = impact.moving;
      body.append(h('p', { class: 'm-lead' }, `‘${c.name}’ 카테고리를 삭제할까요?`));
      if (impact.count) {
        const named = [...m.projects.map((p) => [p.title, '프로젝트']), ...m.routines.map((r) => [r.title, '루틴']), ...m.tasks.map((t) => [t.title, '할 일'])];
        const counts = [['보호 일정', m.life], ['일정', m.events], ['메모', m.memos]].filter(([, list]) => list.length);
        body.append(section('다른 카테고리로 옮길 것',
          named.map(([title, kind]) => h('div', { class: 'row' }, h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, title)), h('span', { class: 'row__trailing' }, kind))),
          counts.map(([word, list]) => h('div', { class: 'row' }, h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, `${word} ${list.length}개`))))));
        body.append(impact.targets.length
          ? field('옮길 카테고리', select([[null, '선택'], ...impact.targets.map((t) => [t.key, t.name])], target, (key) => { target = key; api.refresh(); }, '옮길 카테고리'))
          : h('p', { class: 'warn' }, '항목을 옮길 카테고리를 먼저 추가하세요.'));
      }
      if (impact.subs.length) body.append(h('p', { class: 'note m-gap' }, `세부 카테고리 ${impact.subs.length}개도 함께 지워요.`));
      body.append(h('div', { class: 'actions' }, button(impact.count ? '옮기고 삭제' : '영구 삭제', async () => {
        if (await save(L.deletePatch(store.data, c.key, target), { label: '카테고리 삭제', summary: said(c.name, '카테고리', '삭제'), undoToast: true })) close();
      }, { kind: 'danger', wide: true, disabled: impact.count > 0 && !target })));
    },
  });
}
