// 관리 › 평소 시간표, iOS's 보통 주 (UsualWeekEditorView.swift, UsualWeekSlotSheet.swift): the usual week on seven
// columns, the hours it gives each 카테고리, 자유, 꼭 쉬는 시간, and 완충, and a sheet for each slot. A tap on empty
// time adds a slot there, a tap on a slot opens it. A change of a slot asks 이번 주부터 or 다음 주부터, and one from
// 이번 주부터 fills the rest of this week again in the same write.

import { itemOf, newId } from '../../core/model.js';
import { DAY, DAY_NAMES, addDays, dateKey, duration, mondayOf, nowIn } from '../../core/time.js';
import { deleteSlot, inForceNextWeek, saveSlot, slotChoices, slotsOn } from '../../core/usual.js';
import { refillWeek } from '../../core/week.js';
import { now } from '../clock.js';
import { toggle } from '../manage/common.js';
import { openAdd } from '../shell.js';
import { store } from '../store.js';
import { track } from '../track.js';
import { button, daysPicker, durationText, errorLine, field, h, openSheet, segmented, timeSelect } from '../ui.js';
import { ensureWeek } from '../weeks.js';
import { emptySlot, gridLayout, itemColor, totals } from './logic/usual-grid.js';
import { canSave, changesAvailability, changesSlot, draftOf, endsAfterMidnight, keepFreeTime, newDraft, pick, shapeOf, windowsText } from './logic/usual-slot.js';

const HOUR = 44;
const REFUSED = {
  overlapsAnotherSlot: '다른 칸과 겹쳐요.',
  endsAfterMidnight: '자정을 넘길 수 없어요.',
  targetUnavailable: '고를 수 없는 항목이에요.',
  endsBeforeTheChange: '다음 주에는 없는 칸이에요.',
  slotNotFound: '이미 지워진 칸이에요.',
};
const FAILED = '저장하지 못했어요. 다시 시도해 주세요.';

const todayKey = () => dateKey(now());

