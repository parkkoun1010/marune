// 관리 › 프로젝트 (PJ-01..04) as iOS draws it: the list by deadline with 보류 and 완료 apart, a project's detail whose
// rows change in place, the editor, the order, and the 보관함.

import { PROJECT_LEVELS, PROJECT_STATUSES, TASK_STATUSES } from '../../core/model.js';
import { openItem } from '../shell.js';
import { store } from '../store.js';
import { ask, button, dateInput, field, h, josa, openMenu, section, segmented, svg, textInput } from '../ui.js';
import { openNewAreaFor, openNewCategory } from './categories.js';
import {
  addedView, categoryPicker, deadlineRows, dock, errorBox, foldRow, glyph, inputRow, liveSheet, menuRow, notesSection, nowIso, nowStamp,
  openNotesSheet, renamable, reorderRows, requiredCategory, said, save, swipeAction, textArea, tile, toggle, toolButton, today, unavailable,
} from './common.js';
import * as L from './logic.js';
import { openLifeEditor } from './life.js';
import { openRoutineEditor } from './routines.js';
import { deleteTask, openTask, openTaskForm, setTaskStatus } from './tasks.js';

export function openProjects({ onClose, onAddSaved } = {}) {
  const open = { hold: false, done: false };
  const reorder = toolButton('reorder', '프로젝트 순서 변경', openProjectReorder);
  return liveSheet({
    title: '프로젝트',
    onClose,
    onAdd: () => openProjectEditor(null, { onSaved: onAddSaved }),
    addLabel: '프로젝트 추가',
    headerActions: [toolButton('archive', '프로젝트 보관함', openProjectArchive, { lead: true }), reorder],
    render(body, close, api) {
      const data = store.data;
      const list = L.projectList(data);
      reorder.disabled = !list.active.length && !list.hold.length && !list.done.length;
      if (reorder.disabled) {
        body.append(unavailable('활성 프로젝트가 없어요', '프로젝트를 추가해 보세요.', 'target'));
        return;
      }
      const t = today();
      body.append(section(null, list.active.length ? list.active.map((p) => projectRow(data, p, t, true))
        : h('p', { class: 'm-quiet' }, '집중이나 유지 프로젝트가 없어요.')));
      for (const s of ['hold', 'done']) {
        if (!list[s].length) continue;
        body.append(section(null, foldRow(`${PROJECT_STATUSES[s]} ${list[s].length}개`, open[s], () => { open[s] = !open[s]; api.refresh(); }),
          open[s] ? list[s].map((p) => projectRow(data, p, t, false)) : null));
      }
    },
  });
}

/** A row of the list (iOS's ProjectRow): title and 분류, the deadline, then 카테고리 · 할 일 n/m · 핵심 할 일 남음. */
function projectRow(data, p, t, counts) {
  const tasks = L.projectTasks(data, p.key);
  const node = h('button', { type: 'button', class: 'row row--tap m-project', onclick: () => openProject(p.key) },
    h('span', { class: 'row__body' },
      h('span', { class: 'm-project__head' }, h('span', { class: 'row__title' }, p.title),
        h('span', { class: 'm-project__level' }, PROJECT_LEVELS[L.projectLevel(p)])),
      p.due ? h('span', { class: 'm-project__due' }, glyph('calendar', 16), L.deadlineLine(p.due, t, counts)) : null,
      h('span', { class: 'm-facts' }, h('span', null, L.categoryLook(data, p.category).name ?? '미지정'),
        h('span', null, glyph('checklist', 14), `할 일 ${tasks.done}/${tasks.total}`),
        tasks.criticalLeft ? h('span', null, glyph('diamond', 12), '핵심 할 일 남음') : null)));
  return swipeAction(node, { label: '보관', icon: 'archive', tone: 'orange', run: () => archiveProject(p) });
}

