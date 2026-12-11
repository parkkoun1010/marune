// 관리 › 할 일 (WI-01..03) as iOS draws it: the tasks with no project, a task's detail whose rows change in place, the
// sheet that adds a project's 할 일 or edits any 할 일, + 할 일, and deleting one (tasks are deleted, never archived).

import { TASK_STATUSES } from '../../core/model.js';
import { dateKey } from '../../core/time.js';
import { now } from '../clock.js';
import { findingTime, openFindTime } from '../plan/request.js';
import { store } from '../store.js';
import { ask, button, dateInput, field, h, josa, openMenu, section, segmented, svg, textInput, timeSelect } from '../ui.js';
import { openNewCategory } from './categories.js';
import {
  addedView, categoryPicker, deadlineRows, dock, durationWheel, errorBox, glyph, inputRow, liveSheet, lockedCategory, lockedRow,
  menuRow, notesSection, nowIso, nowStamp, openNotesSheet, projectPicker, renamable, said, save, textArea, tile, toggle,
  toolButton, today, unavailable,
} from './common.js';
import * as L from './logic.js';

export async function setTaskStatus(task, status) {
  const next = L.withStatus(task, status, nowIso());
  if (!next) return;
  await save({ put: { tasks: [next] } }, {
    label: '할 일 상태',
    summary: status === 'done' ? said(task.title, '할 일', '완료') : `‘${task.title}’ 할 일을 ${TASK_STATUSES[status]}${josa(TASK_STATUSES[status], '으로/로')} 변경`,
  });
}

/** 할 일 삭제 after iOS's question (W55); `after` runs once it is gone. 되돌리기 stays (W56). */
export async function deleteTask(task, after = null) {
  const ok = await ask({ title: `‘${task.title}’ 할 일을 삭제할까요?`, text: '할 일은 보관함 없이 바로 삭제돼요.', confirm: '할 일 삭제', danger: true });
  if (ok && await save(L.deleteTaskPatch(store.data, task.id, nowStamp()), { label: '할 일 삭제', summary: said(task.title, '할 일', '삭제'), undoToast: true })) after?.();
}

/** 관리 › 할 일: the open ones, then 완료한 할 일; the + of its bar is + 할 일 (A2). */
export function openTasks() {
  liveSheet({
    title: '할 일',
    onAdd: () => openTaskEditor(),
    addLabel: '추가',
    render(body) {
      const data = store.data;
      const { open, done } = L.taskList(data);
      if (!open.length && !done.length) {
        body.append(unavailable('할 일이 없어요', '추가 버튼에서 할 일을 만들 수 있어요.', 'checklist'));
        return;
      }
      body.append(section(null, open.length ? open.map((task) => taskRow(data, task)) : h('p', { class: 'm-quiet' }, '남은 할 일이 없어요.')));
      if (done.length) body.append(section('완료한 할 일', done.map((task) => taskRow(data, task))));
    },
  });
}

/** A row of the list: the title, then its 카테고리 (미지정 without one) and its 상태. */
function taskRow(data, task) {
  return h('button', { type: 'button', class: 'row row--tap', onclick: () => openTask(task.id) },
    h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, task.title),
      h('span', { class: 'm-facts' }, L.taskLine(data, task).map((word) => h('span', null, word)))));
}

