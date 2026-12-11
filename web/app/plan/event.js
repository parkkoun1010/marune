// 일정, 메모, and 일정 상세: the sheets that add, change, and delete them, as iOS's DirectAddFlowView and
// ScheduleBlockDetailView. + 일정 pushes out the plans Marune made under it in the same write (RP-01); a new time from
// 일정 상세 leaves the plans where they are (D12); deleting an 일정 gives back what it pushed out where nothing else
// stands (§1.5).

import { itemOf, newId, recordId, topCategory } from '../../core/model.js';
import { addPlan, movePlan, scheduleChoices } from '../../core/manual-plan.js';
import { DAY, clock, dateKey, dayKey, daysBetween, parseStamp, stamp, weekMinute } from '../../core/time.js';
import { deleteEvent, findPlan } from '../../core/week.js';
import { now } from '../clock.js';
import { openNewCategory } from '../manage/categories.js';
import { categoryPicker, durationWheel, lockedCategory, projectPicker, said, tile, toggle } from '../manage/common.js';
import { categoryLook, topCategories } from '../manage/logic.js';
import { recordIcon } from '../reflect/mark.js';
import { STATE_NAMES } from '../reflect/words.js';
import { openAdd, openItem } from '../shell.js';
import { store } from '../store.js';
import { track } from '../track.js';
import { ask, button, dateInput, field, h, openSheet, svg, textInput, timeSelect } from '../ui.js';
import {
  addReview, asks, canChangeTime, changeText, confirmAdd, dateText, draftTimes, eventCategory, firstTimes, itemReviewText,
  moveStart, overlapText, planDetail, recordRows, reviewText, scheduleLabel, timeChange, timeDraft,
} from './logic/event.js';
import { scheduleSource } from './manual.js';
import { nowStamp } from './plan.js';

const SAVE_FAILED = '저장하지 못했어요. 잠시 후 다시 시도해 주세요.';
const CHANGED = '계획이 바뀌었을 수 있어요. 캘린더를 다시 불러온 뒤 시도해 주세요.';

/** iOS's alert with one 확인. */
const tell = (title, text) => ask({ title, text, confirm: '확인', cancel: null });
const problemLine = (text) => (text ? h('p', { class: 'error', role: 'alert' }, text) : null);
const minuteOf = (d) => d.getHours() * 60 + d.getMinutes() + (d.getSeconds() * 1000 + d.getMilliseconds()) / 60000;

/** iOS's "link" symbol before 기존 항목's 카테고리 line. */
function linkGlyph() {
  const node = svg('plus', 13);
  node.querySelector('path').setAttribute('d', 'M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1 M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1');
  Object.assign(node.style, { fill: 'none', stroke: 'currentColor', strokeWidth: '2', strokeLinecap: 'round' });
  return node;
}

/** The sheet once something is added, as iOS's successView: the check, the words, and what follows. */
function doneView(body, api, message, ...actions) {
  api.setTitle('');
  body.append(h('div', { class: 'add-done' },
    h('span', { class: 'add-done__mark' }, svg('check', 32)),
    h('p', { class: 'add-done__title', role: 'status' }, message),
    actions));
}

/**
 * 일정 추가, as iOS's DirectAddFlowView (A20–A46): 새 일정 or 기존 항목 in the same form, with one 날짜, 시작 and 종료.
 * A new 일정 saved over the plans Marune made pushes them out in the same write; over a 보호 일정 or a plan the user
 * moved or placed it asks first in the same sheet, where 이전 goes back to the form as it was. With no 보통 주 it goes
 * as 기존 항목 does. A 할 일 or 루틴 from 기존 항목 is put there as the user's own block, asked about first over plans
 * or 보호 일정. Saved, the sheet says so; opened on a time with nothing to look at, it only closes. An 일정 that exists
 * opens its 일정 상세, as iOS's does.
 */
