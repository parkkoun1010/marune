// 관리 › 프로젝트 (PJ-01..04): the list by deadline with 보류 and 완료 apart, a project's detail with its tasks and
// what belongs to it, the editor, the order, and the 보관함.

import { PROJECT_STATUSES } from '../../core/model.js';
import { store } from '../store.js';
import { ask, button, dateInput, emptyState, field, h, josa, row, section, segmented, svg, textInput, toast } from '../ui.js';
import { openCategoryEditor } from './categories.js';
import {
  archivedCard, availabilityField, categoryPicker, dock, endLinks, errorBox, foldRow, group, lines, liveSheet, nowIso,
  reorderRows, said, save, textArea, tile, today,
} from './common.js';
import * as L from './logic.js';
import { openLifeEditor } from './life.js';
import { openRoutineEditor } from './routines.js';
import { openTask, openTaskEditor, setTaskStatus } from './tasks.js';

const STATUS_OPTIONS = L.PROJECT_ORDER.map((s) => [s, PROJECT_STATUSES[s]]);
const AVAILABILITY_WORDS = Object.fromEntries(L.AVAILABILITY);

export function openProjects({ onClose, onAddSaved } = {}) {
  const addProject = () => openProjectEditor(null, { onSaved: onAddSaved });
  const open = { hold: false, done: false };
  return liveSheet({
    title: '프로젝트',
    onClose,
    render(body, close, api) {
      const data = store.data;
      const list = L.projectList(data);
      const archive = data.projects.some((p) => p.archived) ? button('보관함', openProjectArchive, { kind: 'plain' }) : null;
      if (!list.active.length && !list.hold.length && !list.done.length) {
        body.append(emptyState('프로젝트 없음', button('프로젝트 추가', addProject, { coachTarget: true, kind: 'primary' })), endLinks(archive));
        return;
      }
      const t = today();
      body.append(section(null, list.active.length ? list.active.map((p) => projectRow(data, p, t)) : h('p', { class: 'm-quiet' }, '진행 중인 프로젝트 없음')));
      for (const s of ['hold', 'done']) {
        if (!list[s].length) continue;
        body.append(section(null, foldRow(`${PROJECT_STATUSES[s]} ${list[s].length}개`, open[s], () => { open[s] = !open[s]; api.refresh(); }),
          open[s] ? list[s].map((p) => projectRow(data, p, t)) : null));
      }
      body.append(
        endLinks(list.active.length > 1 ? button('순서 바꾸기', openProjectReorder, { kind: 'plain' }) : null, archive),
        dock(button('프로젝트 추가', addProject, { coachTarget: true, kind: 'primary', wide: true })));
    },
  });
}

function projectRow(data, p, t) {
  const tasks = L.projectTasks(data, p.key);
  const due = p.due ? L.deadlineText(p.due, t, p.status === 'focus' || p.status === 'maintain') : null;
  return row({
    title: p.title, trailing: PROJECT_STATUSES[p.status], color: L.categoryLook(data, p.category).color,
    detail: lines(
      due && h('span', { class: 'm-due' }, h('span', null, due.date), due.left ? h('span', null, due.left) : null),
      tasks.total ? h('span', { class: 'm-due' }, h('span', null, `할 일 ${tasks.done}/${tasks.total}`), tasks.criticalLeft ? h('span', { class: 'm-key' }, '핵심 할 일 남음') : null) : null),
    onClick: () => openProject(p.key),
  });
}