export function openUsualWeek({ onClose = null, showAddSlot = false } = {}) {
  // The week shown: the 보통 주 in force today, or next Monday's while a change from 다음 주부터 waits for it.
  const state = { shown: 'current', dirty: false };
  const sheet = openSheet({
    title: '평소 시간표', full: true, className: 'sheet--usual',
    onAdd: () => openAdd(),
    onClose: async () => {
      off();
      onClose?.();
      if (!state.dirty) return;
      try {
        await store.write({}, { log: { kind: 'baseline', summary: '평소 시간표 변경' } });
        track('app_week_saved');
      } catch {
        // The slots are saved; only this line of 변경 기록 is lost.
      }
    },
    render(body) {
      const data = store.data;
      const today = todayKey();
      const nextMonday = addDays(mondayOf(today), 7);
      const current = slotsOn(data.slots, today), next = slotsOn(data.slots, nextMonday);
      const ids = (slots) => slots.map((s) => s.id).sort().join('\n');
      const differs = ids(current) !== ids(next);
      if (!differs) state.shown = 'current';
      const shownNext = state.shown === 'next';
      const slots = shownNext ? next : current;
      const layout = gridLayout(data, slots, shownNext ? nextMonday : today);
      body.append(h('div', { class: 'uw' },
        differs ? segmented({ options: [['current', '이번 주'], ['next', '다음 주']], value: state.shown, label: '주',
          onChange: (v) => { state.shown = v; sheet.refresh(); } }) : null,
        // The first-run guide's step (coach.js), which iOS does not have.
        showAddSlot ? button('시간 칸 추가', () => openSlot(newDraft((now().getDay() + 6) % 7, 18 * 60, 60)), { coachTarget: true, kind: 'quiet' }) : null,
        grid(layout, (slot) => openSlot(draftOf(store.data, slot)), (day, start, length) => openSlot(newDraft(day, start, length))),
        totalsCard(data, slots)));
    },
  });
  const off = store.subscribe(() => sheet.refresh());
  return sheet;

  function finish(when) {
    state.dirty = true;
    if (when === 'nextWeek') state.shown = 'next';
    sheet.refresh();
  }

  /** One slot's sheet: 항목, the days, start, and length, what its kind takes, the item's 할 수 있는 시간, and 칸 지우기. */
  function openSlot(start) {
    let draft = start;
    let showsTravel = draft.travelBefore > 0 || draft.travelAfter > 0;
    let working = false;
    let message = null;
    const original = draft.original;
    const kept = original ? itemOf(store.data, original.item) : null;
    const title = !original ? '새 칸' : original.free ? '자유' : original.buffer ? '완충' : kept?.item.title ?? '없는 항목';
    openSheet({
      title,
      className: 'uw-slot-sheet',
      render(body, close, api) {
        const data = store.data;
        const what = draft.what;
        const error = errorLine();
        const save = button(working ? '저장하는 중…' : '저장', () => requestSave(close, api), { kind: 'primary', wide: true });
        const sync = () => {
          save.disabled = working || !canSave(store.data, draft);
          error.show(message ?? (endsAfterMidnight(draft) ? '자정을 넘길 수 없어요.' : null));
        };
        // A refusal says what went wrong with the draft as it was, so a change clears it.
        const update = (next, rebuild = false) => {
          draft = next;
          message = null;
          if (rebuild) api.refresh(); else sync();
        };
        const refocus = (selector) => body.querySelector(selector)?.focus({ preventScroll: true });

        const owner = what?.kind === 'item' ? itemOf(data, what.key) : null;
        const color = what?.kind === 'item' ? itemColor(data, what.key) : null;
        const choices = slotChoices(data, original?.item ?? null);
        const value = what == null ? '' : what.kind === 'item' ? `item:${what.key}` : what.kind;
        const listed = [...choices.routines, ...choices.projects, ...choices.tasks].some((c) => `item:${c.key}` === value);
        const group = (label, items) => (items.length ? h('optgroup', { label }, items.map((c) => h('option', {
          value: `item:${c.key}`, selected: `item:${c.key}` === value }, c.project ? `${c.title} · ${c.project}` : c.title))) : null);
        const menu = h('select', {
          class: `uw-what__select${what == null ? ' is-empty' : ''}`, 'aria-label': '항목', data: { focus: 'what' },
          onchange: (e) => {
            const v = e.target.value;
            update(pick(store.data, draft, v === 'free' || v === 'buffer' ? { kind: v } : { kind: 'item', key: v.slice(5) }), true);
            refocus('[data-focus="what"]');
          },
        },
        what == null ? h('option', { value: '', selected: true, disabled: true }, '고르기') : null,
        what?.kind === 'item' && !listed ? h('option', { value, selected: true }, '없는 항목') : null,
        group('루틴', choices.routines), group('프로젝트', choices.projects), group('할 일', choices.tasks),
        h('option', { value: 'free', selected: value === 'free' }, '자유'),
        h('option', { value: 'buffer', selected: value === 'buffer' }, '완충'));

        const form = h('div', { class: 'uw-form' },
          h('label', { class: 'uw-card uw-what' }, h('span', { class: 'uw-what__label' }, '항목'),
            color ? h('span', { class: 'uw-what__swatch', style: { background: color }, 'aria-hidden': 'true' }) : null, menu),
          h('div', { class: 'uw-card uw-when' },
            daysPicker({ value: draft.days, onChange: (days) => update({ ...draft, days }) }),
            h('div', { class: 'pair' },
              field('시작', timeSelect({ value: draft.start, onChange: (m) => update({ ...draft, start: m }) })),
              field('길이', lengthSelect(draft.length, 15, 12 * 60 + 45, (m) => update({ ...draft, length: m }))))));

        if (what?.kind === 'item') {
          // A routine keeps its one length, so it is never shortened (P64 is not ported).
          const routine = owner?.kind === 'routine';
          // Turning travel off clears both lengths, as the 보호 일정 editor's switch does.
          const travel = toggle('이동 시간 정하기', showsTravel, (on) => {
            showsTravel = on;
            update(on ? draft : { ...draft, travelBefore: 0, travelAfter: 0 }, true);
            refocus('[data-focus="travel"]');
          });
          travel.dataset.focus = 'travel';
          form.append(h('div', { class: 'uw-card uw-item' },
            routine ? h('p', { class: 'note' }, '루틴은 한 번 할 시간만큼 배치해요.')
              : segmented({ options: [[false, '고정'], [true, '줄여도 됨']], value: draft.shortenable, label: '줄이기',
                onChange: (v) => update({ ...draft, shortenable: v }) }),
            h('hr', { class: 'uw-rule' }),
            travel,
            showsTravel ? h('div', { class: 'pair' },
              field('가기 전 이동', lengthSelect(draft.travelBefore, 0, 4 * 60 + 45, (m) => update({ ...draft, travelBefore: m }))),
              field('끝난 뒤 이동', lengthSelect(draft.travelAfter, 0, 4 * 60 + 45, (m) => update({ ...draft, travelAfter: m })))) : null));
        }
        if (what?.kind === 'free') {
          form.append(h('div', { class: 'uw-card uw-choice' }, h('p', { class: 'uw-caption' }, '꼭 쉬는 시간'),
            segmented({ options: [[true, '전부'], [false, '없음']], value: draft.keepsFreeTime, label: '꼭 쉬는 시간',
              onChange: (on) => update(keepFreeTime(draft, on)) })));
        }
        if (owner?.kind === 'routine' || owner?.kind === 'project') {
          const options = [['usualSlots', '평소 칸만'], ['anytime', '언제든']];
          if (draft.stored?.kind === 'windows') options.push(['windows', '직접 정한 시간']);
          const choice = draft.availability?.kind ?? 'usualSlots';
          form.append(h('div', { class: 'uw-card uw-choice', data: { focus: 'availability' } }, h('p', { class: 'uw-caption' }, '할 수 있는 시간'),
            segmented({ options, value: choice, label: '할 수 있는 시간', onChange: (v) => {
              update({ ...draft, availability: v === 'windows' ? draft.stored : { kind: v } }, true);
              refocus('[data-focus="availability"] [aria-checked="true"]');
            } }),
            choice === 'windows' ? h('p', { class: 'uw-caption uw-windows' }, windowsText(draft.availability)) : null));
        }
        form.append(error, save);
        if (original) {
          form.append(h('button', {
            type: 'button', class: 'btn btn--plain btn--wide uw-delete', disabled: working, onclick: () => askDelete(close, api),
          }, '칸 지우기'));
        }
        body.append(form);
        sync();
      },
    });

    /** A change of the slot asks when it starts; a change of the 할 수 있는 시간 alone is saved at once. */
    async function requestSave(close, api) {
      if (working || !canSave(store.data, draft)) return;
      if (!changesSlot(store.data, draft)) return perform(close, api, null);
      const options = [['thisWeek', '이번 주부터']];
      if (inForceNextWeek(original, todayKey())) options.push(['nextWeek', '다음 주부터']);
      const when = await choose('언제부터 바꿀까요?', options);
      if (when) perform(close, api, when);
    }

    async function askDelete(close, api) {
      if (working) return;
      const options = [['thisWeek', '이번 주부터 지우기']];
      if (inForceNextWeek(original, todayKey())) options.push(['nextWeek', '다음 주부터 지우기']);
      const when = await choose('이 칸을 지울까요?', options, { danger: true });
      if (when) perform(close, api, when, true);
    }

    async function perform(close, api, when, deleting = false) {
      if (working) return;
      working = true;
      message = null;
      api.refresh();
      let refused;
      try {
        refused = await write(draft, when, deleting);
      } catch {
        refused = 'failed';
      }
      working = false;
      if (!refused) {
        close();
        finish(when);
        return;
      }
      message = REFUSED[refused] ?? FAILED;
      api.refresh();
    }
  }
}

