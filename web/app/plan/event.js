// 일정, 메모, and a plan block: the sheets that add, change, and delete them. Saving an 일정 pushes out the plans it
// covers in the same write (RP-01); deleting it gives them back where nothing else stands (§1.5).

import { RECORD_STATUSES, newId, recordId } from '../../core/model.js';
import { DAY, DAY_NAMES, clock, dateKey, daysBetween, dayKey, mondayOf, monthDay, parseStamp, stamp } from '../../core/time.js';
import { planCanMove } from '../../core/manual-plan.js';
import { deleteEvent, findPlan, lifeUnder, saveEvent } from '../../core/week.js';
import { now } from '../clock.js';
import { categoryPicker } from '../manage/common.js';
import { currentTab, openItem } from '../shell.js';
import { store } from '../store.js';
import { track } from '../track.js';
import { ask, button, dateInput, errorLine, field, h, josa, openSheet, textInput, timeSelect, toast } from '../ui.js';
import { nowStamp, openCalendarDate, showWeek, undoLast, view } from './plan.js';
import { scheduleSource } from './manual.js';

/** A select of 카테고리: 없음, then each active one with its 세부 카테고리 under it. */
export function categorySelect(value, onChange) {
  const cats = store.data.categories.filter((c) => !c.archived);
  const select = h('select', { class: 'select', onchange: (e) => onChange(e.target.value || null) }, h('option', { value: '', selected: !value }, '없음'));
  for (const top of cats.filter((c) => !c.parent).sort((a, b) => a.order - b.order)) {
    select.append(h('option', { value: top.key, selected: value === top.key }, top.name));
    for (const sub of cats.filter((c) => c.parent === top.key).sort((a, b) => a.order - b.order)) {
      select.append(h('option', { value: sub.key, selected: value === sub.key }, `${top.name} › ${sub.name}`));
    }
  }
  return select;
}

const ceil15 = (m) => Math.ceil(m / 15) * 15;
const titleOf = (data, key) => data.routines.find((r) => r.key === key)?.title ?? data.projects.find((p) => p.key === key)?.title
  ?? data.tasks.find((t) => t.id === key)?.title ?? '';
const selectedDate = () => currentTab() === 'today' && view.week ? dayKey(view.week, view.day) : dateKey(now());