/** 보관 after iOS's question; `after` runs once it is stored (the detail closes). */
async function archiveProject(p, after = null) {
  const ok = await ask({ title: `‘${p.title}’ 프로젝트를 보관할까요?`, text: '할 일은 삭제되지 않아요. 프로젝트 보관함에서 다시 복원할 수 있어요.', confirm: '보관하기' });
  const now = ok && store.find('projects', p.key);
  if (now && await save({ put: { projects: [{ ...now, archived: true }] } }, { label: '프로젝트 보관', summary: said(p.title, '프로젝트', '보관') })) after?.();
}

/** One project (iOS's ProjectDetailView): its summary rows and 메모 change in place, the title renames it. */
export function openProject(key) {
  let calendarOpen = false;
  const more = toolButton('more', '프로젝트 작업', () => {
    const p = store.find('projects', key);
    if (!p) return;
    openMenu(more, [
      { label: '프로젝트 편집', icon: svg('pencil', 18), run: () => openProjectEditor(p) },
      { label: '할 일 순서 변경', icon: glyph('reorder', 18), disabled: L.projectTasks(store.data, key).total < 2, run: () => openTaskReorder(key) },
      ...(p.archived ? [] : ['-', { label: '프로젝트 보관', icon: glyph('archive', 18), run: () => archiveProject(p, () => sheet.close()) }]),
    ], '프로젝트 작업');
  });
  const sheet = liveSheet({
    title: store.find('projects', key)?.title ?? '프로젝트',
    headerActions: [toolButton('plus', '할 일 추가', () => openTaskForm({ project: key })), more],
    render(body, close, api) {
      const data = store.data;
      const p = data.projects.find((x) => x.key === key);
      if (!p) {
        body.append(unavailable('프로젝트를 찾을 수 없어요.'));
        return;
      }
      const t = today();
      const change = (next, summary) => save(L.saveProjectPatch(store.data, next), { label: '프로젝트 편집', summary });
      const edited = said(p.title, '프로젝트', '수정');
      renamable(api, p.title, (name) => change({ ...p, title: name }, edited));

      const look = L.categoryLook(data, p.category);
      const sub = L.subMenu(data, p.category);
      const level = L.projectLevel(p);
      const dueSaid = (due) => (due ? `‘${p.title}’ 프로젝트의 마감을 ${L.dateText(due, t)}${josa(L.dateText(due, t), '으로/로')} 지정` : `‘${p.title}’ 프로젝트의 마감 해제`);
      const shut = async (next, due) => { if (await change(next, dueSaid(due))) { calendarOpen = false; api.refresh(); } };
      body.append(section(null,
        menuRow('카테고리', [look.key ? tile(look.color, 20, look.icon) : null, look.name ?? '미지정'], () => L.topCategories(store.data).map((c) => ({
          label: c.name, icon: tile(c.color, 20, c.icon ?? 'circle'), checked: c.key === look.key,
          run: () => c.key !== look.key && change({ ...p, category: c.key }, edited),
        })), { text: look.name ?? '미지정' }),
        sub.shown ? menuRow('세부 카테고리', sub.value, () => [
          { label: '없음', checked: sub.current == null, run: () => sub.current != null && change({ ...p, category: sub.top }, edited) },
          ...sub.choices.map(([k, name]) => ({ label: name, checked: k === sub.current, run: () => k !== sub.current && change({ ...p, category: k }, edited) })),
        ]) : null,
        menuRow('분류', PROJECT_LEVELS[level], () => Object.entries(PROJECT_LEVELS).map(([lv, word]) => ({
          label: word, checked: lv === level,
          run: () => { const next = L.withLevel(p, lv); if (next) change(next, `‘${p.title}’ 프로젝트를 ${word}${josa(word, '으로/로')} 변경`); },
        }))),
        deadlineRows({
          text: p.due ? L.dateText(p.due, t) : '없음', value: p.due, open: calendarOpen,
          onToggle: () => { calendarOpen = !calendarOpen; api.refresh(); },
          onPick: (day) => day !== p.due && change({ ...p, due: day }, dueSaid(day)),
          onToday: () => shut({ ...p, due: t }, t),
          onClear: () => shut({ ...p, due: null }, null),
        })));
      body.append(notesSection(p.notes, () => openNotesSheet(p.notes, async (text) => {
        const now = store.find('projects', key);
        return !now || text === (now.notes ?? '') || change({ ...now, notes: text }, edited);
      })));

      const tasks = L.projectTasks(data, key);
      const events = L.projectEvents(data, key);
      body.append(section('할 일', tasks.list.length || events.length
        ? [...tasks.list.map((task) => stepRow(task, t)), ...events.map((e) => eventRow(e, t))]
        : h('p', { class: 'm-quiet' }, '아직 할 일이 없어요.')));
      const routines = data.routines.filter((r) => r.project === key && !r.archived).sort(L.kept);
      if (routines.length) body.append(section('루틴', routines.map((r) => linkedRow(r.title, L.routineLine(r), () => openRoutineEditor(r)))));
      const life = data.life.filter((f) => f.project === key);
      if (life.length) {
        body.append(section('보호 일정', life.map((f) => {
          const x = L.lifeText(f);
          return linkedRow(f.title, `${x.days} ${x.time}`, () => openLifeEditor(f));
        })));
      }
      // 프로젝트 삭제 stays on the web (W28): iOS deletes only from the 보관함.
      body.append(h('div', { class: 'actions' }, button('프로젝트 삭제', async () => {
        if (await deleteProject(p, L.projectTasks(store.data, key).total ? `할 일 ${L.projectTasks(store.data, key).total}개도 함께 지워요.` : null)) close();
      }, { kind: 'danger', wide: true })));
    },
  });
}