/**
 * Writes the slot from `when` (null: only the 할 수 있는 시간), or takes it out, with this week filled again from
 * 이번 주부터 and the item's 할 수 있는 시간, in one write. Returns what refused it, or null.
 */
async function write(draft, when, deleting) {
  // A write that meets a change made meanwhile is not made; it is worked out again on what is there now.
  for (let attempt = 0; attempt < 3; attempt++) {
    const data = store.data;
    const today = todayKey();
    const put = {}, remove = {};
    let thisWeek = false;
    if (when) {
      const out = deleting ? deleteSlot(data, draft.original.id, { when, today })
        : saveSlot(data, shapeOf(data, draft), { replacing: draft.original?.id ?? null, when, today, id: newId('s') });
      if (out?.error) return out.error;
      if (out) {
        if (out.put.length) put.slots = out.put;
        if (out.remove?.length) remove.slots = out.remove;
        thisWeek = out.thisWeek;
      }
    }
    if (!deleting && changesAvailability(data, draft)) {
      const owner = itemOf(data, draft.what.key);
      put[owner.kind === 'routine' ? 'routines' : 'projects'] = [{ ...owner.item, availability: draft.availability }];
    }
    const week = mondayOf(today);
    const doc = thisWeek ? data.weeks.find((w) => w.week === week) : null;
    if (doc) {
      const changed = new Map((put.slots ?? []).map((s) => [s.id, s]));
      const slots = data.slots.filter((s) => !(remove.slots ?? []).includes(s.id)).map((s) => changed.get(s.id) ?? s);
      for (const s of changed.values()) if (!data.slots.some((x) => x.id === s.id)) slots.push(s);
      put.weeks = [refillWeek({ ...data, slots }, doc, nowIn(week, now()))];
    }
    if (!Object.keys(put).length && !Object.keys(remove).length) return null;
    await store.write({ put, remove }, { expectedData: data });
    const written = Object.entries(put).every(([c, docs]) => docs.every((d) => store.find(c, d.key ?? d.id ?? d.week) === d))
      && Object.entries(remove).every(([c, gone]) => gone.every((id) => !store.find(c, id)));
    if (!written) continue;
    // This week had no stamp yet: it takes one from the slots now in force, as each return to the app would.
    if (thisWeek && !doc) await ensureWeek(week);
    return null;
  }
  return 'failed';
}

