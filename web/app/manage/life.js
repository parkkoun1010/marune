// 관리 › 보호 일정 (RL-01): 수면, meals, the commute, and anything else the week keeps free; one row
// at a time is corrected or deleted, and no change may leave a night that had 수면 without one.

import { newId } from '../../core/model.js';
import { store } from '../store.js';
import { ask, button, dateInput, daysPicker, durationSelect, emptyState, field, h, row, section, segmented, timeSelect } from '../ui.js';
import { openCategoryEditor } from './categories.js';
import {
  categoryPicker, dock, errorBox, group, lines, liveSheet, lockedCategory, projectPicker, said, save, today, toggle,
} from './common.js';
import * as L from './logic.js';

export function openLife({ onClose, onAddSaved } = {}) {
  function addButton(wide = false) {
    const add = button('보호 일정 추가', () => openLifeEditor(null, { onSaved: onAddSaved }), { kind: 'primary', wide });
    if (onAddSaved) add.dataset.lifeAdd = '';
    return add;
  }
  return liveSheet({
    title: '보호 일정',
    onClose,
    render(body) {
      const data = store.data;
      const { fixed, flexible } = L.lifeList(data);
      if (!fixed.length && !flexible.length) {
        body.append(emptyState('보호 일정 없음', addButton()));
        return;
      }
      const t = today();
      const rowOf = (f) => {
        const x = L.lifeText(f, t);
        return row({ title: f.title, detail: lines(`${x.days} ${x.time}`, x.period), color: L.categoryLook(data, f.category).color, onClick: () => openLifeEditor(f) });
      };
      if (fixed.length) body.append(section('고정', fixed.map(rowOf)));
      if (flexible.length) body.append(section('이전에 저장한 유동 일정', flexible.map(rowOf)));
      body.append(dock(addButton(true)));
    },
  });
}

const LIFE_DAY_GROUPS = { daily: [0, 1, 2, 3, 4, 5, 6], weekdays: [0, 1, 2, 3, 4], weekend: [5, 6] };