/** One task (iOS's WorkItemDetailView): every row changes in place and is saved at once; the title renames it. */
export function openTask(id) {
  let calendarOpen = false;
  const more = toolButton('more', '할 일 작업', () => {
    const task = store.find('tasks', id);
    if (!task) return;
    openMenu(more, [
      { label: '할 일 편집', icon: svg('pencil', 18), run: () => openTaskForm({ task }) },
      '-',
      { label: '할 일 삭제', icon: glyph('trash', 18), danger: true, run: () => deleteTask(task, () => sheet.close()) },
    ], '할 일 작업');
  });
  const sheet = liveSheet({
    title: store.find('tasks', id)?.title ?? '할 일',
    headerActions: [more],
    render(body, close, api) {
      const data = store.data;
      const task = data.tasks.find((x) => x.id === id);
      more.hidden = !task;
      if (!task) {
        body.append(unavailable('할 일을 찾을 수 없어요.'));
        return;
      }
      const t = today();
      const write = (next, summary) => next && save({ put: { tasks: [next] } }, { label: '할 일 편집', summary });
      const changed = said(task.title, '할 일', '수정');
      const shut = async (next) => { if (await write(next, changed)) { calendarOpen = false; api.refresh(); } };
      renamable(api, task.title, (name) => write({ ...task, title: name }, changed));

      const project = task.project ? data.projects.find((p) => p.key === task.project) ?? null : null;
      const { offered, current } = L.projectChoices(data, task.project);
      const moveTo = (key) => write(L.movedTask(store.data, task, key), key
        ? `‘${task.title}’ 할 일을 ‘${store.find('projects', key)?.title}’ 프로젝트로 이동` : `‘${task.title}’ 할 일을 프로젝트에서 제외`);
      const rows = [
        menuRow('상태', TASK_STATUSES[task.status], () => L.TASK_ORDER.map((s) => ({
          label: TASK_STATUSES[s], checked: s === task.status, run: () => setTaskStatus(task, s),
        })), { tone: task.status === 'done' ? 'success' : null }),
        offered.length || task.project ? menuRow('프로젝트', project?.title ?? '없음', () => [
          { label: '없음', checked: !task.project, run: () => moveTo(null) },
          ...[...offered, ...(current ? [current] : [])].map((p) => ({ label: L.pickerTitle(p), checked: p.key === task.project, run: () => moveTo(p.key) })),
        ]) : null,
      ];
      // A task of a project follows the project's 카테고리 and 세부 카테고리, shown with the link mark.
      const followed = project ? L.subMenu(data, project.category) : null;
      if (project) {
        const look = L.categoryLook(data, project.category);
        rows.push(lockedRow('카테고리', look.name ?? '미지정', look.key ? tile(look.color, 20, look.icon) : null));
        if (followed.current) rows.push(lockedRow('세부 카테고리', followed.value));
      } else {
        const look = L.categoryLook(data, task.category);
        const sub = L.subMenu(data, task.category);
        rows.push(menuRow('카테고리', [look.key ? tile(look.color, 20, look.icon) : null, look.name ?? '미지정'], () => L.topCategories(store.data).map((c) => ({
          label: c.name, icon: tile(c.color, 20, c.icon ?? 'circle'), checked: c.key === look.key, run: () => c.key !== look.key && write({ ...task, category: c.key }, changed),
        })), { text: look.name ?? '미지정' }));
        if (sub.shown) {
          rows.push(menuRow('세부 카테고리', sub.value, () => [
            { label: '없음', checked: sub.current == null, run: () => sub.current != null && write({ ...task, category: sub.top }, changed) },
            ...sub.choices.map(([k, name]) => ({ label: name, checked: k === sub.current, run: () => k !== sub.current && write({ ...task, category: k }, changed) })),
          ]));
        }
      }
      rows.push(...deadlineRows({
        text: task.due ? L.dueText(task.due, t) : '없음', value: task.due, open: calendarOpen,
        onToggle: () => { calendarOpen = !calendarOpen; api.refresh(); },
        onPick: (day) => day !== task.due?.slice(0, 10) && write({ ...task, due: L.dueOn(task, day) }, changed),
        onToday: () => shut({ ...task, due: L.dueOn(task, t) }),
        onClear: () => shut({ ...task, due: null }),
      }));
      rows.push(menuRow('예상 시간', task.estimate != null ? `${task.estimate}분` : '없음', () => [
        { label: '없음', checked: task.estimate == null, run: () => task.estimate != null && write({ ...task, estimate: null }, changed) },
        ...L.estimateChoices(task.estimate).map((m) => ({ label: `${m}분`, checked: m === task.estimate, run: () => m !== task.estimate && write({ ...task, estimate: m }, changed) })),
      ]));
      rows.push(h('div', { class: 'row m-switch-row' }, toggle('핵심 할 일', task.critical, (on) => write({ ...task, critical: on }, changed))));
      if (task.status === 'done' && task.doneAt) {
        rows.push(h('div', { class: 'row m-menu-row' }, h('span', { class: 'm-menu-row__name' }, '끝낸 때'),
          h('span', { class: 'm-menu-row__text' }, L.momentText(task.doneAt, t))));
      }
      body.append(section(null, rows));
      if (project) body.append(h('p', { class: 'm-footnote' }, followed.current ? '프로젝트의 카테고리와 세부 카테고리를 따라요.' : '프로젝트의 카테고리를 따라요.'));

      body.append(notesSection(task.notes, () => openNotesSheet(task.notes, async (text) => {
        const latest = store.find('tasks', id);
        return !latest || text === (latest.notes ?? '') || write({ ...latest, notes: text }, changed);
      })));
      const blocks = L.futureBlocks(data, id, nowStamp());
      if (blocks.length) {
        body.append(section('이미 잡힌 시간', blocks.map((b) => h('div', { class: 'row' },
          h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, task.title), h('span', { class: 'row__detail' }, L.blockStartText(b.start)))))));
      }
      // 시간 잡기 (W53), after 이미 잡힌 시간, as iOS's findingTime.
      const finding = findingTime(task);
      if (finding) body.append(finding);
    },
  });
}