export function openEvent(id, { date = null, start = null, onBack = null } = {}) {
  if (id) { openEventDetail(id); return; }
  const n = now();
  const draft = {
    source: 'new', title: '', project: null, category: null, estimate: null, item: null,
    ...firstTimes(dateKey(n), minuteOf(n), { date, start }),
  };
  const opensOnTime = start != null;
  let focused = false;
  let saving = false;
  let problem = null; // iOS's errorMessage: why the last 추가 did not save
  let asked = null; // { kind: 'event'|'item', title, times, review, event, error }: the question before the save
  let done = null; // { message, pushed, undo, adjust }: the saved sheet; undo is the 일정's id while 되돌리기 lasts
  let undoTimer = null;

  openSheet({
    title: '일정 추가',
    className: 'sheet--direct-add',
    onBack,
    onClose: () => clearTimeout(undoTimer),
    render(body, close, api) {
      api.setBack(asked ? () => { if (saving) return; asked = null; api.refresh(); } : null);
      if (done) { showDone(body, close, api); return; }
      if (asked) { showReview(body, close, api); return; }
      api.setTitle('일정 추가');
      const data = store.data;
      const choices = scheduleChoices(data);
      const picked = choices.find((c) => c.key === draft.item) ?? null;
      const project = draft.project ? data.projects.find((p) => p.key === draft.project) ?? null : null;
      const lockedTo = project?.category ? topCategory(data, project.category) : null;
      // As iOS's activeProjects, 관련 프로젝트 offers no project whose 카테고리 is archived.
      const related = { ...data, projects: data.projects.filter((p) => !data.categories.find((c) => c.key === topCategory(data, p.category))?.archived) };
      // As iOS's canSubmitSchedule: a name and a project or a 카테고리, or an item still offered.
      const canSubmit = () => (draft.source === 'new' ? Boolean(draft.title.trim() && (draft.project || draft.category)) : Boolean(picked));
      const hint = h('p', { class: 'note' }, '필수 내용을 입력하고 카테고리를 선택해 주세요.');
      const save = button(saving ? '추가하는 중…' : '추가', () => submit(close, api), { kind: 'primary', wide: true });
      const sync = () => { hint.hidden = canSubmit(); save.disabled = saving || !canSubmit(); };
      const title = textInput({ value: draft.title, placeholder: '예: 병원 진료', onInput: (v) => { draft.title = v; sync(); } });
      const times = h('div', { class: 'form' },
        field('날짜', dateInput({ value: draft.day, onChange: (v) => { if (v) draft.day = v; api.refresh(); } })),
        h('div', { class: 'pair' },
          // 종료 moves with 시작, so the form is drawn again to show where it went.
          field('시작', timeSelect({ value: draft.start, onChange: (m) => { Object.assign(draft, moveStart(draft, m)); api.refresh(); } })),
          field('종료', timeSelect({ value: draft.end, onChange: (m) => { draft.end = m; } }))),
        h('p', { class: 'note' }, '종료가 시작보다 이르면 다음 날로 이어져요.'));
      const fields = draft.source === 'new' ? [
        field('일정 이름', title),
        times,
        projectPicker(related, draft.project, (key) => {
          draft.project = key;
          // A project gives the 일정 its 카테고리, which 없음 then keeps (iOS's selectProject).
          const chosen = key ? store.data.projects.find((p) => p.key === key) : null;
          if (chosen?.category) draft.category = topCategory(store.data, chosen.category);
          api.refresh();
        }, { related: true }),
        lockedTo ? lockedCategory(data, lockedTo, '프로젝트의 카테고리를 따라요.')
          : categoryPicker(data, draft.category, (v) => { draft.category = v; api.refresh(); },
            { cards: true, subs: false, onNew: () => openNewCategory((key) => { draft.category = key; api.refresh(); }) }),
        h('div', { class: 'field m-effort' },
          toggle('전체 필요한 시간 정하기', draft.estimate != null, (on) => { draft.estimate = on ? 60 : null; api.refresh(); }),
          draft.estimate != null ? field('시간', durationWheel(draft.estimate, (m, raised) => { draft.estimate = m; if (raised) api.refresh(); })) : null),
      ] : [itemPicker(choices, picked, api), times];
      body.append(h('div', { class: 'form' },
        h('p', { class: 'direct-intro' }, '날짜와 시간이 정해진 일을 적어요.'),
        scheduleSource(draft.source, (next) => {
          draft.source = next;
          // 기존 항목 starts on the first 할 일, or the first 루틴 (iOS's existingSourceDefault).
          if (next === 'item') draft.item = scheduleChoices(store.data)[0]?.key ?? null;
          api.refresh();
        }),
        fields,
        problemLine(problem),
        hint,
        h('div', { class: 'actions' }, save)));
      sync();
      if (opensOnTime && !focused && draft.source === 'new') { focused = true; requestAnimationFrame(() => title.focus()); }
    },
  });

  /** 일정을 잡을 항목, as iOS's existingScheduleSourcePicker: 할 일 then 루틴, and the picked one's 카테고리. */
  function itemPicker(choices, picked, api) {
    return h('fieldset', { class: 'm-pick-cards', 'aria-label': '일정을 잡을 항목' },
      h('span', { class: 'm-pick-cards__label', 'aria-hidden': 'true' }, '일정을 잡을 항목'),
      choices.length ? null : h('p', { class: 'note' }, '아직 일정을 잡을 할 일이나 루틴이 없어요.'),
      choices.map((c) => h('label', { class: 'm-pick-card' },
        h('input', { type: 'radio', name: 'schedule-item', value: c.key, checked: c.key === draft.item, data: { focusKey: c.key },
          onchange: (e) => {
            const sheet = e.target.closest('.sheet__body');
            draft.item = c.key;
            api.refresh();
            sheet?.querySelector(`[data-focus-key="${CSS.escape(c.key)}"]`)?.focus({ preventScroll: true });
          } }),
        h('span', { class: 'm-pick-card__check', 'aria-hidden': 'true' }, svg('check', 13)),
        h('span', { class: 'm-pick-card__copy' }, c.title, h('small', null, c.note)))),
      picked?.category ? h('p', { style: { display: 'flex', alignItems: 'center', gap: '6px', color: 'var(--lavender)', fontSize: '13px', fontWeight: '600' } },
        linkGlyph(), `카테고리 · ${picked.category}`) : null);
  }

  /** 추가, as iOS's submitSchedule: a refusal stays on the form in its words; a question opens in the sheet. */
  async function submit(close, api) {
    if (saving) return;
    problem = null;
    const times = draftTimes(draft);
    if (!times) return;
    if (draft.source === 'item') { await addItem(close, api, times, null); return; }
    const event = {
      id: newId('e'), title: draft.title.trim(), start: times.start, end: times.end, category: draft.category,
      project: draft.project, location: '', notes: '', ...(draft.estimate != null ? { estimate: draft.estimate } : {}),
    };
    const review = addReview(store.data, event, nowStamp());
    if (review.refusal) { problem = review.refusal; api.refresh(); return; }
    if (asks(review)) { asked = { kind: 'event', title: event.title, times, review, event, error: null }; api.refresh(); return; }
    saving = true;
    api.refresh();
    const failed = await commit(event, review, false, close, api);
    saving = false;
    if (failed) { problem = failed; api.refresh(); }
  }

  /**
   * The save, as iOS's confirmDirectScheduleOverUsualWeek: a refusal or a failed write comes back as its words. Saved,
   * the sheet says so, or closes when it opened on a time and nothing was pushed out (iOS's finish). Without a 보통 주
   * it says plans under it are there to move, as 기존 항목 does.
   */
  async function commit(event, review, removesPinned, close, api) {
    const out = confirmAdd(store.data, event, review, removesPinned, nowStamp());
    if (out.refusal) return out.refusal;
    try {
      await store.write(out.patch, {
        undo: '일정 추가',
        log: { kind: 'schedule', summary: `일정 추가 완료${out.pushed.length ? `, 계획 ${out.pushed.length}개 제외` : ''}` },
      });
    } catch (err) {
      console.error(err);
      return '일정을 저장하지 못했어요. 다시 시도해 주세요.';
    }
    track('app_event_added');
    asked = null;
    if (!out.pushed.length && !out.needsAdjustment && opensOnTime) { close(); return null; }
    done = { message: '일정을 추가했어요', pushed: out.pushed.length, undo: out.pushed.length ? event.id : null, adjust: Boolean(out.needsAdjustment) };
    if (done.undo) undoTimer = setTimeout(() => { done.undo = null; api.refresh(); }, 6000);
    api.refresh();
    return null;
  }

  /**
   * 기존 항목's 추가 and 일정 확정, as iOS's submitDirectWorkItemSchedule and its confirm: the 할 일 or 루틴 put at the
   * time as the user's own block, a question first over plans or 보호 일정 (`shown` is the one answered). Saved over
   * plans, the sheet says they are there to move (iOS's 겹치는 계획이 있어요).
   */
  async function addItem(close, api, times, shown) {
    const fail = (words) => { if (shown) asked.error = words; else problem = words; api.refresh(); };
    const out = addPlan(store.data, { item: draft.item, ...times }, nowStamp(), shown);
    if (out.refusal) { fail(out.refusal); return; }
    if (out.review) {
      const choice = scheduleChoices(store.data).find((c) => c.key === draft.item);
      asked = { kind: 'item', title: choice?.title ?? '일정', times, review: out.review, event: null, error: null };
      api.refresh();
      return;
    }
    saving = true;
    api.refresh();
    try {
      await store.write(out.patch, { undo: '일정 추가', log: { kind: 'schedule', summary: '일정 추가 완료' } });
    } catch (err) {
      console.error(err);
      saving = false;
      fail('추가하지 못했어요. 필수 정보를 확인하고 다시 시도해 주세요.');
      return;
    }
    saving = false;
    asked = null;
    if (opensOnTime && !out.needsAdjustment) { close(); return; }
    done = { message: '일정을 추가했어요', pushed: 0, undo: null, adjust: out.needsAdjustment };
    api.refresh();
  }

  /** The question, as iOS's scheduleConflictReview: the new 일정, what it stands over, and the answers. */
  function showReview(body, close, api) {
    const { kind, title, times, review, event, error } = asked;
    const text = kind === 'event' ? reviewText(store.data, review) : itemReviewText(review);
    api.setTitle(text.title);
    const card = (label, lines, isNew = false) => h('div', { class: `add-review__card${isNew ? ' add-review__card--new' : ''}` },
      h('span', { class: 'add-review__label' }, label), lines);
    const line = (words) => h('strong', { class: 'add-review__line' }, words);
    const answer = (removesPinned) => async () => {
      if (saving) return;
      asked.error = null;
      if (kind === 'item') { await addItem(close, api, times, review); return; }
      saving = true;
      api.refresh();
      const failed = await commit(event, review, removesPinned, close, api);
      saving = false;
      if (failed) { asked.error = failed; api.refresh(); }
    };
    body.append(h('div', { class: 'add-review' },
      card('새 일정', [line(title), h('span', { class: 'add-review__time' }, scheduleLabel(times))], true),
      review.life.length ? card('겹치는 보호 일정', review.life.map(line)) : null,
      text.plans.length ? card('겹치는 계획', text.plans.map(line)) : null,
      text.notes.map((note) => h('p', { class: 'note' }, note)),
      problemLine(error),
      kind === 'event' && review.pinned?.length
        ? [button('빼기', answer(true), { kind: 'primary', wide: true, disabled: saving }),
          button('그대로 두기', answer(false), { kind: 'quiet', wide: true, disabled: saving })]
        : button('일정 확정', answer(false), { kind: 'primary', wide: true, disabled: saving })));
  }

  /**
   * The saved sheet, as iOS's successView. 옮길 계획 보기 does what 이번 주 맞춰 보기 does: Plan's adjustment request,
   * which opens 이번 주 맞추기 with a 보통 주 and else the review of plans that overlap (A40).
   */
  function showDone(body, close, api) {
    const another = () => { close({ immediate: true }); (onBack ?? openAdd)(); };
    const balance = () => { close(); openItem('planAdjustment'); };
    const finish = (label) => button(label, () => close(), { kind: 'plain' });
    if (done.pushed) {
      doneView(body, api, done.message, h('p', { class: 'add-done__count' }, `계획 ${done.pushed}개가 빠졌어요`),
        button('이번 주 맞춰 보기', balance, { kind: 'primary', wide: true }),
        done.undo ? button('되돌리기', () => undoAdd(api), { kind: 'quiet', wide: true }) : null, finish('완료'));
    } else if (done.adjust) {
      doneView(body, api, done.message, h('p', { class: 'add-done__count' }, '겹치는 계획이 있어요'),
        button('옮길 계획 보기', balance, { kind: 'primary', wide: true }), finish('나중에'));
    } else {
      doneView(body, api, done.message, button('하나 더 추가', another, { kind: 'primary', wide: true }), finish('완료'));
    }
  }

  /**
   * 되돌리기, as iOS's undoSchedule: the button goes at once, then the 일정 is taken back as 일정 상세's 계획 취소 takes it
   * back. A failure says nothing, as iOS's does.
   */
  async function undoAdd(api) {
    const undo = done.undo;
    clearTimeout(undoTimer);
    done.undo = null;
    api.refresh();
    const out = deleteEvent(store.data, undo, nowStamp());
    try {
      await store.write(out.patch, { undo: '일정 삭제', log: { kind: 'schedule', summary: `일정 삭제 완료${out.restored.length ? `, 계획 ${out.restored.length}개 복원` : ''}` } });
    } catch (err) {
      console.error(err);
      return;
    }
    done = { message: '일정을 되돌렸어요', pushed: 0, undo: null, adjust: false };
    api.refresh();
  }
}

