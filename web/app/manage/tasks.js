// 관리 › 할 일 (WI-01..03): the tasks with no project, a task's detail that changes each field in place, a new task,
// and deleting one (tasks are deleted, never archived).

import { TASK_STATUSES } from '../../core/model.js';
import { duration } from '../../core/time.js';
import { store } from '../store.js';
import { ask, button, emptyState, field, h, josa, openSheet, row, section, segmented, textInput, toast } from '../ui.js';
import { openCategoryEditor } from './categories.js';
import {
  categoryPicker, dock, errorBox, foldRow, group, lines, liveSheet, lockedCategory, nowIso, projectPicker, said, save,
  select, textArea, today, toggle,
} from './common.js';
import * as L from './logic.js';
import { dueField } from './projects.js';

const STATUS_OPTIONS = L.TASK_ORDER.map((s) => [s, TASK_STATUSES[s]]);
const ESTIMATES = Array.from({ length: 16 }, (_, i) => (i + 1) * 15);

/** 예상 시간: 없음 and every quarter hour to 4시간; a stored length off that list is kept where it falls. */
function estimateSelect(value, onChange) {
  const values = value != null && !ESTIMATES.includes(value) ? [...ESTIMATES, value].sort((a, b) => a - b) : ESTIMATES;
  return select([[null, '없음'], ...values.map((m) => [String(m), duration(m)])], value == null ? null : String(value),
    (v) => onChange(v == null ? null : Number(v)), '예상 시간');
}

export async function setTaskStatus(task, status) {
  const next = L.withStatus(task, status, nowIso());
  if (!next) return;
  await save({ put: { tasks: [next] } }, {
    label: '할 일 상태',
    summary: status === 'done' ? said(task.title, '할 일', '완료') : `‘${task.title}’ 할 일을 ${TASK_STATUSES[status]}${josa(TASK_STATUSES[status], '으로/로')} 변경`,
  });
}

export function openTasks() {
  let showsDone = false;
  liveSheet({
    title: '할 일',
    render(body, close, api) {
      const data = store.data;
      const { open, done } = L.taskList(data);
      if (!open.length && !done.length) {
        body.append(emptyState('할 일 없음', button('할 일 추가', () => openTaskEditor(), { kind: 'primary' })));
        return;
      }
      const t = today();
      body.append(section(null, open.length ? open.map((task) => taskRow(data, task, t)) : h('p', { class: 'm-quiet' }, '남은 할 일 없음')));
      if (done.length) {
        body.append(section(null, foldRow(`완료한 할 일 ${done.length}개`, showsDone, () => { showsDone = !showsDone; api.refresh(); }),
          showsDone ? done.map((task) => taskRow(data, task, t)) : null));
      }
      body.append(dock(button('할 일 추가', () => openTaskEditor(), { kind: 'primary', wide: true })));
    },
  });
}

function taskRow(data, task, t) {
  const done = task.status === 'done';
  return row({
    title: task.title, color: L.categoryLook(data, task.category).color, muted: done,
    trailing: task.status === 'doing' || task.status === 'hold' ? TASK_STATUSES[task.status] : null,
    detail: lines(done && task.doneAt ? L.doneText(task.doneAt, t) : task.due ? `${L.dueText(task.due, t)}까지` : null),
    onClick: () => openTask(task.id),
  });
}