/**
 * 할 일 추가 in a project (iOS's ProjectStepEditorView) or 할 일 편집 of any 할 일 (its WorkItemEditorSheet): 할 일 정보 with
 * the title, 메모, 예상 시간(분), and 핵심 할 일, 저장 off until it has a title. A new 할 일 ends on 할 일을 추가했어요.
 */
export function openTaskForm({ project = null, task = null } = {}) {
  const draft = { title: task?.title ?? '', notes: task?.notes ?? '', estimate: task?.estimate != null ? String(task.estimate) : '', critical: task?.critical ?? false };
  let created = null;
  liveSheet({
    title: task ? '할 일 편집' : '할 일 추가',
    closeLabel: '취소',
    render(body, close, api) {
      if (created) {
        const area = L.categoryLook(store.data, L.taskCategory(store.data, created)).name ?? '미지정';
        addedView(body, { message: '할 일을 추가했어요', detail: `${created.title} · ${area}`, later: close, findTime: () => openFindTime(created.id) });
        return;
      }
      const error = errorBox();
      // No length, or one that is not above 0, is no estimate.
      const minutes = () => (Number(draft.estimate) > 0 ? Number(draft.estimate) : null);
      const submit = async () => {
        if (task) {
          const latest = store.find('tasks', task.id);
          const next = latest && L.editedTask(latest, { title: draft.title, notes: draft.notes, estimate: minutes(), critical: draft.critical });
          if (!next || await save({ put: { tasks: [next] } }, { label: '할 일 편집', summary: said(next.title, '할 일', '수정') })) close();
          return;
        }
        const doc = L.newTask(store.data, { title: draft.title.trim(), notes: draft.notes, project, estimate: minutes(), critical: draft.critical }, nowIso());
        const problem = L.taskProblem(store.data, doc);
        if (problem) return error.show(problem);
        if (await save({ put: { tasks: [doc] } }, { label: '할 일 추가', summary: said(doc.title, '할 일', '추가') })) {
          created = doc;
          api.refresh();
        }
      };
      const saveButton = button('저장', submit, { kind: 'primary', wide: true, disabled: !draft.title.trim() });
      const estimate = textInput({ value: draft.estimate, max: 4, placeholder: '예상 시간(분)', onInput: (v) => { draft.estimate = v.replace(/\D/g, ''); } });
      estimate.setAttribute('inputmode', 'numeric');
      body.append(section('할 일 정보',
        inputRow(textInput({ value: draft.title, max: 100, placeholder: '할 일 제목', onInput: (v) => { draft.title = v; saveButton.disabled = !v.trim(); } }), '할 일 제목'),
        inputRow(textArea({ value: draft.notes, placeholder: '메모', onInput: (v) => { draft.notes = v; } }), '메모'),
        inputRow(estimate, '예상 시간(분)'),
        h('div', { class: 'row m-switch-row' }, toggle('핵심 할 일', draft.critical, (on) => { draft.critical = on; api.refresh(); }))),
      error, dock(saveButton));
    },
  });
}

/**
 * + › 할 일 (iOS's DirectAddFlowView): 관련 프로젝트, its 카테고리, 마감 as 없음, 날짜만, or 정확한 일시 (A49), and 필요한 시간
 * 정하기 (A50). From 관리 › 할 일's + it opens alone, with 닫기 in place of 이전. It ends on 할 일을 추가했어요.
 */