/**
 * 메모 추가, as iOS has it: 이름, 시작 날짜 and 종료 날짜 (moving 시작 keeps the length), and 카테고리 or none, from today
 * (A24). Saved, the sheet says so (A48); opened on a day held on 월, the name is ready to type and the sheet only closes
 * (A9), as iOS's form opened on a day.
 */
export function openMemo(id, { date = null, onBack = null } = {}) {
  if (id) { openMemoDetail(id); return; }
  const day = date ?? dateKey(now());
  const draft = { id: newId('m'), title: '', start: day, end: day, category: null };
  const opensOnTime = date != null;
  let focused = false;
  let saving = false;
  let problem = null;
  let done = false;
  openSheet({
    title: '메모 추가',
    className: 'sheet--direct-add',
    onBack,
    render(body, close, api) {
      if (done) {
        doneView(body, api, '메모를 추가했어요',
          button('하나 더 추가', () => { close({ immediate: true }); (onBack ?? openAdd)(); }, { kind: 'primary', wide: true }),
          button('완료', () => close(), { kind: 'plain' }));
        return;
      }
      api.setTitle('메모 추가');
      const hint = h('p', { class: 'note' }, '이름을 입력해 주세요.');
      const save = button(saving ? '추가하는 중…' : '추가', () => submit(close, api), { kind: 'primary', wide: true });
      const sync = () => { hint.hidden = Boolean(draft.title.trim()); save.disabled = saving || !draft.title.trim(); };
      const title = textInput({ value: draft.title, placeholder: '예: 엄마 생신', onInput: (v) => { draft.title = v; sync(); } });
      body.append(h('div', { class: 'form' },
        field('이름', title),
        h('div', { class: 'pair' },
          field('시작 날짜', dateInput({ value: draft.start, onChange: (v) => {
            if (v) { const len = daysBetween(draft.start, draft.end); draft.start = v; draft.end = dayKey(v, Math.max(0, len)); }
            api.refresh();
          } })),
          field('종료 날짜', dateInput({ value: draft.end, min: draft.start, onChange: (v) => { draft.end = v; } }))),
        categoryPicker(store.data, draft.category, (v) => { draft.category = v; api.refresh(); }, { none: true, cards: true }),
        problemLine(problem),
        hint,
        h('div', { class: 'actions' }, save)));
      sync();
      if (opensOnTime && !focused) { focused = true; requestAnimationFrame(() => title.focus()); }
    },
  });

  async function submit(close, api) {
    if (saving || !draft.title.trim()) return;
    problem = null;
    if (!draft.start || !draft.end || draft.end < draft.start) { problem = '끝나는 날짜를 시작 날짜보다 이르게 정할 수 없어요.'; api.refresh(); return; }
    saving = true;
    api.refresh();
    try {
      await store.write({ put: { memos: [{ ...draft, title: draft.title.trim() }] } }, { undo: '메모 추가', log: { kind: 'schedule', summary: '메모 추가 완료' } });
    } catch (err) {
      console.error(err);
      saving = false;
      problem = '추가하지 못했어요. 필수 정보를 확인하고 다시 시도해 주세요.';
      api.refresh();
      return;
    }
    saving = false;
    if (opensOnTime) { close(); return; }
    done = true;
    api.refresh();
  }
}