/** One project: 상태 and 마감 change in place; the rest through 편집. */
export function openProject(key) {
  liveSheet({
    title: store.find('projects', key)?.title ?? '프로젝트',
    render(body, close, api) {
      const data = store.data;
      const p = data.projects.find((x) => x.key === key);
      if (!p) {
        body.append(emptyState('프로젝트를 찾을 수 없어요.'));
        return;
      }
      api.setTitle(p.title);
      const t = today();
      const change = (next, summary) => save(L.saveProjectPatch(store.data, next), { label: '프로젝트 편집', summary });
      const look = L.categoryLook(data, p.category);
      const sub = p.category !== look.key ? data.categories.find((c) => c.key === p.category) : null;
      const tasks = L.projectTasks(data, key);
      const routines = data.routines.filter((r) => r.project === key && !r.archived).sort(L.kept);
      const life = data.life.filter((f) => f.project === key);

      body.append(h('div', { class: 'form' },
        group('상태', segmented({
          options: STATUS_OPTIONS, value: p.status, label: '상태',
          onChange: (status) => status !== p.status && change({ ...p, status }, `‘${p.title}’ 프로젝트를 ${PROJECT_STATUSES[status]}${josa(PROJECT_STATUSES[status], '으로/로')} 변경`),
        })),
        dueField(p.due, (due) => change({ ...p, due }, due ? `‘${p.title}’ 프로젝트의 마감을 ${L.dateText(due, t)}${josa(L.dateText(due, t), '으로/로')} 지정` : `‘${p.title}’ 프로젝트의 마감 해제`))));
      body.append(section(null,
        row({ title: '카테고리', trailing: h('span', { class: 'm-value' }, tile(look.color, 16), look.name ?? '없음', sub ? ` › ${sub.name}` : ''), onClick: () => openProjectEditor(p) }),
        row({ title: '할 수 있는 시간', trailing: AVAILABILITY_WORDS[p.availability.kind], onClick: () => openProjectEditor(p) }),
        row({ title: '메모', detail: p.notes || null, trailing: p.notes ? null : '없음', onClick: () => openProjectEditor(p) })));

      body.append(section('할 일', tasks.list.length ? tasks.list.map((task) => taskRow(task, t)) : h('p', { class: 'm-quiet' }, '등록된 할 일 없음')));
      if (routines.length) {
        body.append(section('루틴', routines.map((r) => row({
          title: r.title, detail: L.routineAmount(r).length, trailing: L.routineAmount(r).weekly, onClick: () => openRoutineEditor(r),
        }))));
      }
      if (life.length) {
        body.append(section('보호 일정', life.map((f) => {
          const x = L.lifeText(f, t);
          return row({ title: f.title, detail: `${x.days} ${x.time}`, onClick: () => openLifeEditor(f) });
        })));
      }
      body.append(
        endLinks(button('편집', () => openProjectEditor(p), { kind: 'plain' }),
          tasks.list.length > 1 ? button('할 일 순서 바꾸기', () => openTaskReorder(key), { kind: 'plain' }) : null,
          p.archived ? null : button('프로젝트 보관', async () => {
            if (await save({ put: { projects: [{ ...p, archived: true }] } }, { label: '프로젝트 보관', summary: said(p.title, '프로젝트', '보관'), undoToast: true })) close();
          }, { kind: 'plain' })),
        p.status === 'done' || p.archived ? null : dock(button('할 일 추가', () => openTaskEditor({ project: key }), { kind: 'primary', wide: true })));
    },
  });
}

/** A project's task: the circle marks it done or opens it again; the rest opens its detail. */
function taskRow(task, t) {
  const done = task.status === 'done';
  const state = task.status === 'doing' ? '진행 중' : task.status === 'hold' ? '보류' : done && task.doneAt ? L.doneText(task.doneAt, t) : null;
  return h('div', { class: `row m-task${done ? ' row--muted' : ''}` },
    h('button', { type: 'button', class: `m-check${done ? ' is-done' : ''}`, 'aria-label': done ? `${task.title} 다시 열기` : `${task.title} 완료`, onclick: () => setTaskStatus(task, done ? 'todo' : 'done') },
      done ? svg('check', 22) : null),
    h('button', { type: 'button', class: 'm-task__open', onclick: () => openTask(task.id) },
      h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, task.title), lines(state, task.due ? `${L.dueText(task.due, t)}까지` : null))),
    task.critical ? h('span', { class: 'm-key' }, '핵심') : null);
}

/** 마감: a date, 없애기 when there is one, 오늘로 when there is none. `onChange(date | null)`. */
export function dueField(value, onChange) {
  return h('div', { class: 'field' }, h('span', { class: 'field__label' }, '마감'),
    h('div', { class: 'm-due-edit' },
      dateInput({ value: value ? value.slice(0, 10) : '', onChange: (v) => onChange(v) }),
      value ? button('없애기', () => onChange(null), { kind: 'plain', small: true }) : button('오늘로', () => onChange(today()), { kind: 'plain', small: true })));
}