export function openEvent(id, { date = null, start = null, onBack = null } = {}) {
  const data = store.data;
  const existing = id ? data.events.find((e) => e.id === id) : null;
  if (id && !existing) return;
  const n = now();
  const today = dateKey(n);
  const nowMinute = n.getHours() * 60 + n.getMinutes();
  let draft;
  if (existing) {
    const a = parseStamp(existing.start), z = parseStamp(existing.end);
    draft = { title: existing.title, date: a.date, start: a.minute, endDate: z.date, end: z.minute,
      category: existing.category, location: existing.location, notes: existing.notes };
  } else {
    const day = date ?? selectedDate();
    const s = start ?? (day === today ? ceil15(nowMinute + 1) : 18 * 60);
    const a = parseStamp(stamp(day, s));
    const z = parseStamp(stamp(day, s + 60));
    draft = { title: '', date: a.date, start: a.minute, endDate: z.date, end: z.minute, category: null, location: '', notes: '' };
  }
  const started = () => existing && existing.start <= nowStamp();
  let focused = false;
  let saving = false;

  openSheet({
    title: existing ? '일정' : '일정 추가',
    onBack,
    render(body, close, api) {
      const error = errorLine();
      const preview = h('div', { class: 'preview' });
      const saveLabel = existing ? '저장' : onBack ? '추가' : '넣기';
      const save = button(saveLabel, () => submit(), { kind: 'primary', wide: true });
      const eventOf = () => ({
        id: existing?.id ?? 'draft', title: draft.title.trim() || '새 일정',
        start: started() ? existing.start : stamp(draft.date, draft.start), end: started() ? existing.end : stamp(draft.endDate, draft.end),
        category: draft.category, project: existing?.project ?? null, location: draft.location.trim(), notes: draft.notes.trim(),
      });
      function update() {
        preview.textContent = '';
        error.show(null);
        save.disabled = saving;
        if (!draft.date || !draft.endDate) { error.show('시작 날짜와 끝나는 날짜를 골라 주세요.'); save.disabled = true; return; }
        const ev = eventOf();
        if (ev.end <= ev.start) { error.show('끝나는 시간은 시작 시간 뒤로 정해 주세요.'); save.disabled = true; return; }
        const out = saveEvent(store.data, ev, nowStamp());
        if (out.error) { error.show(`${clock(parseStamp(out.with.start).minute)} ${out.with.title}${josa(out.with.title, '과/와')} 시간이 겹쳐요.`); save.disabled = true; return; }
        const pushed = out.pushed.map((pid) => titleOf(store.data, findPlan(store.data, pid)?.plan.item));
        if (pushed.length) preview.append(h('p', { class: 'warn' }, `${[...new Set(pushed)].join(', ')} 계획 제외 예정`));
        const life = !existing || ev.start !== existing.start || ev.end !== existing.end ? lifeUnder(store.data, ev) : [];
        if (life.length) preview.append(h('p', { class: 'note' }, `${life.join(', ')} 시간대와 겹침`));
        save.textContent = life.length ? '겹쳐도 넣기' : saveLabel;
      }
      async function submit() {
        if (saving) return;
        update();
        if (save.disabled) return;
        if (existing && store.find('events', existing.id) !== existing) {
          error.show('일정이 바뀌었어요. 닫고 다시 열어 주세요.');
          return;
        }
        const ev = { ...eventOf(), id: existing?.id ?? newId('e') };
        const out = saveEvent(store.data, ev, nowStamp());
        if (out.error) return;
        saving = true;
        save.disabled = true;
        try {
          await store.write(out.patch, {
            undo: existing ? '일정 변경' : '일정 추가',
            log: { kind: 'schedule', summary: `${existing ? '일정 변경 완료' : '일정 추가 완료'}${out.pushed.length ? `, 계획 ${out.pushed.length}개 제외` : ''}` },
          });
        } catch (err) {
          console.error(err);
          saving = false;
          update();
          error.show('일정을 저장하지 못했어요. 다시 시도해 주세요.');
          return;
        }
        if (!existing) track('app_event_added');
        close();
        const date = ev.start.slice(0, 10);
        if (currentTab() === 'today') await showWeek(mondayOf(date), daysBetween(mondayOf(date), date));
        else openCalendarDate(date);
        const message = existing ? '일정을 바꿨어요' : '일정을 추가했어요';
        const pushedText = out.pushed.length ? `. 계획 ${out.pushed.length}개가 빠졌어요.` : '';
        toast(`${message}${pushedText}`, { label: '되돌리기', run: undoLast });
      }

      const title = textInput({ value: draft.title, placeholder: onBack ? '예: 병원 진료' : '새 일정', onInput: (v) => { draft.title = v; } });
      const shiftStart = (key, minute) => {
        if (!key || !draft.date || !draft.endDate) {
          draft.date = key;
          if (!draft.endDate) draft.endDate = key;
          update();
          return;
        }
        const duration = Math.max(15, daysBetween(draft.date, draft.endDate) * DAY + draft.end - draft.start);
        const end = parseStamp(stamp(key, minute + duration));
        Object.assign(draft, { date: key, start: minute, endDate: end.date, end: end.minute });
        api.refresh();
      };
      const when = h('div', { class: 'form' },
        h('div', { class: 'pair' },
          field('시작 날짜', dateInput({ value: draft.date, onChange: (v) => shiftStart(v, draft.start) })),
          field('시작 시간', timeSelect({ value: draft.start, onChange: (v) => shiftStart(draft.date, v) }))),
        h('div', { class: 'pair' },
          field('종료 날짜', dateInput({ value: draft.endDate, min: draft.date, onChange: (v) => { draft.endDate = v; update(); } })),
          field('종료 시간', timeSelect({ value: draft.end, onChange: (v) => { draft.end = v; update(); } }))));
      if (started()) {
        for (const input of when.querySelectorAll('input')) input.disabled = true;
        for (const wheel of when.querySelectorAll('.time-wheel')) {
          wheel.setAttribute('aria-disabled', 'true');
          wheel.inert = true;
        }
      }
      body.append(h('div', { class: 'form' },
        onBack ? h('p', { class: 'direct-intro' }, '날짜와 시간이 정해진 일') : null,
        existing ? null : scheduleSource('new', () => { close({ immediate: true }); openItem('manualPlan', null, { date: draft.date, start: draft.start }); }),
        field(onBack ? '일정 이름' : '이름', title),
        when,
        started() ? h('p', { class: 'note' }, '이미 시작한 일정은 시간을 바꿀 수 없어요.') : null,
        onBack ? categoryPicker(store.data, draft.category, (v) => { draft.category = v; api.refresh(); }, { none: true, cards: true })
          : field('카테고리', categorySelect(draft.category, (v) => { draft.category = v; })),
        field('장소', textInput({ value: draft.location, placeholder: '없음', max: 200, onInput: (v) => { draft.location = v; } })),
        field('메모', h('textarea', { maxlength: 2000, value: draft.notes, oninput: (e) => { draft.notes = e.target.value; } })),
        preview, error,
        h('div', { class: 'actions' }, save, existing ? button('일정 지우기', () => remove(close), { kind: 'danger', wide: true }) : null)));
      update();
      if (!existing && !onBack && !focused) { focused = true; requestAnimationFrame(() => title.focus()); }
    },
  });

  async function remove(close) {
    if (!(await ask({ title: '일정 삭제', confirm: '지우기', danger: true }))) return;
    const out = deleteEvent(store.data, existing.id, nowStamp());
    await store.write(out.patch, { undo: '일정 삭제', log: { kind: 'schedule', summary: `일정 삭제 완료${out.restored.length ? `, 계획 ${out.restored.length}개 복원` : ''}` } });
    close();
    toast(`일정을 지웠어요.${out.restored.length ? ` 계획 ${out.restored.length}개가 돌아왔어요.` : ''}`, { label: '되돌리기', run: undoLast });
  }
}