/** A project's 할 일 (iOS's ProjectStepRow): its 상태 menu, the row that opens it, the pencil, and 삭제 by sliding. */
function stepRow(task, t) {
  const stage = h('button', { type: 'button', class: `m-stage m-stage--${task.status}`, 'aria-haspopup': 'menu',
    'aria-label': `${task.title} 상태, ${TASK_STATUSES[task.status]}` }, glyph(task.status, 24));
  stage.addEventListener('click', () => openMenu(stage, L.TASK_ORDER.map((s) => ({
    label: TASK_STATUSES[s], checked: s === task.status, run: () => setTaskStatus(task, s),
  })), `${task.title} 상태`));
  const node = h('div', { class: 'row m-step' }, stage,
    h('button', { type: 'button', class: 'm-step__open', 'aria-label': `${task.title} 할 일 상세`, onclick: () => openTask(task.id) },
      h('span', { class: 'row__body' },
        h('span', { class: 'm-step__head' }, h('span', { class: 'row__title' }, task.title),
          task.critical ? h('span', { class: 'm-step__key', role: 'img', 'aria-label': '핵심 할 일' }, glyph('diamond', 13)) : null),
        h('span', { class: 'm-facts' }, L.stepLine(task, t).map((word) => h('span', null, word))))),
    h('button', { type: 'button', class: 'icon-btn icon-btn--plain', 'aria-label': `${task.title} 할 일 편집`, onclick: () => openTaskForm({ task }) },
      svg('pencil', 18)));
  return swipeAction(node, { label: '삭제', icon: 'trash', tone: 'danger', run: () => deleteTask(task) });
}

/** An 일정 made in the project (+ › 일정), after its 할 일: 일정 and its time; it opens the 일정. */
function eventRow(e, t) {
  return h('button', { type: 'button', class: 'row row--tap m-step', onclick: () => openItem('event', e.id) },
    h('span', { class: 'm-stage' }, glyph('calendar', 22)),
    h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, e.title),
      h('span', { class: 'm-facts' }, h('span', null, '일정'), h('span', null, L.eventTimeText(e, t)))));
}

/** A routine or a 보호 일정 item of the project: its name and one line, opening its editor. */
function linkedRow(title, detail, onClick) {
  return h('button', { type: 'button', class: 'row row--tap', onclick: onClick },
    h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, title), h('span', { class: 'row__detail' }, detail)),
    h('span', { class: 'row__trailing' }, glyph('chevronRight', 14)));
}

/**
 * 프로젝트 추가 and 프로젝트 편집 (iOS's ProjectEditorView): 기본 정보, 분류, and 마감, with 저장 off until it has a title
 * and a 카테고리. A new project starts at 유지 with no 카테고리. With `onBack` it is + › 프로젝트 instead.
 */