// ---- 일정 상세 (ScheduleBlockDetailView)

/**
 * 일정 상세's toolbar, as iOS's (D7, M10, D28): while a time or the dates are edited, 취소 before the title and 저장
 * (저장 중… while it saves, off until something changed) in 닫기's place; while a name is edited, 닫기 is off. Either
 * way Esc, the backdrop, and a drag leave the sheet open (interactiveDismissDisabled). Returns what turns 저장 on.
 */
function detailBar(api, edit, saving, onSave) {
  if (!edit.when) {
    api.setBar({ lock: edit.name != null });
    return () => {};
  }
  const save = button(saving ? '저장 중…' : '저장', onSave, { kind: 'plain', small: true, disabled: true });
  api.setBar({ lead: button('취소', () => { edit.when = null; api.refresh(); }, { kind: 'plain', small: true, disabled: saving }), trail: save, lock: true });
  return (differs) => { save.disabled = saving || !differs; };
}

/**
 * The head of 일정 상세, as iOS's: the name large, which a tap turns into a field in place when `rename` is given
 * (focused, the caret at the end, 취소 and 저장 under it, Enter saves), and plain while a time is edited; then the kind
 * with its 카테고리: a menu of each active top 카테고리 when `pick` is given (no 없음, which iOS does not offer again;
 * one in none says 카테고리 없음 until a pick, and a pick writes at once), else its label.
 */
