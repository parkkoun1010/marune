// 관리 › 루틴 as iOS draws it (RoutineListView and the screens it opens): 집중, 유지, and 쉼 apart, each row with its
// level, 분류, 한 회, and 주 N회, 보관 by sliding, the editor, the order, the 보관함, and + › 루틴.

import { topCategory } from '../../core/model.js';
import { store } from '../store.js';
import { ask, button, field, h, section, segmented, textInput } from '../ui.js';
import { openNewAreaFor, openNewCategory } from './categories.js';
import {
  addedView, categoryPicker, durationWheel, dock, errorBox, glyph, inputRow, liveSheet, lockedCategory, lockedRow, menuRow, nowIso,
  nowStamp, projectPicker, reorderRows, requiredCategory, said, save, swipeAction, textArea, tile, toggle, toolButton, unavailable,
} from './common.js';
import * as L from './logic.js';

export function openRoutines({ onClose, onAddSaved } = {}) {
  const reorder = toolButton('reorder', '루틴 순서 변경', openRoutineReorder);
  return liveSheet({
    title: '루틴',
    onClose,
    onAdd: () => openRoutineEditor(null, { onSaved: onAddSaved }),
    addLabel: '루틴 추가',
    headerActions: [toolButton('archive', '루틴 보관함', openRoutineArchive, { lead: true }), reorder],
    render(body) {
      const data = store.data;
      const groups = L.routineGroups(data);
      reorder.disabled = !groups.length;
      if (!groups.length) {
        body.append(unavailable('활성 루틴이 없어요', '루틴을 추가해 보세요.', 'routine'));
        return;
      }
      for (const g of groups) body.append(section(g.word, g.routines.map((r) => routineRow(data, r))));
    },
  });
}

/** A row of the list (iOS's RoutineRow): the title and its level, 카테고리 / 세부 카테고리, 한 회, and 주 N회. */
function routineRow(data, r) {
  const facts = L.routineFacts(data, r);
  const node = h('button', { type: 'button', class: 'row row--tap m-project m-routine', onclick: () => openRoutineEditor(r) },
    h('span', { class: 'row__body' },
      h('span', { class: 'm-project__head' }, h('span', { class: 'row__title' }, r.title), h('span', { class: 'm-project__level' }, facts.level)),
      h('span', { class: 'm-routine__area' }, facts.classification),
      h('span', { class: 'm-routine__fact' }, facts.length),
      h('span', { class: 'm-routine__fact' }, facts.weekly)));
  return swipeAction(node, { label: '보관', icon: 'archive', tone: 'orange', run: () => archiveRoutine(r) });
}

/** 보관 after iOS's question. */
async function archiveRoutine(r) {
  const ok = await ask({ title: `‘${r.title}’ 루틴을 보관할까요?`, text: '루틴은 삭제되지 않아요. 보관함에서 다시 복원할 수 있어요.', confirm: '보관하기' });
  const now = ok && store.find('routines', r.key);
  if (now) await save({ put: { routines: [{ ...now, archived: true }] } }, { label: '루틴 보관', summary: said(r.title, '루틴', '보관') });
}

/** iOS's alert when the store refuses a change. */
const refuse = (text) => ask({ title: '문제가 생겼어요', text, confirm: '확인', cancel: null });

/**
 * 루틴 추가 and 루틴 편집 (iOS's RoutineEditorView): 기본 정보, 수준, 분류, 한 회 시간, and 주간 목표, with 저장 off until it
 * has a title and a 카테고리. While its project rests the level is locked at 쉼 and keeps its own. 루틴 삭제 stays on the
 * web (W74). With `onBack` it is + › 루틴 instead.
 */
