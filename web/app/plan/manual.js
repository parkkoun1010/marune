import { DAY, dateKey, dayKey, duration } from '../../core/time.js';
import { findPlan } from '../../core/week.js';
import { placePlan, scheduleChoices } from '../../core/manual-plan.js';
import { now } from '../clock.js';
import { currentTab, openItem } from '../shell.js';
import { store } from '../store.js';
import { button, dateInput, errorLine, field, h, openSheet, segmented, timeSelect } from '../ui.js';
import { nowStamp, openCalendarDate, view, writePlan } from './plan.js';

export function scheduleSource(value, onChange) {
  return segmented({ label: '일정 종류', value, options: [['new', '새 일정'], ['item', '기존 항목']],
    onChange: (next) => { if (next !== value) onChange(next); } });
}

export function openPlacedPlan(id, { date = null, start = null, item = null } = {}) {
  const found = id ? findPlan(store.data, id) : null;
  if (id && !found) return;
  const today = now();
  const selected = date ?? (currentTab() === 'today' && view.week ? dayKey(view.week, view.day) : dateKey(today));
  const currentMinute = today.getHours() * 60 + today.getMinutes();
  const nextQuarter = (Math.floor(currentMinute / 15) + 1) * 15;
  if (!found && start == null && selected === dateKey(today) && nextQuarter >= DAY) date = dayKey(selected, 1);
  const begin = found?.plan.start ?? start ?? (selected === dateKey(today) ? nextQuarter % DAY : 18 * 60);
  const draft = {
    id, item: found?.plan.item ?? item ?? '', date: found ? dayKey(found.doc.week, found.plan.day) : date ?? selected,
    start: begin, end: found?.plan.end ?? Math.min(DAY, begin + 60),
  };
  let saving = false;

  openSheet({ title: found ? '계획 시간 바꾸기' : '일정 추가', render(body, close, api) {
    const choices = scheduleChoices(store.data);
    const picked = choices.find(({ key }) => key === draft.item);
    const routine = store.find('routines', draft.item);
    const fixed = found && routine ? found.plan.end - found.plan.start : picked?.minutes ?? null;
    const issue = errorLine();
    const save = button(found ? '시간 바꾸기' : '달력에 넣기', submit, { kind: 'primary', wide: true });
    const planInput = () => ({ ...draft, end: fixed == null ? draft.end : draft.start + fixed });
    function update() {
      const result = draft.item ? placePlan(store.data, planInput(), nowStamp()) : null;
      issue.show(result?.error ?? null);
      save.disabled = saving || !result?.patch;
    }
    async function submit() {
      if (saving) return;
      if (found && findPlan(store.data, id)?.plan !== found.plan) return issue.show('계획이 바뀌었어요. 닫고 다시 열어 주세요.');
      const result = placePlan(store.data, planInput(), nowStamp());
      if (!result.patch) return issue.show(result.error);
      saving = true;
      save.disabled = true;
      try {
        await writePlan(result.patch, Boolean(found));
      } catch (error) {
        console.error(error);
        saving = false;
        update();
        issue.show('계획 저장 실패. 다시 시도해 보세요.');
        return;
      }
      close();
      openCalendarDate(draft.date);
    }
    const items = h('fieldset', { class: 'schedule-items' }, h('legend', null, '일정을 잡을 항목'),
      choices.map(({ key, title, type }) => h('label', { class: 'schedule-item' },
        h('input', { type: 'radio', name: 'schedule-item', value: key, checked: key === draft.item, onchange: () => {
          draft.item = key;
          api.refresh();
          body.querySelector('input[name="schedule-item"]:checked')?.focus({ preventScroll: true });
        } }), h('span', null, title, h('small', null, type)))));
    body.append(h('div', { class: 'form' },
      found ? h('p', { class: 'sheet__lead' }, picked?.title ?? routine?.title ?? store.find('projects', draft.item)?.title ?? '계획')
        : scheduleSource('item', () => { close({ immediate: true }); openItem('event', null, { date: draft.date, start: draft.start }); }),
      found || !choices.length ? null : items,
      !found && !choices.length ? h('p', { class: 'note' }, '할 일 또는 루틴을 먼저 추가하세요.') : null,
      field('날짜', dateInput({ value: draft.date, onChange: (value) => { draft.date = value; update(); } })),
      h('div', { class: 'pair' },
        field('시작 시간', timeSelect({ value: draft.start, onChange: (value) => {
          const length = draft.end - draft.start;
          draft.start = value;
          draft.end = Math.min(DAY, value + Math.max(15, length));
          api.refresh();
        } })),
        fixed == null ? field('종료 시간', timeSelect({ value: draft.end, to: DAY, onChange: (value) => { draft.end = value; update(); } }))
          : field('한 회 시간', h('span', { class: 'note' }, duration(fixed)))),
      issue, save));
    update();
  } });
}