/** Adds a project with its defaults, or edits all fields of an existing one. */
export function openProjectEditor(p = null, { onBack = null, onSaved = null } = {}) {
  const first = L.topCategories(store.data)[0]?.key ?? null;
  const draft = p ? structuredClone(p) : L.newProject(store.data, { category: first }, nowIso());
  liveSheet({
    title: p ? '프로젝트 편집' : '프로젝트 추가',
    onBack,
    render(body, close, api) {
      const data = store.data;
      const error = errorBox();
      const submit = async () => {
        const problem = L.projectProblem(store.data, draft);
        if (problem) return error.show(problem);
        const doc = p ? draft : { ...draft, order: L.nextOrder(store.data.projects) };
        if (await save(L.saveProjectPatch(store.data, doc), { label: p ? '프로젝트 편집' : '프로젝트 추가', summary: said(doc.title.trim(), '프로젝트', p ? '수정' : '추가') })) {
          close();
          if (!p) onSaved?.();
        }
      };
      body.append(h('div', { class: 'form' },
        onBack ? h('p', { class: 'direct-intro' }, '끝이 있는 큰 일') : null,
        field(onBack ? '프로젝트' : '제목', textInput({ value: draft.title, max: 100, placeholder: onBack ? '예: 취업 포트폴리오 완성하기' : '예: 졸업 프로젝트', onInput: (v) => { draft.title = v; } })),
        categoryPicker(data, draft.category, (key) => { draft.category = key; api.refresh(); },
          { cards: Boolean(onBack), onNew: () => openCategoryEditor(null, (key) => { draft.category = key; api.refresh(); }) }),
        p ? group('상태', segmented({ options: STATUS_OPTIONS, value: draft.status, label: '상태', onChange: (s) => { draft.status = s; } })) : null,
        dueField(draft.due, (due) => { draft.due = due; api.refresh(); }),
        p ? availabilityField(draft.availability, (a) => { draft.availability = a; api.refresh(); }) : null,
        field('메모', textArea({ value: draft.notes, onInput: (v) => { draft.notes = v; } })),
        error),
        dock(button(onBack ? '추가' : '저장', submit, { kind: 'primary', wide: true })));
    },
  });
}

function openProjectReorder() {
  liveSheet({
    title: '순서 바꾸기',
    render(body) {
      for (const s of ['focus', 'maintain']) {
        const list = store.data.projects.filter((p) => !p.archived && p.status === s).sort(L.kept);
        if (list.length > 1) body.append(section(PROJECT_STATUSES[s], reorderRows('projects', list, { name: (p) => p.title, summary: '프로젝트 순서 변경' })));
      }
      body.append(h('p', { class: 'note m-gap' }, '마감이 있는 프로젝트는 마감이 가까운 순서로 보여요.'));
    },
  });
}

function openTaskReorder(key) {
  liveSheet({
    title: '할 일 순서 바꾸기',
    render(body) {
      body.append(section(null, reorderRows('tasks', L.projectTasks(store.data, key).list, { name: (t) => t.title, summary: '할 일 순서 변경' })));
    },
  });
}

function openProjectArchive() {
  liveSheet({
    title: '프로젝트 보관함',
    render(body) {
      const data = store.data;
      const list = data.projects.filter((p) => p.archived).sort(L.kept);
      if (!list.length) {
        body.append(emptyState('보관된 프로젝트 없음'));
        return;
      }
      body.append(...list.map((p) => {
        const look = L.categoryLook(data, p.category);
        const count = L.projectTasks(data, p.key).total;
        return archivedCard({
          title: p.title, lead: tile(look.color), detail: count ? `할 일 ${count}개` : null,
          onRestore: async () => {
            const refusal = L.restoreProjectRefusal(store.data, p);
            if (refusal) return toast(refusal);
            await save({ put: { projects: [{ ...p, archived: false }] } }, { label: '프로젝트 복원', summary: said(p.title, '프로젝트', '복원') });
          },
          onDelete: async () => {
            const ok = await ask({ title: `‘${p.title}’ 프로젝트를 영구 삭제할까요?`, text: count ? `할 일 ${count}개도 함께 지워요.` : null, confirm: '영구 삭제', danger: true });
            if (ok) await save(L.deleteProjectPatch(store.data, p.key), { label: '프로젝트 삭제', summary: said(p.title, '프로젝트', '삭제'), undoToast: true });
          },
        });
      }));
    },
  });
}