function detailHead(edit, api, { title, category, kind, icon, empty, rename = null, pick = null }) {
  let heading;
  if (edit.name != null) {
    // The caller draws the head again after it, with the name saved or why it was not.
    const save = async () => {
      if (edit.saving) return;
      const next = edit.name.trim();
      if (!next) { edit.refusal = empty; return; }
      if (next !== title) {
        edit.saving = true;
        try {
          await rename(next);
        } catch (err) {
          console.error(err);
          edit.refusal = SAVE_FAILED;
          return;
        } finally {
          edit.saving = false;
        }
      }
      edit.name = null;
      edit.refusal = null;
    };
    const input = h('input', { type: 'text', class: 'block-detail__field', value: edit.name, maxlength: 100, autocomplete: 'off', 'aria-label': '이름',
      oninput: (e) => { edit.name = e.target.value; edit.refusal = null; api.body.querySelector('.block-detail__refusal')?.remove(); },
      onkeydown: (e) => { if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); save().then(() => api.refresh()); } } });
    requestAnimationFrame(() => { input.focus(); input.setSelectionRange(input.value.length, input.value.length); });
    heading = h('div', { class: 'block-detail__rename' }, input,
      edit.refusal ? h('p', { class: 'error block-detail__refusal', role: 'alert' }, edit.refusal) : null,
      h('div', { class: 'block-detail__controls' },
        button('취소', () => { edit.name = null; edit.refusal = null; api.refresh(); }, { kind: 'plain', small: true }),
        button('저장', () => save().then(() => api.refresh()), { kind: 'plain', small: true })));
  } else if (rename && !edit.when) {
    heading = h('button', { type: 'button', class: 'block-detail__title', 'aria-description': '눌러서 이름을 바꿀 수 있어요',
      onclick: () => { edit.name = title; api.refresh(); } }, h('span', null, title), svg('pencil', 18));
  } else {
    heading = h('h3', { class: 'block-detail__title', style: { cursor: 'default' } }, h('span', null, title));
  }
  const look = categoryLook(store.data, category);
  let categoryNode = null;
  if (pick) {
    categoryNode = h('label', { class: 'block-detail__category' },
      tile(look.color, 20, look.icon), h('span', null, look.name ?? '카테고리 없음'), svg('updown', 14),
      h('select', { 'aria-label': '카테고리', disabled: edit.name != null, onchange: async (e) => {
        if (!e.target.value || e.target.value === look.key) return;
        try {
          await pick(e.target.value);
        } catch (err) {
          console.error(err);
          tell('카테고리를 바꾸지 못했어요', SAVE_FAILED);
        }
        api.refresh();
      } },
      look.key ? null : h('option', { value: '', selected: true, disabled: true }, '카테고리 없음'),
      topCategories(store.data).map((c) => h('option', { value: c.key, selected: c.key === look.key }, c.name))));
  } else if (look.name) {
    categoryNode = h('span', { class: 'block-detail__category', style: { cursor: 'default' } }, tile(look.color, 20, look.icon), h('span', null, look.name));
  }
  return h('div', { class: 'block-detail__head' }, heading,
    h('div', { class: 'block-detail__meta' }, h('span', { class: 'block-detail__kind' }, svg(icon, 16), kind), categoryNode));
}

/** A row of a 일정 상세 card: its name and its value, in amber with a pencil when a tap `open`s its editor, as on iOS. */
function detailRow(name, value, open = null, hint = null, disabled = false) {
  return open
    ? h('button', { type: 'button', class: 'block-detail__row', 'aria-description': hint, disabled, onclick: open },
      h('span', null, name), h('span', { class: 'block-detail__value' }, value, svg('pencil', 14)))
    : h('div', { class: 'block-detail__row' }, h('span', null, name), h('span', { class: 'block-detail__plain' }, value));
}

/** The record, only when there is one (D20): its mark and name, then 실행 시간 and, for a tap 완료, 계획 대비, as iOS. */
function recordCard(record, planMinutes) {
  if (!record) return null;
  return h('div', { class: 'block-detail__card' },
    h('div', { class: 'block-detail__row' }, h('span', { class: 'block-detail__state' }, recordIcon(record.status, 20), STATE_NAMES[record.status])),
    recordRows(record, planMinutes).map(([name, value]) => detailRow(name, value)));
}