export function openMemo(id, { date = null, onBack = null } = {}) {
  const existing = id ? store.data.memos.find((m) => m.id === id) : null;
  if (id && !existing) return;
  const day = date ?? selectedDate();
  const draft = existing ? { ...existing } : { id: newId('m'), title: '', start: day, end: day, category: null };
  openSheet({
    title: existing ? '메모' : onBack ? '메모 추가' : '새 메모',
    onBack,
    render(body, close, api) {
      const error = errorLine();
      const title = textInput({ value: draft.title, placeholder: onBack ? '예: 엄마 생신' : '엄마 생신', onInput: (v) => { draft.title = v; } });
      body.append(h('div', { class: 'form' },
        field('이름', title),
        h('div', { class: 'pair' },
          field('시작', dateInput({ value: draft.start, onChange: (v) => { const len = daysBetween(draft.start, draft.end); draft.start = v; draft.end = dayKey(v, Math.max(0, len)); api.refresh(); } })),
          field('끝', dateInput({ value: draft.end, min: draft.start, onChange: (v) => { draft.end = v; } }))),
        onBack ? categoryPicker(store.data, draft.category, (v) => { draft.category = v; api.refresh(); }, { none: true, cards: true })
          : field('카테고리', categorySelect(draft.category, (v) => { draft.category = v; })),
        error,
        h('div', { class: 'actions' },
          button(existing ? '저장' : onBack ? '추가' : '넣기', async () => {
            if (!draft.title.trim()) { error.show('이름을 입력해 주세요.'); return; }
            if (!draft.start || !draft.end || draft.end < draft.start) { error.show('끝나는 날짜를 시작 날짜보다 이르게 정할 수 없어요.'); return; }
            await store.write({ put: { memos: [{ ...draft, title: draft.title.trim() }] } }, { undo: existing ? '메모 변경' : '메모 추가', log: { kind: 'schedule', summary: existing ? '메모 변경 완료' : '메모 추가 완료' } });
            close();
            toast(existing ? '메모를 바꿨어요' : '메모를 추가했어요', { label: '되돌리기', run: undoLast });
          }, { kind: 'primary', wide: true }),
          existing ? button('메모 지우기', async () => {
            if (!(await ask({ title: '메모 삭제', confirm: '지우기', danger: true }))) return;
            await store.write({ remove: { memos: [existing.id] } }, { undo: '메모 삭제', log: { kind: 'schedule', summary: '메모 삭제 완료' } });
            close();
            toast('메모를 지웠어요', { label: '되돌리기', run: undoLast });
          }, { kind: 'danger', wide: true }) : null)));
      if (!existing && !onBack) requestAnimationFrame(() => title.focus());
    },
  });
}