/** One 보호 일정 item, or a new one. The time window of a legacy 유동 item is kept as stored. */
export function openLifeEditor(f = null, { onSaved = null, onBack = null } = {}) {
  const draft = L.lifeDraft(f);
  const direct = Boolean(onBack);
  const legacy = f?.need != null;
  if (legacy) Object.assign(draft, { start: f.start, end: f.end });
  const id = f?.id ?? newId('l');
  let dayMode = Object.keys(LIFE_DAY_GROUPS).find((mode) => {
    const days = LIFE_DAY_GROUPS[mode];
    return days.length === draft.days.length && days.every((day) => draft.days.includes(day));
  }) ?? 'custom';
  let travel = !!f && f.travelBefore + f.travelAfter > 0;
  let period = !!f && !!(f.from || f.to);
  liveSheet({
    title: f || direct ? '보호 일정' : '보호 일정 추가',
    onBack,
    render(body, close, api) {
      const data = store.data;
      const error = errorBox();
      const set = (k, v) => { draft[k] = v; api.refresh(); };
      const sleep = draft.title.trim() === '수면';
      const project = draft.project ? data.projects.find((p) => p.key === draft.project) : null;
      const note = L.lifeDropNote(f, draft);
      const submit = async () => {
        const problem = L.lifeProblem(store.data, draft, id);
        if (problem) return error.show(problem);
        const doc = L.lifeOf(draft, id);
        if (await save({ put: { life: [doc] } }, { label: f ? '보호 일정 편집' : '보호 일정 추가', summary: said(doc.title, '보호 일정', f ? '수정' : '추가') })) {
          close();
          onSaved?.();
        }
      };
      const remove = async () => {
        const ok = await ask({ title: '보호 일정 삭제', text: '지난 날짜의 달력에서도 지워져요.', confirm: '지우기', danger: true });
        if (!ok) return;
        const refusal = L.sleepRefusal(store.data.life, store.data.life.filter((x) => x.id !== id));
        if (refusal) return error.show(refusal);
        if (await save({ remove: { life: [id] } }, { label: '보호 일정 삭제', summary: said(f.title, '보호 일정', '삭제'), undoToast: true })) close();
      };
      // The name decides 수면, which changes the fields, so the form is drawn again when the field is left.
      const name = h('input', {
        type: 'text', value: draft.title, maxlength: 40, placeholder: '예: 수업, 저녁, 수면', autocomplete: 'off',
        readonly: legacy,
        oninput: (e) => { draft.title = e.target.value; },
        onchange: () => { if ((draft.title.trim() === '수면') !== sleep) api.refresh(); },
      });
      const saveButton = button(direct ? '추가' : '저장', submit, { kind: 'primary', wide: true });
      const travelSelect = (key) => durationSelect({ value: draft[key] || null, min: 15, max: 180, none: '없음', onChange: (m) => { draft[key] = m ?? 0; } });
      const days = () => group('요일', daysPicker({ value: draft.days, onChange: (days) => { draft.days = days; updateSubmit(); } }),
        { hint: sleep ? '요일은 잠드는 날이에요. 자정 넘어 낮 12시 전에 잠들면 전날로 쳐요.' : null });
      const pattern = segmented({ options: [['daily', '매일'], ['weekdays', '평일'], ['weekend', '주말'], ['custom', '요일별 지정']],
        value: dayMode, label: '요일 패턴', onChange: (mode) => {
          dayMode = mode;
          if (mode !== 'custom') draft.days = [...LIFE_DAY_GROUPS[mode]];
          api.refresh();
        } });
      pattern.classList.add('life-pattern');
      pattern.querySelector('[aria-checked="true"]').prepend(h('span', { 'aria-hidden': 'true' }, '✓ '));
      const timeField = (label, key) => field(label, timeSelect({ value: draft[key], onChange: (m) => {
        if (direct) draft[key] = m;
        else set(key, m);
      } }));
      const times = legacy ? h('p', { class: 'note' }, L.lifeText(f, today()).time) : h('div', { class: 'pair' },
        timeField(sleep ? '자는 시간' : '시작', 'start'),
        timeField(sleep ? '일어나는 시간' : '종료', 'end'));
      const travelFields = !sleep && !legacy ? [
          toggle(direct ? '이 시간 패턴에 이동시간 추가' : '이동 시간 정하기', travel, (on) => { travel = on; if (!on) { draft.travelBefore = 0; draft.travelAfter = 0; } api.refresh(); }),
          travel ? h('div', { class: 'pair' }, field('가기 전 이동', travelSelect('travelBefore')), field('끝난 뒤 이동', travelSelect('travelAfter'))) : null,
      ] : null;
      const periodFields = sleep ? null : [
          toggle('기간 정하기', period, (on) => { period = on; if (!on) { draft.from = null; draft.to = null; } api.refresh(); }),
          period ? h('div', { class: 'pair' },
            field('시작일', dateInput({ value: draft.from ?? '', onChange: (v) => set('from', v) })),
            field('종료일', dateInput({ value: draft.to ?? '', min: draft.from, onChange: (v) => set('to', v) }))) : null,
      ];
      const projectField = projectPicker(data, draft.project, (key) => {
          draft.project = key;
          const p = key && store.data.projects.find((x) => x.key === key);
          if (p) draft.category = p.category;
          api.refresh();
      }, { cards: direct });
      const categoryField = project ? lockedCategory(data, project.category)
        : categoryPicker(data, draft.category, (key) => set('category', key), { none: true, cards: direct, onNew: () => openCategoryEditor(null, (key) => set('category', key)) });
      const hint = direct ? h('p', { class: 'field__hint', id: 'life-add-hint' }, '이름을 입력하고 요일과 시간을 정해 주세요.') : null;
      function updateSubmit() {
        if (!direct) return;
        const missing = !draft.title.trim() || !draft.days.length;
        saveButton.disabled = missing;
        hint.hidden = !missing;
      }
      body.append(h('div', { class: 'form', oninput: updateSubmit },
        direct ? h('p', { class: 'direct-intro' }, '계획에서 먼저 비워 두는 시간이에요.') : null,
        field('이름', name),
        pattern,
        h('div', { class: direct ? 'life-panel' : 'form' }, dayMode === 'custom' ? days() : null, times, travelFields),
        projectField, categoryField,
        periodFields ? h('div', { class: direct ? 'life-panel' : 'form' }, periodFields) : null,
        note ? h('p', { class: 'warn' }, note) : null,
        hint, error,
        f ? h('div', { class: 'actions' }, button('보호 일정 지우기', remove, { kind: 'danger', wide: true })) : null),
        direct ? h('div', { class: 'actions' }, saveButton) : dock(saveButton));
      updateSubmit();
    },
  });
}