export function openRoutineEditor(r = null, { onBack = null, onSaved = null } = {}) {
  if (onBack) return openRoutineAdd(onBack);
  // As iOS's RoutineEditorDraft: a new one at 유지, 30분, 주 3회; a length not yet known waits at 30분 on its stepper.
  const draft = {
    title: r?.title ?? '', notes: r?.notes ?? '', project: r?.project ?? null, category: r?.category ?? null,
    level: r ? L.ownLevel(r) : 'maintain', known: r ? r.minutes != null : true, minutes: r?.minutes ?? 30,
    weeklyTarget: r?.weeklyTarget ?? 3, minimumCount: r ? L.clampMinimum(r.minimumCount, r.weeklyTarget) : null,
  };
  return liveSheet({
    title: r ? '루틴 편집' : '루틴 추가',
    closeLabel: '취소',
    render(body, close, api) {
      const data = store.data;
      const set = (k, v) => { draft[k] = v; api.refresh(); };
      const project = draft.project ? data.projects.find((p) => p.key === draft.project) ?? null : null;
      const lockedTo = project?.category ?? null;
      const locked = L.restsWithProject(data, draft);
      const ready = () => Boolean(draft.title.trim() && (draft.category || lockedTo));
      const saveButton = button('저장', submit, { kind: 'primary', wide: true, disabled: !ready() });

      async function submit() {
        const stored = r ? store.find('routines', r.key) : null;
        if (r && !stored) return close();
        const doc = L.savedRoutine(store.data, {
          ...(stored ?? L.newRoutine(store.data, {}, nowIso())), title: draft.title, notes: draft.notes, project: draft.project,
          category: draft.category, minutes: draft.known ? draft.minutes : null, weeklyTarget: draft.weeklyTarget, minimumCount: draft.minimumCount,
        }, draft.level);
        const problem = L.routineProblem(store.data, doc);
        if (problem) return refuse(problem);
        if (await save({ put: { routines: [doc] } }, { label: r ? '루틴 편집' : '루틴 추가', summary: said(doc.title, '루틴', r ? '수정' : '추가') })) {
          close();
          if (!r) onSaved?.();
        }
      }
      // A project gives its 카테고리 and 세부 카테고리, which 없음 then keeps (iOS's updateProjectSelection).
      const pickProject = (key) => {
        const chosen = key ? store.data.projects.find((p) => p.key === key) : null;
        if (chosen?.category) draft.category = L.followedCategory(store.data, chosen.category);
        set('project', key);
      };
      // Another 카테고리 drops the 세부 카테고리; the same one keeps it.
      const pickCategory = (key) => set('category', key === L.categoryLook(store.data, draft.category).key ? draft.category : key);
      const { offered, current } = L.projectChoices(data, r?.project ?? null);

      body.append(section('기본 정보',
        inputRow(textInput({ value: draft.title, max: 100, placeholder: '루틴 제목', onInput: (v) => { draft.title = v; saveButton.disabled = !ready(); } }), '루틴 제목'),
        inputRow(textArea({ value: draft.notes, placeholder: '메모', onInput: (v) => { draft.notes = v; } }), '메모')));
      // A locked level is one named row, so the section has no header then.
      if (locked) body.append(section(null, lockedRow('수준', L.ROUTINE_LEVEL_NAMES.rest)), h('p', { class: 'm-footnote' }, '프로젝트를 따라 쉬어요.'));
      else body.append(section('수준', h('div', { class: 'row m-levels' },
        segmented({ options: Object.entries(L.ROUTINE_LEVEL_NAMES), value: draft.level, label: '수준', onChange: (lv) => set('level', lv) }))));

      const sub = L.subMenu(data, draft.category);
      const look = L.categoryLook(data, lockedTo);
      const followed = lockedTo ? L.subMenu(data, L.followedCategory(data, lockedTo)) : null;
      body.append(section('분류',
        menuRow('프로젝트', project ? L.pickerTitle(project) : '없음', () => [
          { label: '없음', checked: !project, run: () => pickProject(null) },
          ...[...offered, ...(current ? [current] : [])].map((p) => ({ label: L.pickerTitle(p), checked: p.key === project?.key, run: () => pickProject(p.key) })),
        ]),
        ...(lockedTo ? [
          lockedRow('카테고리', look.name ?? '', look.key ? tile(look.color, 26, look.icon) : null),
          lockedRow('세부 카테고리', followed.current ? followed.value : '없음'),
        ] : [
          requiredCategory(data, draft.category, pickCategory, () => openNewAreaFor(pickCategory)),
          menuRow('세부 카테고리', sub.value, () => [
            { label: '없음', checked: sub.current == null, run: () => sub.top && set('category', sub.top) },
            ...sub.choices.map(([k, name]) => ({ label: name, checked: k === sub.current, run: () => set('category', k) })),
          ]),
        ])),
      h('p', { class: 'm-footnote' }, lockedTo ? '프로젝트의 카테고리와 세부 카테고리를 따라요.' : '세부 카테고리는 선택한 카테고리 안에서만 고를 수 있어요.'));

      body.append(section('한 회 시간',
        h('div', { class: 'row m-switch-row' }, toggle('시간을 아직 정하지 않음', !draft.known, (on) => set('known', !on))),
        lengthRow(draft, set)));
      if (!draft.known) body.append(h('p', { class: 'm-footnote' }, '시간을 정하지 않으면 계획을 세울 때 물어봐요.'));
      body.append(section('주간 목표', countsRow(draft, set, locked)));

      if (r) {
        body.append(h('div', { class: 'actions' }, button('루틴 삭제', async () => {
          if (await deleteRoutine(r, '평소 시간표에 잡아 둔 이 루틴의 시간도 함께 지워요.')) close();
        }, { kind: 'danger', wide: true })));
      }
      body.append(dock(saveButton));
    },
  });
}