/** One task. Every field changes in place and is saved at once; 이름과 메모 open a small editor. */
export function openTask(id) {
  liveSheet({
    title: store.find('tasks', id)?.title ?? '할 일',
    render(body, close, api) {
      const data = store.data;
      const task = data.tasks.find((x) => x.id === id);
      if (!task) {
        body.append(emptyState('할 일을 찾을 수 없어요.'));
        return;
      }
      api.setTitle(task.title);
      const write = (next, summary) => next && save({ put: { tasks: [next] } }, { label: '할 일 편집', summary });
      const changed = said(task.title, '할 일', '수정');
      const t = today();
      body.append(h('div', { class: 'form' },
        group('상태', segmented({ options: STATUS_OPTIONS, value: task.status, label: '상태', onChange: (s) => setTaskStatus(task, s) })),
        projectPicker(data, task.project, (key) => write(L.movedTask(store.data, task, key), key
          ? `‘${task.title}’ 할 일을 ‘${data.projects.find((p) => p.key === key)?.title}’ 프로젝트로 이동` : `‘${task.title}’ 할 일을 프로젝트에서 제외`)),
        task.project ? lockedCategory(data, L.taskCategory(data, task))
          : categoryPicker(data, task.category, (key) => key && key !== task.category && write({ ...task, category: key }, changed),
            { onNew: () => openCategoryEditor(null, (key) => write({ ...store.find('tasks', id), category: key }, changed)) }),
        dueField(task.due, (date) => write({ ...task, due: date ? L.dueOn(task, date) : null }, changed)),
        field('예상 시간', estimateSelect(task.estimate, (m) => write({ ...task, estimate: m }, changed))),
        toggle('핵심 할 일', task.critical, (on) => write({ ...task, critical: on }, changed)),
        task.status === 'done' && task.doneAt ? group('끝낸 때', h('span', { class: 'm-value' }, L.momentText(task.doneAt, t))) : null));
      body.append(section(null, row({ title: '메모', detail: task.notes || null, trailing: task.notes ? null : '없음', onClick: () => openTaskText(task) })));
      body.append(h('div', { class: 'actions' },
        button('이름과 메모 고치기', () => openTaskText(task), { kind: 'quiet', wide: true }),
        button('할 일 삭제', async () => {
          const ok = await ask({ title: `‘${task.title}’ 할 일을 삭제할까요?`, text: '선택한 할 일을 바로 지워요.', confirm: '삭제', danger: true });
          if (ok && await save(L.deleteTaskPatch(store.data, id), { label: '할 일 삭제', summary: said(task.title, '할 일', '삭제'), undoToast: true })) close();
        }, { kind: 'danger', wide: true })));
    },
  });
}

/** 이름과 메모 in a small sheet. */
function openTaskText(task) {
  const draft = { title: task.title, notes: task.notes };
  openSheet({
    title: '이름과 메모',
    render(body, close) {
      body.classList.add('m-body');
      const error = errorBox();
      body.append(h('div', { class: 'form' },
        field('이름', textInput({ value: draft.title, max: 100, onInput: (v) => { draft.title = v; } })),
        field('메모', textArea({ value: draft.notes, onInput: (v) => { draft.notes = v; } })),
        error,
        h('div', { class: 'actions' }, button('저장', async () => {
          const now = store.find('tasks', task.id);
          if (!now) return close();
          const next = { ...now, title: draft.title.trim(), notes: draft.notes };
          const problem = L.taskProblem(store.data, next);
          if (problem) return error.show(problem);
          if (next.title === now.title && next.notes === now.notes) return close();
          if (await save({ put: { tasks: [next] } }, { label: '할 일 편집', summary: said(next.title, '할 일', '수정') })) close();
        }, { kind: 'primary', wide: true }))));
    },
  });
}

/** A new task: in `project` when given, otherwise in the first category until another is picked. */
export function openTaskEditor({ project = null, onBack = null } = {}) {
  const draft = { title: '', project, category: project ? null : L.topCategories(store.data)[0]?.key ?? null, due: null, estimate: null };
  liveSheet({
    title: '할 일 추가',
    onBack,
    render(body, close, api) {
      const data = store.data;
      const error = errorBox();
      const submit = async () => {
        const task = L.newTask(store.data, { ...draft, title: draft.title.trim() }, nowIso());
        const problem = L.taskProblem(store.data, task);
        if (problem) return error.show(problem);
        if (await save({ put: { tasks: [task] } }, { label: '할 일 추가', summary: said(task.title, '할 일', '추가') })) {
          close();
          toast(`‘${task.title}’ 할 일을 추가했어요.`);
        }
      };
      body.append(h('div', { class: 'form' },
        onBack ? h('p', { class: 'direct-intro' }, '한 번 하면 끝나는 일') : null,
        field(onBack ? '할 일' : '제목', textInput({ value: draft.title, max: 100, placeholder: onBack ? '예: 지원서 제출' : '예: 보고서 초안', onInput: (v) => { draft.title = v; } })),
        projectPicker(data, draft.project, (key) => {
          draft.project = key;
          if (!key && !draft.category) draft.category = L.topCategories(store.data)[0]?.key ?? null;
          api.refresh();
        }, { cards: Boolean(onBack) }),
        draft.project ? lockedCategory(data, data.projects.find((p) => p.key === draft.project)?.category ?? null)
          : categoryPicker(data, draft.category, (key) => { draft.category = key; api.refresh(); },
            { cards: Boolean(onBack), onNew: () => openCategoryEditor(null, (key) => { draft.category = key; api.refresh(); }) }),
        dueField(draft.due, (due) => { draft.due = due; api.refresh(); }),
        field('예상 시간', estimateSelect(draft.estimate, (m) => { draft.estimate = m; })),
        error),
        dock(button(onBack ? '추가' : '저장', submit, { kind: 'primary', wide: true })));
    },
  });
}