/** One plan block: what it is, why it is not there when it was pushed out, and 계획 취소 before it starts (CA-02). */
export function openPlanBlock(id) {
  const found = findPlan(store.data, id);
  if (!found) return;
  const { doc, plan } = found;
  openSheet({
    title: titleOf(store.data, plan.item) || '계획',
    render(body, close) {
      const data = store.data;
      const date = dayKey(doc.week, plan.day);
      const record = data.records.find((r) => r.id === recordId({ kind: 'block', id: plan.id }));
      const pusher = plan.by ? data.events.find((e) => e.id === plan.by) : null;
      const startStamp = stamp(date, plan.start);
      const lines = [h('p', { class: 'sheet__lead' }, `${monthDay(date)} ${DAY_NAMES[plan.day]} ${clock(plan.start)}–${clock(plan.end)}`)];
      if (plan.state === 'pushed') lines.push(h('p', { class: 'warn' }, pusher ? `${pusher.title} 일정과 겹쳐 제외됨` : '겹치는 계획으로 인해 제외됨'));
      if (plan.state === 'removed') lines.push(h('p', { class: 'note' }, '이번 주 맞추기에서 제외됨'));
      if (plan.state === 'cancelled') lines.push(h('p', { class: 'note' }, '취소된 계획'));
      if (plan.state === 'planned' && (plan.source === 'balance' || plan.source === 'deadline')) lines.push(h('p', { class: 'note' }, '이번 주 맞추기로 추가된 계획'));
      if (record) lines.push(h('p', { class: 'note' }, `기록: ${RECORD_STATUSES[record.status]}${record.minutes != null ? ` ${record.minutes}분` : ''}`));
      if (plan.pinned && plan.state === 'planned') lines.push(h('p', { class: 'note' }, '직접 옮긴 시간에 고정돼 있어요.'));
      body.append(...lines);
      const actions = h('div', { class: 'actions' });
      if (plan.state === 'pushed' && startStamp > nowStamp()) actions.append(button('이번 주 맞추기', () => { close(); openItem('balance', doc.week); }, { kind: 'decide', wide: true }));
      if (planCanMove(data, doc, plan, nowStamp())) {
        actions.append(button('시간 바꾸기', () => { close({ immediate: true }); openItem('manualPlan', plan.id); }, { kind: 'quiet', wide: true }));
      }
      if (plan.pinned && plan.source !== 'user' && plan.state === 'planned' && startStamp > nowStamp()) {
        actions.append(button('Marune에게 다시 맡기기', async () => {
          const plans = doc.plans.map((p) => (p.id === plan.id ? { ...p, pinned: false } : p));
          await store.write({ put: { weeks: [{ ...doc, plans }] } }, { undo: '다시 맡기기', log: { kind: 'schedule', summary: '계획 1개 시간 고정 해제' } });
          close();
          toast('시간 고정을 풀었어요. 재계획에서 줄이거나 뺄 수 있어요.', { label: '되돌리기', run: undoLast });
        }, { kind: 'quiet', wide: true }));
      }
      if (plan.state === 'planned' && startStamp > nowStamp() && !record) {
        actions.append(button('이 계획 취소', async () => {
          if (!(await ask({ title: '계획 취소', text: '이번 주 계획에서만 빼요.', confirm: '취소하기' }))) return;
          const plans = doc.plans.map((p) => (p.id === plan.id ? { ...p, state: 'cancelled' } : p));
          await store.write({ put: { weeks: [{ ...doc, plans }] } }, { undo: '계획 취소', log: { kind: 'schedule', summary: '계획 1개 취소' } });
          close();
          toast('계획을 취소했어요.', { label: '되돌리기', run: undoLast });
        }, { kind: 'quiet', wide: true }));
      }
      if (actions.children.length) body.append(actions);
    },
  });
}