/** iOS's confirmationDialog: the question over its choices and 취소. Resolves the choice, or null. */
function choose(title, options, { danger = false } = {}) {
  return new Promise((resolve) => {
    let chosen = null;
    openSheet({
      title,
      onClose: () => resolve(chosen),
      render(body, close) {
        body.append(h('div', { class: 'actions' },
          options.map(([value, label]) => button(label, () => { chosen = value; close(); }, { kind: danger ? 'danger' : 'quiet', wide: true })),
          button('취소', () => close(), { kind: 'quiet', wide: true })));
      },
    });
  });
}

/** A length by the quarter hour from `min` to `max`, keeping one off the quarter hour that the slot already has. */
function lengthSelect(value, min, max, onChange) {
  const lengths = new Set([value]);
  for (let m = min; m <= max; m += 15) lengths.add(m);
  return h('select', { class: 'select', onchange: (e) => onChange(Number(e.target.value)) },
    [...lengths].sort((a, b) => a - b).map((m) => h('option', { value: String(m), selected: m === value }, durationText(m))));
}

/** iOS's lock.fill, in the color of the text around it. */
function lock(size) {
  const ns = 'http://www.w3.org/2000/svg';
  const node = document.createElementNS(ns, 'svg');
  for (const [k, v] of Object.entries({ viewBox: '0 0 24 24', width: size, height: size, 'aria-hidden': 'true', class: 'uw-lock' })) node.setAttribute(k, v);
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('fill-rule', 'evenodd');
  path.setAttribute('d', 'M7 10V7a5 5 0 0 1 10 0v3h.5A2.5 2.5 0 0 1 20 12.5v7a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 19.5v-7A2.5 2.5 0 0 1 6.5 10Zm2.5 0h5V7a2.5 2.5 0 0 0-5 0Z');
  node.append(path);
  return node;
}