/**
 * The time editor in place of 날짜 and 계획 시간, as iOS's: 날짜, 시작 (종료 follows it) and 종료 on quarter hours, and
 * 바뀔 시간, with `place` under them. `from` is the block's times now; 저장 waits for others (`setSave`).
 */
function timeCard(edit, api, from, setSave, place = null) {
  const preview = h('div', { class: 'preview' });
  const update = () => {
    const times = draftTimes(edit.when);
    preview.replaceChildren(...(times ? [detailRow('바뀔 시간', changeText(times))] : []));
    setSave(Boolean(times) && (times.start !== from.start || times.end !== from.end));
  };
  const card = h('div', { class: 'block-detail__card' },
    field('날짜', dateInput({ value: edit.when.day, onChange: (day) => { edit.when = { ...edit.when, day }; update(); } })),
    h('div', { class: 'pair' },
      // 종료 moves with 시작, so the editor is drawn again to show where it went.
      field('시작', timeSelect({ value: edit.when.start, onChange: (m) => { edit.when = moveStart(edit.when, m); api.refresh(); } })),
      field('종료', timeSelect({ value: edit.when.end, onChange: (m) => { edit.when = { ...edit.when, end: m }; update(); } }))),
    preview, place);
  update();
  return card;
}

/**
 * 저장 of a new time, as iOS's saveTime and confirmTimeChange: `change(shown)` gives a refusal, which an alert tells
 * and the editor stays; { review }, which is asked about first (겹치는 시간이 있어요); or the write. `stale()` is
 * whether the block changed elsewhere since the editor opened. Saved, the detail closes with no notice.
 */
async function saveTime({ change, stale, undo, summary, setSaving }) {
  const failed = (text) => { tell('시간을 바꾸지 못했어요', text); return false; };
  if (stale()) return failed('그사이 일정이 바뀌었어요. 상세를 다시 열어 주세요.');
  let out = change(null);
  if (out.refusal) return failed(out.refusal);
  if (out.review) {
    const shown = out.review;
    if (!(await ask({ title: '겹치는 시간이 있어요', text: overlapText(shown), confirm: '이대로 바꾸기', cancel: '돌아가기' }))) return false;
    if (stale()) return failed('그사이 일정이 바뀌었어요. 상세를 다시 열어 주세요.');
    out = change(shown);
    if (out.refusal) return failed(out.refusal);
  }
  setSaving(true);
  try {
    await store.write(out.patch, { undo, log: { kind: 'schedule', summary } });
  } catch (err) {
    console.error(err);
    setSaving(false);
    return failed('시간을 바꾸지 못했어요. 다시 시도해 주세요.');
  }
  setSaving(false);
  return true;
}

/**
 * A 메모's 일정 상세, as iOS's ScheduleBlockDetailView draws one: its head; 날짜, which a tap turns into 시작 and 종료 with
 * 취소 and 저장 in the toolbar (M10); and 메모 지우기. One thing is edited at a time. Saving the dates and deleting close
 * it, and nothing in it shows a notice, as on iOS; a failed write says so in iOS's alert (D29).
 */
function openMemoDetail(id) {
  const edit = { name: null, refusal: null, when: null, saving: false }; // when: the 시작 and 종료 picked, while 날짜 is open
  let opened = null; // the dates as the editor opened on them
  let saving = false;
  openSheet({
    title: '일정 상세',
    render(body, close, api) {
      const memo = store.data.memos.find((m) => m.id === id);
      if (!memo) { close(); return; }
      const write = (next, undo) => store.write({ put: { memos: [next] } }, { undo, log: { kind: 'schedule', summary: '메모 변경 완료' } });
      const renaming = edit.name != null;
      const setSave = detailBar(api, edit, saving, () => saveDates(close, api));
      const dates = edit.when;
      let when;
      if (dates) {
        const differs = () => dates.start !== memo.start || dates.end !== memo.end;
        // 종료 never comes before 시작, as iOS's pickers keep it.
        const last = dateInput({ value: dates.end, min: dates.start, onChange: (v) => {
          if (!v) return;
          dates.end = v < dates.start ? dates.start : v;
          last.value = dates.end;
          setSave(differs());
        } });
        const first = dateInput({ value: dates.start, onChange: (v) => {
          if (!v) return;
          dates.start = v;
          if (dates.end < v) dates.end = v;
          Object.assign(last, { min: v, value: dates.end });
          setSave(differs());
        } });
        when = h('div', { class: 'block-detail__card' }, h('div', { class: 'pair' }, field('시작', first), field('종료', last)));
        setSave(differs());
      } else {
        when = h('div', { class: 'block-detail__card' }, detailRow('날짜', dateText(memo),
          () => { edit.when = { start: memo.start, end: memo.end }; opened = { ...edit.when }; edit.name = null; edit.refusal = null; api.refresh(); },
          '눌러서 날짜를 바꿀 수 있어요', renaming));
      }
      body.append(h('div', { class: 'block-detail' },
        detailHead(edit, api, { title: memo.title, category: memo.category, kind: '메모', icon: 'memo', empty: '메모 제목을 입력해 주세요.',
          rename: (title) => write({ ...memo, title }, '메모 이름 바꾸기'), pick: (key) => write({ ...memo, category: key }, '메모 카테고리 바꾸기') }),
        when,
        dates ? null : button('메모 지우기', async () => {
          if (!(await ask({ title: '이 메모를 지울까요?', confirm: '메모 지우기', cancel: '돌아가기', danger: true }))) return;
          try {
            await store.write({ remove: { memos: [id] } }, { undo: '메모 삭제', log: { kind: 'schedule', summary: '메모 삭제 완료' } });
          } catch (err) {
            console.error(err);
            tell('메모를 지우지 못했어요', '메모가 바뀌었을 수 있어요. 캘린더를 다시 불러온 뒤 시도해 주세요.');
            return;
          }
          close();
        }, { kind: 'danger', wide: true, disabled: renaming })));
    },
  });

  async function saveDates(close, api) {
    if (saving) return;
    const memo = store.data.memos.find((m) => m.id === id);
    if (!memo || memo.start !== opened.start || memo.end !== opened.end) {
      tell('날짜를 바꾸지 못했어요', '그사이 메모가 바뀌었어요. 상세를 다시 열어 주세요.');
      return;
    }
    saving = true;
    api.refresh();
    try {
      await store.write({ put: { memos: [{ ...memo, ...edit.when }] } }, { undo: '메모 날짜 바꾸기', log: { kind: 'schedule', summary: '메모 변경 완료' } });
    } catch (err) {
      console.error(err);
      saving = false;
      api.refresh();
      tell('날짜를 바꾸지 못했어요', '날짜를 바꾸지 못했어요. 다시 시도해 주세요.');
      return;
    }
    saving = false;
    edit.when = null;
    close();
  }
}