/**
 * A −|+ as iOS's steppers, its value beside it: CompactStepper (60 × 28) or, `wide`, the system Stepper of 한 회. Each
 * half keeps a 44px target past the pill.
 */
function pill({ label, value, onMinus, onPlus, minusOff, plusOff, wide = false, disabled = false }) {
  return h('div', { class: `m-pill${wide ? ' m-pill--wide' : ''}`, role: 'group', 'aria-label': `${label} ${value}` },
    h('button', { type: 'button', class: 'm-pill__btn', 'aria-label': `${label} 줄이기`, disabled: disabled || minusOff, onclick: onMinus }, '−'),
    h('button', { type: 'button', class: 'm-pill__btn', 'aria-label': `${label} 늘리기`, disabled: disabled || plusOff, onclick: onPlus }, '+'));
}

/** 한 회: the length in minutes and its stepper, a quarter hour at a time from 0 to 24시간, off while 미정 (RoutineDurationRow). */
function lengthRow(draft, set) {
  const m = draft.minutes;
  return h('div', { class: `row m-length${draft.known ? '' : ' is-off'}` },
    h('span', { class: 'm-length__line', 'aria-hidden': 'true' }, h('span', null, '한 회'), h('span', { class: 'm-length__value' }, String(m)),
      h('span', { class: 'm-length__unit' }, '분')),
    pill({ label: '한 회 시간', value: `${m}분`, wide: true, disabled: !draft.known, minusOff: m <= 0, plusOff: m >= 1440,
      onMinus: () => set('minutes', L.stepLength(m, false)), onPlus: () => set('minutes', L.stepLength(m, true)) }));
}

