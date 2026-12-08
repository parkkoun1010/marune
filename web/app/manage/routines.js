// 관리 › 루틴: an ordered list, one length per session, a weekly goal, and the archive.

import { duration } from '../../core/time.js';
import { store } from '../store.js';
import { ask, button, emptyState, field, h, row, section, textInput, toast } from '../ui.js';
import { openCategoryEditor } from './categories.js';
import {
  archivedCard, availabilityField, categoryPicker, dock, endLinks, errorBox, lines, liveSheet, lockedCategory, nowIso,
  projectPicker, reorderRows, said, save, stepper, textArea, tile,
} from './common.js';
import * as L from './logic.js';

export function openRoutines({ onClose, onAddSaved } = {}) {
  const addRoutine = () => openRoutineEditor(null, { onSaved: onAddSaved });
  return liveSheet({
    title: '루틴',
    onClose,
    render(body) {
      const data = store.data;
      const list = L.routineList(data);
      const archive = data.routines.some((r) => r.archived) ? button('보관함', openRoutineArchive, { kind: 'plain' }) : null;
      if (!list.length) {
        body.append(emptyState('루틴 없음', button('루틴 추가', addRoutine, { coachTarget: true, kind: 'primary' })), endLinks(archive));
        return;
      }
      body.append(
        section(null, list.map((r) => {
          const amount = L.routineAmount(r);
          const detail = lines(amount.length, L.levelOf(data, r) === 'rest' ? '쉬는 중' : null);
          return row({ title: r.title, detail, trailing: amount.weekly, color: L.categoryLook(data, r.category).color, onClick: () => openRoutineEditor(r) });
        })),
        endLinks(list.length > 1 ? button('순서 바꾸기', openRoutineReorder, { kind: 'plain' }) : null, archive),
        dock(button('루틴 추가', addRoutine, { coachTarget: true, kind: 'primary', wide: true })));
    },
  });
}

/** Adds a routine, or edits one; an existing routine can be archived from here. */
export function openRoutineEditor(r = null, { onBack = null, onSaved = null } = {}) {
  const first = L.topCategories(store.data)[0]?.key ?? null;
  const draft = r ? structuredClone(r) : L.newRoutine(store.data, { category: first }, nowIso());
  liveSheet({
    title: r ? '루틴 편집' : '루틴 추가',
    onBack,
    render(body, close, api) {
      const data = store.data;
      const error = errorBox();
      const set = (k, v) => { draft[k] = v; api.refresh(); };
      const project = draft.project ? data.projects.find((p) => p.key === draft.project) : null;
      const minutes = Math.max(15, draft.minutes ?? 30);
      const target = draft.weeklyTarget || 3;
      const submit = async (level = draft.level) => {
        const doc = L.savedRoutine(store.data, {
          ...draft, level, minutes, weeklyTarget: target, order: r ? draft.order : L.nextOrder(store.data.routines),
        });
        const problem = L.routineProblem(store.data, doc);
        if (problem) return error.show(problem);
        if (await save({ put: { routines: [doc] } }, { label: r ? '루틴 편집' : '루틴 추가', summary: said(doc.title, '루틴', r ? '수정' : '추가') })) {
          close();
          if (!r) onSaved?.();
        }
      };
      const archive = async () => {
        if (await save({ put: { routines: [{ ...r, archived: true }] } }, { label: '루틴 보관', summary: said(r.title, '루틴', '보관'), undoToast: true })) close();
      };
      body.append(h('div', { class: 'form m-routine-form' },
        onBack ? h('p', { class: 'direct-intro' }, '꾸준히 하고 싶은 일') : null,
        field(onBack ? '루틴' : '제목', textInput({ value: draft.title, max: 100, placeholder: onBack ? '예: 운동' : '예: 운동, 독서', onInput: (v) => { draft.title = v; } })),
        projectPicker(data, draft.project, (key) => {
          draft.project = key;
          const p = key && store.data.projects.find((x) => x.key === key);
          if (p) draft.category = p.category;
          api.refresh();
        }, { cards: Boolean(onBack) }),
        project ? lockedCategory(data, project.category, '프로젝트의 카테고리 및 세부 카테고리 사용')
          : categoryPicker(data, draft.category, (key) => set('category', key), { cards: Boolean(onBack), onNew: () => openCategoryEditor(null, (key) => set('category', key)) }),
        h('div', { class: 'field' }, h('span', { class: 'field__label' }, '한 회 시간'),
          stepper({
            text: duration(minutes), label: '한 회 시간', minusOff: minutes <= 15, plusOff: minutes >= 1440,
            onMinus: () => set('minutes', L.stepLength(minutes, false)), onPlus: () => set('minutes', L.stepLength(minutes, true)),
          })),
        h('div', { class: 'field' }, h('span', { class: 'field__label' }, '주간 목표'),
          stepper({
            text: `주 ${target}회`, label: '주간 목표', minusOff: target === 1, plusOff: target === 7,
            onMinus: () => set('weeklyTarget', target - 1),
            onPlus: () => set('weeklyTarget', target + 1),
          })),
        r ? availabilityField(draft.availability, (value) => set('availability', value)) : null,
        field('메모', textArea({ value: draft.notes, onInput: (v) => { draft.notes = v; } })),
        error,
        r?.level === 'rest' && !r.archived && !L.restsWithProject(data, draft)
          ? button('다시 시작하고 저장', () => submit('maintain'), { kind: 'quiet', wide: true }) : null,
        r && !r.archived ? h('div', { class: 'actions' }, button('루틴 보관', archive, { kind: 'danger', wide: true })) : null),
        dock(button(onBack ? '추가' : '저장', () => submit(), { kind: 'primary', wide: true })));
    },
  });
}

function openRoutineReorder() {
  liveSheet({
    title: '순서 바꾸기',
    render(body) {
      const list = L.routineList(store.data);
      body.append(section(null, reorderRows('routines', list, { name: (r) => r.title, summary: '루틴 순서 변경' })));
    },
  });
}

function openRoutineArchive() {
  liveSheet({
    title: '루틴 보관함',
    render(body) {
      const data = store.data;
      const list = data.routines.filter((r) => r.archived).sort(L.kept);
      if (!list.length) {
        body.append(emptyState('보관된 루틴 없음'));
        return;
      }
      body.append(...list.map((r) => archivedCard({
        title: r.title, lead: tile(L.categoryLook(data, r.category).color), detail: L.routineAmount(r).length,
        onRestore: async () => {
          const refusal = L.restoreRoutineRefusal(store.data, r);
          if (refusal) return toast(refusal);
          await save({ put: { routines: [{ ...r, archived: false }] } }, { label: '루틴 복원', summary: said(r.title, '루틴', '복원') });
        },
        onDelete: async () => {
          const ok = await ask({ title: `‘${r.title}’ 루틴을 영구 삭제할까요?`, text: '보통 주에 잡아 둔 이 루틴의 시간도 함께 지워요.', confirm: '영구 삭제', danger: true });
          if (ok) await save(L.deleteRoutinePatch(store.data, r.key), { label: '루틴 삭제', summary: said(r.title, '루틴', '삭제'), undoToast: true });
        },
      })));
    },
  });
}