/**
 * An 일정's 일정 상세, as iOS's ScheduleBlockDetailView draws one: its head, its 카테고리 its project's while it is in
 * one (D5); 날짜, 계획 시간 and 장소, where a tap on the time opens 날짜, 시작 and 종료 with 바뀔 시간 and the toolbar's
 * 취소 and 저장 while the 일정 has not started and has no record; the record, when there is one; and 계획 취소. A new
 * time leaves the plans under it where they are (D12). Saving and 계획 취소 close it with no notice (D16).
 */
function openEventDetail(id) {
  if (!store.find('events', id)) return;
  const edit = { name: null, refusal: null, when: null, saving: false }; // when: the time draft, while the editor is open
  let opened = null; // the 일정's times as the editor opened on them, so a change made in another tab is caught
  let saving = false;
  openSheet({
    title: '일정 상세',
    render(body, close, api) {
      const event = store.data.events.find((e) => e.id === id);
      if (!event) { close(); return; }
      const record = store.data.records.find((r) => r.id === recordId({ kind: 'event', id }));
      const write = (next, undo) => store.write({ put: { events: [next] } }, { undo, log: { kind: 'schedule', summary: '일정 변경 완료' } });
      const renaming = edit.name != null;
      const setSave = detailBar(api, edit, saving, () => saveTime({
        change: (shown) => timeChange(store.data, store.find('events', id), draftTimes(edit.when), nowStamp(), shown),
        stale: () => { const current = store.find('events', id); return current?.start !== opened.start || current?.end !== opened.end; },
        undo: '일정 변경', summary: '일정 변경 완료',
        setSaving: (on) => { saving = on; api.refresh(); },
      }).then((saved) => { if (saved === true) { edit.when = null; close(); } }));
      const place = event.location ? detailRow('장소', event.location) : null;
      const open = canChangeTime(event, record, nowStamp())
        ? () => { edit.when = timeDraft(event); opened = { start: event.start, end: event.end }; edit.name = null; edit.refusal = null; api.refresh(); }
        : null;
      const when = edit.when ? timeCard(edit, api, event, setSave, place) : h('div', { class: 'block-detail__card' },
        detailRow('날짜', dateText(event), open, '눌러서 시간을 바꿀 수 있어요', renaming),
        detailRow('계획 시간', `${clock(parseStamp(event.start).minute)}–${clock(parseStamp(event.end).minute)}`, open, '눌러서 시간을 바꿀 수 있어요', renaming),
        place);
      const cancel = edit.when ? null : button('계획 취소', async () => {
        if (!(await ask({ title: '이 계획을 취소할까요?', text: '실행 기록과 원래 계획은 남아요.', confirm: '계획 취소', cancel: '돌아가기', danger: true }))) return;
        try {
          const out = deleteEvent(store.data, id, nowStamp());
          await store.write(out.patch, { undo: '일정 삭제', log: { kind: 'schedule', summary: `일정 삭제 완료${out.restored.length ? `, 계획 ${out.restored.length}개 복원` : ''}` } });
        } catch (err) {
          console.error(err);
          tell('계획을 취소하지 못했어요', CHANGED);
          return;
        }
        close();
      }, { kind: 'danger', wide: true, disabled: renaming });
      cancel?.setAttribute('aria-description', '계획만 취소하고 실행 기록은 남아요');
      const { category, locked } = eventCategory(store.data, event);
      body.append(h('div', { class: 'block-detail' },
        detailHead(edit, api, { title: event.title, category, kind: '일정', icon: 'pin', empty: '할 일 제목을 입력해 주세요.',
          rename: (title) => write({ ...event, title }, '일정 이름 바꾸기'),
          pick: locked ? null : (key) => write({ ...event, category: key }, '일정 카테고리 바꾸기') }),
        when, recordCard(record, weekMinute(event.start.slice(0, 10), event.end) - parseStamp(event.start).minute), cancel));
    },
  });
}