/** 주 N회 with its −|+ and, at 집중 or 유지 with a target, 최소 with its own at the end of the same line (countsSection). */
function countsRow(draft, set, locked) {
  const target = draft.weeklyTarget;
  const min = draft.minimumCount ?? 0;
  const setTarget = (n) => { draft.minimumCount = L.clampMinimum(draft.minimumCount, n); set('weeklyTarget', n); };
  const showsMin = (draft.level === 'focus' || draft.level === 'maintain') && target > 0 && !locked;
  return h('div', { class: 'row m-counts' },
    h('span', { class: 'm-counts__text', 'aria-hidden': 'true' }, target ? `주 ${target}회` : '주간 목표 없음'),
    pill({ label: '주간 목표', value: target ? `${target}회` : '없음', minusOff: target <= 0, plusOff: target >= 7,
      onMinus: () => setTarget(target - 1), onPlus: () => setTarget(target + 1) }),
    showsMin ? h('span', { class: 'm-counts__text m-counts__text--min', 'aria-hidden': 'true' }, min ? `최소 ${min}회` : '최소 없음') : null,
    showsMin ? pill({ label: '최소 횟수', value: min ? `${min}회` : '없음', minusOff: min <= 0, plusOff: min >= target,
      onMinus: () => set('minimumCount', min - 1 || null), onPlus: () => set('minimumCount', min + 1) }) : null);
}

/** 루틴 순서: 집중, 유지, and 쉼, each shown when it has one, moved with ↑ and ↓. */
function openRoutineReorder() {
  liveSheet({
    title: '루틴 순서',
    closeLabel: '완료',
    render(body) {
      for (const g of L.routineGroups(store.data)) {
        body.append(section(g.word, reorderRows('routines', g.routines, { name: (r) => r.title, summary: '루틴 순서 변경' })));
      }
    },
  });
}

/**
 * 영구 삭제 after asking `text`, as deleteRoutinePatch says: true once the routine is gone. 되돌리기 stays (W79), so the
 * 보관함's question leaves out iOS's "되돌릴 수 없어요."
 */
async function deleteRoutine(r, text) {
  const ok = await ask({ title: `‘${r.title}’ 루틴을 영구 삭제할까요?`, text, confirm: '영구 삭제', danger: true });
  return ok && save(L.deleteRoutinePatch(store.data, r.key, nowStamp()), { label: '루틴 삭제', summary: said(r.title, '루틴', '삭제'), undoToast: true });
}

/** 복원 to the end of its group, or iOS's alert when its 카테고리 or 세부 카테고리 is archived. */
async function restoreRoutine(r) {
  const refusal = L.restoreRoutineRefusal(store.data, r);
  if (refusal) return refuse(refusal);
  await save({ put: { routines: [L.restoredRoutine(store.data, r)] } }, { label: '루틴 복원', summary: said(r.title, '루틴', '복원') });
}

function openRoutineArchive() {
  liveSheet({
    title: '루틴 보관함',
    render(body) {
      const data = store.data;
      const list = data.routines.filter((r) => r.archived).sort(L.kept);
      if (!list.length) {
        body.append(unavailable('보관된 루틴이 없어요', null, 'archive'));
        return;
      }
      body.append(section(null, list.map((r) => h('div', { class: 'row m-archived' },
        h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, r.title),
          h('span', { class: 'row__detail' }, L.routineFacts(data, r).classification), h('span', { class: 'row__detail' }, L.routineArchiveLine(r)),
          h('span', { class: 'm-archived__actions' },
            h('button', { type: 'button', class: 'btn btn--quiet btn--small', onclick: () => restoreRoutine(r) }, glyph('restore', 16), '복원'),
            h('button', { type: 'button', class: 'btn btn--plain btn--small m-archived__delete', onclick: () => deleteRoutine(r, '루틴이 완전히 삭제돼요.') },
              glyph('trash', 16), '영구 삭제')))))));
    },
  });
}

/**
 * + › 루틴 (iOS's DirectAddFlowView): 루틴, 프로젝트 when there is one to pick, 카테고리 with no 세부 카테고리 (A55), 목표
 * 횟수 with 최소 횟수 정하기, and 한 번에 걸리는 시간 정하기. 추가 waits for a title, a 카테고리, and 최소 at most the 목표;
 * it adds at 유지 and ends on 루틴을 추가했어요.
 */