/** Seven columns, Monday first, of 44px hours from the layout's first hour, with even hours on the rail. */
function grid(layout, onSlot, onEmpty) {
  const y = (m) => ((m - layout.firstMinute) / 60) * HOUR;
  const hours = [];
  for (let hr = Math.floor((layout.firstMinute + 119) / 120) * 2; hr < 24; hr += 2) hours.push(hr);
  const face = (block) => {
    const top = Math.max(block.start, layout.firstMinute);
    const visible = y(block.end) - y(top);
    const style = { top: `${y(top) + 1}px`, height: `${Math.max(3, visible - 2)}px` };
    const tall = visible >= 15;
    const { look } = block;
    if (look.kind === 'frame') {
      return h('div', { class: 'uw-block uw-block--frame', 'aria-hidden': 'true', style: { ...style, background: look.fill } },
        tall ? h('span', null, block.title) : null);
    }
    const text = look.kind === 'free' && look.keepsFreeTime ? [lock(9), ' 자유'] : block.title;
    return h('button', {
      type: 'button', 'aria-label': block.label, onclick: () => onSlot(block.slot),
      class: `uw-block uw-block--${look.kind}${look.dark ? ' is-dark' : ''}${look.keepsFreeTime ? ' is-kept' : ''}`,
      style: { ...style, background: look.kind === 'item' ? look.fill : null },
    }, tall ? h('span', null, text) : null);
  };
  const column = ({ day, blocks }) => {
    const node = h('div', { class: 'uw-grid__day', role: 'group', 'aria-label': DAY_NAMES[day] }, blocks.map(face));
    // Empty time takes a slot there; a 보호 일정 lets the tap through, and takes none.
    node.addEventListener('click', (e) => {
      if (e.target !== node) return;
      const at = emptySlot(blocks, layout.firstMinute, ((e.clientY - node.getBoundingClientRect().top) / HOUR) * 60);
      if (at) onEmpty(day, at.start, at.length);
    });
    return node;
  };
  return h('div', { class: 'uw-card uw-grid' },
    h('div', { class: 'uw-grid__heads', 'aria-hidden': 'true' }, h('span'), layout.days.map(({ day }) => h('span', null, DAY_NAMES[day][0]))),
    h('div', { class: 'uw-grid__body', style: { height: `${y(DAY)}px` } },
      hours.map((hr) => h('i', { class: 'uw-grid__line', style: { top: `${y(hr * 60)}px` } })),
      h('div', { class: 'uw-grid__rail', 'aria-hidden': 'true' },
        hours.map((hr) => h('span', { class: 'uw-grid__hour', style: { top: `${y(hr * 60) - 7}px` } }, String(hr)))),
      layout.days.map(column)));
}

/** The hours of the shown week by 카테고리, then 자유, 꼭 쉬는 시간, and 완충, each on a bar against the longest. */
function totalsCard(data, slots) {
  const rows = totals(data, slots);
  const longest = Math.max(1, ...rows.map((r) => r.minutes));
  const bar = (swatch) => (swatch.kind === 'color' ? swatch.color : swatch.kind === 'buffer' ? 'var(--secondary)' : 'var(--slate)');
  return h('div', { class: 'uw-card uw-totals' }, rows.map((r) => h('div', { class: 'uw-total', data: { total: r.title } },
    h('span', { class: `uw-swatch uw-swatch--${r.swatch.kind}`, style: { background: r.swatch.color }, 'aria-hidden': 'true' },
      r.swatch.kind === 'keptFree' ? lock(6) : null),
    h('span', { class: 'uw-total__name' }, r.title),
    h('span', { class: 'uw-total__track', 'aria-hidden': 'true' }, h('i', { style: { width: `${(r.minutes / longest) * 100}%`, background: bar(r.swatch) } })),
    h('span', { class: 'uw-total__time' }, duration(r.minutes)))));
}