/**
 * A plan's 일정 상세, the same screen as an 일정's (D17–D26): its 할 일 or 루틴's name, which a rename changes on every
 * block of it, and its kind and 카테고리, which a pick changes on the 할 일 or 루틴 unless a project decides it; 날짜 and
 * 계획 시간, whose editor moves the plan before it starts while it has no record, any length, and pins it there;
 * Marune에게 다시 맡기기 for a plan Marune made that the user moved; the record; and 계획 취소 for any planned plan,
 * past or recorded too. Each closes it with no notice.
 */
export function openPlanBlock(id) {
  if (!findPlan(store.data, id)) return;
  const edit = { name: null, refusal: null, when: null, saving: false };
  let opened = null; // the plan's times as the editor opened on them
  let saving = false;
  const timesOf = ({ doc, plan }) => { const date = dayKey(doc.week, plan.day); return { start: stamp(date, plan.start), end: stamp(date, plan.end) }; };
  openSheet({
    title: '일정 상세',
    render(body, close, api) {
      const found = findPlan(store.data, id);
      if (!found) { close(); return; }
      const { doc, plan } = found;
      const data = store.data;
      const info = planDetail(data, doc, plan, nowStamp());
      const times = timesOf(found);
      const record = data.records.find((r) => r.id === recordId({ kind: 'block', id }));
      const owner = info.owner && (info.owner.kind === 'task' ? data.tasks.find((t) => t.id === info.owner.key) : data.routines.find((r) => r.key === info.owner.key));
      const word = info.owner?.kind === 'routine' ? '루틴' : '할 일';
      const writeOwner = (next, undo) => store.write({ put: { [info.owner.kind === 'task' ? 'tasks' : 'routines']: [next] } },
        { undo, log: { kind: 'baseline', summary: said(next.title, word, '수정') } });
      const renaming = edit.name != null;
      const setSave = detailBar(api, edit, saving, () => saveTime({
        change: (shown) => movePlan(store.data, id, draftTimes(edit.when), nowStamp(), shown),
        stale: () => {
          const current = findPlan(store.data, id);
          if (!current || current.plan.state !== 'planned') return true;
          const at = timesOf(current);
          return at.start !== opened.start || at.end !== opened.end;
        },
        undo: '계획 옮기기', summary: '계획 이동 완료',
        setSaving: (on) => { saving = on; api.refresh(); },
      }).then((saved) => { if (saved === true) { edit.when = null; close(); } }));
      const open = info.canMove
        ? () => { edit.when = timeDraft(times); opened = { ...times }; edit.name = null; edit.refusal = null; api.refresh(); }
        : null;
      const when = edit.when ? timeCard(edit, api, times, setSave) : h('div', { class: 'block-detail__card' },
        detailRow('날짜', dateText(times), open, '눌러서 시간을 바꿀 수 있어요', renaming),
        detailRow('계획 시간', `${clock(plan.start)}–${clock(plan.end % DAY)}`, open, '눌러서 시간을 바꿀 수 있어요', renaming));
      const release = info.pinnedAhead && !edit.when ? button('Marune에게 다시 맡기기', async () => {
        const current = findPlan(store.data, id);
        try {
          if (!current) throw new Error('plan gone');
          const plans = current.doc.plans.map((p) => (p.id === id ? { ...p, pinned: false } : p));
          await store.write({ put: { weeks: [{ ...current.doc, plans }] } }, { undo: '다시 맡기기', log: { kind: 'schedule', summary: '계획 1개 시간 고정 해제' } });
        } catch (err) {
          console.error(err);
          tell('문제가 생겼어요', CHANGED);
          return;
        }
        close();
      }, { kind: 'quiet', wide: true, disabled: renaming }) : null;
      const cancel = info.canCancel && !edit.when ? button('계획 취소', async () => {
        if (!(await ask({ title: '이 계획을 취소할까요?', text: '실행 기록과 원래 계획은 남아요.', confirm: '계획 취소', cancel: '돌아가기', danger: true }))) return;
        const current = findPlan(store.data, id);
        try {
          if (!current || current.plan.state !== 'planned') throw new Error('plan changed');
          const plans = current.doc.plans.map((p) => (p.id === id ? { ...p, state: 'cancelled' } : p));
          await store.write({ put: { weeks: [{ ...current.doc, plans }] } }, { undo: '계획 취소', log: { kind: 'schedule', summary: '계획 1개 취소' } });
        } catch (err) {
          console.error(err);
          tell('계획을 취소하지 못했어요', CHANGED);
          return;
        }
        close();
      }, { kind: 'danger', wide: true, disabled: renaming }) : null;
      cancel?.setAttribute('aria-description', '계획만 취소하고 실행 기록은 남아요');
      body.append(h('div', { class: 'block-detail' },
        detailHead(edit, api, {
          title: itemOf(data, plan.item)?.item.title ?? '계획', category: info.category, kind: info.kind, icon: info.icon,
          empty: info.owner?.kind === 'routine' ? '루틴 제목을 입력해 주세요.' : '할 일 제목을 입력해 주세요.',
          rename: owner ? (title) => writeOwner({ ...owner, title }, `${word} 이름 바꾸기`) : null,
          pick: owner && !info.locked ? (key) => writeOwner({ ...owner, category: key }, `${word} 카테고리 바꾸기`) : null,
        }),
        when, release, recordCard(record, plan.end - plan.start), cancel));
    },
  });
}