export function openProjectEditor(p = null, { onBack = null, onSaved = null } = {}) {
  if (onBack) return openProjectAdd(onBack);
  const draft = { title: p?.title ?? '', notes: p?.notes ?? '', category: p?.category ?? null, level: p ? L.projectLevel(p) : 'maintain',
    usesDue: Boolean(p?.due), due: p?.due ?? today() };
  const ready = () => Boolean(draft.title.trim() && draft.category);
  return liveSheet({
    title: p ? '프로젝트 편집' : '프로젝트 추가',
    closeLabel: '취소',
    render(body, close, api) {
      const data = store.data;
      const error = errorBox();
      const pick = (key) => { draft.category = key; api.refresh(); };
      const submit = async () => {
        const base = p ? store.find('projects', p.key) ?? p : L.newProject(store.data, {}, nowIso());
        const doc = { ...base, title: draft.title.trim(), notes: draft.notes, category: draft.category, due: draft.usesDue ? draft.due : null };
        const next = L.withLevel(doc, draft.level) ?? doc;
        const problem = L.projectProblem(store.data, next);
        if (problem) return error.show(problem);
        if (await save(L.saveProjectPatch(store.data, next), { label: p ? '프로젝트 편집' : '프로젝트 추가', summary: said(next.title, '프로젝트', p ? '수정' : '추가') })) {
          close();
          if (!p) onSaved?.();
        }
      };
      const saveButton = button('저장', submit, { kind: 'primary', wide: true, disabled: !ready() });
      const sub = L.subMenu(data, draft.category);
      body.append(
        section('기본 정보',
          inputRow(textInput({ value: draft.title, max: 100, placeholder: '프로젝트 제목', onInput: (v) => { draft.title = v; saveButton.disabled = !ready(); } }), '프로젝트 제목'),
          inputRow(textArea({ value: draft.notes, placeholder: '메모', onInput: (v) => { draft.notes = v; } }), '메모')),
        section('분류',
          requiredCategory(data, draft.category, pick, () => openNewAreaFor(pick)),
          sub.shown ? menuRow('세부 카테고리', sub.value, () => [
            { label: '없음', checked: sub.current == null, run: () => pick(sub.top) },
            ...sub.choices.map(([k, name]) => ({ label: name, checked: k === sub.current, run: () => pick(k) })),
          ]) : null,
          h('div', { class: 'row m-levels' }, segmented({ options: Object.entries(PROJECT_LEVELS), value: draft.level, label: '프로젝트 분류',
            onChange: (lv) => { draft.level = lv; } }))),
        section('마감',
          h('div', { class: 'row m-switch-row' }, toggle('마감 사용', draft.usesDue, (on) => { draft.usesDue = on; api.refresh(); })),
          draft.usesDue ? field('마감일', dateInput({ value: draft.due, onChange: (v) => { if (v) draft.due = v; } })) : null),
        error,
        dock(saveButton));
    },
  });
}

/**
 * + › 프로젝트 (iOS's DirectAddFlowView): 프로젝트, 카테고리, and its 세부 카테고리, with 새 카테고리 만들기 after the cards
 * (A63) and no 마감 or 메모 (A53). 추가 waits for a title and a 카테고리; it ends on 프로젝트를 추가했어요 (A62).
 */