function openRoutineAdd(onBack) {
  const draft = { title: '', project: null, category: null, desired: 3, minimum: null, minutes: null };
  let saving = false;
  let added = false;
  liveSheet({
    title: '루틴 추가',
    onBack,
    render(body, close, api) {
      if (added) {
        api.setTitle('');
        addedView(body, { message: '루틴을 추가했어요', later: () => close(), another: () => { close({ immediate: true }); onBack(); } });
        return;
      }
      const data = store.data;
      const set = (k, v) => { draft[k] = v; api.refresh(); };
      const project = draft.project ? data.projects.find((p) => p.key === draft.project) ?? null : null;
      const error = errorBox();
      const hint = h('p', { class: 'note' }, '필수 내용을 입력하고 카테고리를 선택해 주세요.');
      const add = button(saving ? '추가하는 중…' : '추가', submit, { kind: 'primary', wide: true });
      const sync = () => { hint.hidden = L.directRoutineReady(draft); add.disabled = saving || !L.directRoutineReady(draft); };

      async function submit() {
        if (saving || !L.directRoutineReady(draft)) return;
        const doc = L.directRoutine(store.data, draft, nowIso());
        const problem = L.routineProblem(store.data, doc);
        if (problem) return error.show(problem);
        saving = true;
        api.refresh();
        added = await save({ put: { routines: [doc] } }, { label: '루틴 추가', summary: said(doc.title, '루틴', '추가') });
        saving = false;
        api.refresh();
      }
      body.append(h('div', { class: 'form' },
        h('p', { class: 'direct-intro' }, '꾸준히 하고 싶은 일을 적어요.'),
        field('루틴', textInput({ value: draft.title, max: 100, placeholder: '예: 운동', onInput: (v) => { draft.title = v; sync(); } })),
        projectPicker(data, draft.project, (key) => {
          // A project gives its 카테고리, which 없음 then keeps (iOS's selectProject).
          const chosen = key ? store.data.projects.find((p) => p.key === key) : null;
          if (chosen?.category) draft.category = topCategory(store.data, chosen.category);
          set('project', key);
        }, { cards: true }),
        project?.category ? lockedCategory(data, project.category, '프로젝트의 카테고리와 세부 카테고리를 따라요.')
          : categoryPicker(data, draft.category, (key) => set('category', key),
            { cards: true, subs: false, onNew: () => openNewCategory((key) => set('category', key)) }),
        h('div', { class: 'm-panel' },
          h('span', { class: 'm-panel__label' }, '목표 횟수'),
          frequency(draft.desired, 7, '', '목표 횟수', (n) => set('desired', n)),
          // 최소 starts at 2, or the 목표 when it is less, and is not lowered with the 목표 (추가 waits instead).
          toggle('최소 횟수 정하기', draft.minimum != null, (on) => set('minimum', on ? Math.min(2, draft.desired) : null)),
          draft.minimum != null ? frequency(draft.minimum, draft.desired, '최소 ', '최소 횟수', (n) => set('minimum', n)) : null),
        h('div', { class: 'm-panel' },
          toggle('한 번에 걸리는 시간 정하기', draft.minutes != null, (on) => set('minutes', on ? 60 : null)),
          draft.minutes != null ? field('시간', durationWheel(draft.minutes, (m, raised) => { draft.minutes = m; if (raised) api.refresh(); })) : null),
        error, hint, h('div', { class: 'actions' }, add)));
      sync();
    },
  });
}

/** 1 to `upper` as iOS's DirectAddFrequencyPicker, each read as "주 N회" after `prefix`. */
function frequency(value, upper, prefix, label, onPick) {
  return h('div', { class: 'm-freq', role: 'radiogroup', 'aria-label': label },
    Array.from({ length: Math.max(1, upper) }, (_, i) => i + 1).map((n) => h('button', {
      type: 'button', class: 'm-freq__opt', role: 'radio', 'aria-checked': String(n === value), 'aria-label': `${prefix}주 ${n}회`, onclick: () => onPick(n),
    }, String(n))));
}