export function openTaskEditor({ onBack = null } = {}) {
  const at = now();
  const draft = { title: '', project: null, category: null,
    dueMode: 'none', dueDate: dateKey(at), dueMinute: at.getHours() * 60 + at.getMinutes(), estimate: null };
  let created = null;
  liveSheet({
    title: '할 일 추가',
    onBack,
    direct: !onBack,
    render(body, close, api) {
      if (created) {
        // iOS's createdPlanningTarget: the new 할 일 without its 예상 시간 or 마감 (A52).
        addedView(body, { message: '할 일을 추가했어요', later: close, findTime: () => openFindTime(created.id, { bare: true }) });
        return;
      }
      const data = store.data;
      const error = errorBox();
      const submit = async () => {
        const task = L.newTask(store.data, { title: draft.title.trim(), project: draft.project, category: draft.category,
          due: L.taskDue(draft.dueMode, draft.dueDate, draft.dueMinute), estimate: draft.estimate }, nowIso());
        const problem = L.taskProblem(store.data, task);
        if (problem) return error.show(problem);
        if (await save({ put: { tasks: [task] } }, { label: '할 일 추가', summary: said(task.title, '할 일', '추가') })) {
          created = task;
          api.refresh();
        }
      };
      // As iOS's canSubmitTask: 추가 waits for a name and a project or a 카테고리 (A16).
      const ready = () => Boolean(draft.title.trim() && (draft.project || draft.category));
      const hint = h('p', { class: 'note' }, '필수 내용을 입력하고 카테고리를 선택해 주세요.');
      const add = button('추가', submit, { kind: 'primary', wide: true });
      const sync = () => { hint.hidden = ready(); add.disabled = !ready(); };
      body.append(h('div', { class: 'form' },
        h('p', { class: 'direct-intro' }, '한 번 하면 끝나는 일을 적어요.'),
        field('할 일', textInput({ value: draft.title, max: 100, placeholder: '예: 지원서 제출', onInput: (v) => { draft.title = v; sync(); } })),
        projectPicker(data, draft.project, (key) => {
          draft.project = key;
          // A project gives its 카테고리, which 없음 then keeps; the 세부 카테고리 stays when the 카테고리 does (iOS's selectProject).
          const top = L.categoryLook(store.data, store.data.projects.find((p) => p.key === key)?.category).key;
          if (top && top !== L.categoryLook(store.data, draft.category).key) draft.category = top;
          api.refresh();
        }, { related: true }),
        draft.project ? lockedCategory(data, data.projects.find((p) => p.key === draft.project)?.category ?? null)
          : categoryPicker(data, draft.category, (key) => { draft.category = key; api.refresh(); },
            { cards: true, onNew: () => openNewCategory((key) => { draft.category = key; api.refresh(); }) }),
        deadlineField(draft, api),
        effortField(draft, api),
        error, hint, h('div', { class: 'actions' }, add)));
      sync();
    },
  });
}

/** 마감 of + 할 일: 없음, 날짜만 with 마감 날짜, or 정확한 일시 with 마감 일시, from today and now (iOS's deadlineEditor). */
function deadlineField(draft, api) {
  const when = draft.dueMode === 'none' ? null : h('div', { class: 'm-when' },
    dateInput({ value: draft.dueDate, onChange: (v) => { if (v) draft.dueDate = v; } }),
    draft.dueMode === 'exact' ? timeSelect({ value: draft.dueMinute, to: 1439, step: 1, onChange: (m) => { draft.dueMinute = m; } }) : null);
  return h('div', { class: 'field', role: 'group', 'aria-label': '마감' }, h('span', { class: 'field__label', 'aria-hidden': 'true' }, '마감'),
    segmented({ options: [['none', '없음'], ['date', '날짜만'], ['exact', '정확한 일시']], value: draft.dueMode, label: '마감',
      onChange: (mode) => { draft.dueMode = mode; api.refresh(); } }),
    when ? field(draft.dueMode === 'date' ? '마감 날짜' : '마감 일시', when) : null);
}

/** 필요한 시간 정하기: on, the length starts at 1시간, and the wheel goes from 15분 up to 12시간 (iOS's optionalDuration). */
function effortField(draft, api) {
  return h('div', { class: 'field m-effort' },
    toggle('필요한 시간 정하기', draft.estimate != null, (on) => { draft.estimate = on ? 60 : null; api.refresh(); }),
    draft.estimate != null ? field('시간', durationWheel(draft.estimate, (m, raised) => { draft.estimate = m; if (raised) api.refresh(); })) : null);
}