function openProjectAdd(onBack) {
  const draft = L.newProject(store.data, {}, nowIso());
  let saving = false;
  let added = false;
  liveSheet({
    title: '프로젝트 추가',
    onBack,
    render(body, close, api) {
      if (added) {
        api.setTitle('');
        addedView(body, { message: '프로젝트를 추가했어요', later: () => close(), another: () => { close({ immediate: true }); onBack(); } });
        return;
      }
      const data = store.data;
      const error = errorBox();
      const ready = () => Boolean(draft.title.trim() && draft.category);
      const hint = h('p', { class: 'note' }, '필수 내용을 입력하고 카테고리를 선택해 주세요.');
      const add = button(saving ? '추가하는 중…' : '추가', submit, { kind: 'primary', wide: true });
      const sync = () => { hint.hidden = ready(); add.disabled = saving || !ready(); };
      async function submit() {
        if (saving || !ready()) return;
        const doc = { ...draft, title: draft.title.trim(), order: L.nextOrder(store.data.projects) };
        const problem = L.projectProblem(store.data, doc);
        if (problem) return error.show(problem);
        saving = true;
        api.refresh();
        added = await save(L.saveProjectPatch(store.data, doc), { label: '프로젝트 추가', summary: said(doc.title, '프로젝트', '추가') });
        saving = false;
        api.refresh();
      }
      body.append(h('div', { class: 'form' },
        h('p', { class: 'direct-intro' }, '끝이 있는 큰 일을 적어요.'),
        field('프로젝트', textInput({ value: draft.title, max: 100, placeholder: '예: 취업 포트폴리오 완성하기', onInput: (v) => { draft.title = v; sync(); } })),
        categoryPicker(data, draft.category, (key) => { draft.category = key; api.refresh(); },
          { cards: true, onNew: () => openNewCategory((key) => { draft.category = key; api.refresh(); }) }),
        error, hint, h('div', { class: 'actions' }, add)));
      sync();
    },
  });
}

/** 프로젝트 순서: 집중 and 유지, each shown when it has one, moved with ↑ and ↓. */
function openProjectReorder() {
  liveSheet({
    title: '프로젝트 순서',
    closeLabel: '완료',
    render(body) {
      for (const s of ['focus', 'maintain']) {
        const list = store.data.projects.filter((p) => !p.archived && p.status === s).sort(L.kept);
        if (list.length) body.append(section(PROJECT_STATUSES[s], reorderRows('projects', list, { name: (p) => p.title, summary: '프로젝트 순서 변경' })));
      }
    },
  });
}

function openTaskReorder(key) {
  liveSheet({
    title: '할 일 순서',
    closeLabel: '완료',
    render(body) {
      body.append(section(null, reorderRows('tasks', L.projectTasks(store.data, key).list, { name: (t) => t.title, summary: '할 일 순서 변경' })));
    },
  });
}

/** 영구 삭제 after asking `text`, as deleteProjectPatch says: true once the project is gone. */
async function deleteProject(p, text) {
  const ok = await ask({ title: `‘${p.title}’ 프로젝트를 영구 삭제할까요?`, text, confirm: '영구 삭제', danger: true });
  return ok && save(L.deleteProjectPatch(store.data, p.key, nowStamp()), { label: '프로젝트 삭제', summary: said(p.title, '프로젝트', '삭제'), undoToast: true });
}

/** 복원 to the end of its group, or iOS's alert when its 카테고리 is archived. */
async function restoreProject(p) {
  const refusal = L.restoreProjectRefusal(store.data, p);
  if (refusal) {
    await ask({ title: '문제가 생겼어요', text: refusal, confirm: '확인', cancel: null });
    return;
  }
  await save({ put: { projects: [L.restoredProject(store.data, p)] } }, { label: '프로젝트 복원', summary: said(p.title, '프로젝트', '복원') });
}

function openProjectArchive() {
  liveSheet({
    title: '프로젝트 보관함',
    render(body) {
      const data = store.data;
      const list = data.projects.filter((p) => p.archived).sort(L.kept);
      if (!list.length) {
        body.append(unavailable('보관된 프로젝트가 없어요', null, 'archive'));
        return;
      }
      body.append(section(null, list.map((p) => h('div', { class: 'row m-archived' },
        h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, p.title), h('span', { class: 'row__detail' }, L.archiveLine(data, p)),
          h('span', { class: 'm-archived__actions' },
            h('button', { type: 'button', class: 'btn btn--quiet btn--small', onclick: () => restoreProject(p) }, glyph('restore', 16), '복원'),
            h('button', { type: 'button', class: 'btn btn--plain btn--small m-archived__delete', onclick: () => deleteProject(p,
              `프로젝트와 할 일 ${L.projectTasks(store.data, p.key).total}개가 함께 삭제돼요.`) }, glyph('trash', 16), '영구 삭제')))))));
    },
  });
}
