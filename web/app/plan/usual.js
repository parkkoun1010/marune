// The 보통 주 editor: the user's usual week as slots on seven days (one at a time on a phone). A slot points to a
// routine or a project, or is 자유 (with its 꼭 쉬는 시간) or 완충. Edits apply to weeks stamped later; Plan offers
// 이번 주 다시 채우기 for the week already stamped.

import { itemOf, newId, slotKind, topCategory } from '../../core/model.js';
import { DAY, DAY_NAMES, clock, mondayOf } from '../../core/time.js';
import { usualChanged } from '../../core/week.js';
import { now } from '../clock.js';
import { timeGrid } from '../grid.js';
import { categoryLook, daysText, lifeDraft, lifeOf, lifeProblem, windowRows } from '../manage/logic.js';
import { openItem, replaySetupGuide } from '../shell.js';
import { store } from '../store.js';
import { track } from '../track.js';
import { ask, button, daysPicker, durationText, errorLine, field, h, openSheet, over, segmented, textInput, timeSelect, toast } from '../ui.js';
import { ensureWeek } from '../weeks.js';

const wide = matchMedia('(min-width: 900px)');

/** Routines and projects a slot can point to, with their color. */
function targets(data) {
  const color = (cat) => data.categories.find((c) => c.key === topCategory(data, cat))?.color ?? null;
  return [
    ...data.routines.filter((r) => !r.archived).map((r) => ({ key: r.key, title: r.title, kind: 'routine', minutes: r.minutes, color: color(r.category), category: topCategory(data, r.category) })),
    ...data.projects.filter((p) => !p.archived && p.status !== 'done').map((p) => ({ key: p.key, title: p.title, kind: 'project', minutes: null, color: color(p.category), category: topCategory(data, p.category) })),
  ];
}

/** Fixed 보호 일정 as day spans, a block past midnight going on into the next day. */
function lifeSpans(data) {
  const out = [];
  for (const f of data.life) {
    const item = { id: f.id, title: f.title, need: f.need, color: categoryLook(data, f.category).color };
    for (const d of f.days) {
      out.push({ ...item, day: d, start: f.start, end: Math.min(f.end, DAY) });
      if (f.end > DAY) out.push({ ...item, day: (d + 1) % 7, start: 0, end: f.end - DAY });
    }
  }
  return out;
}

function slotTitle(data, slot) {
  const kind = slotKind(slot);
  if (kind === 'free') return '자유';
  if (kind === 'buffer') return '완충';
  return targets(data).find((t) => t.key === slot.item)?.title ?? data.tasks.find((t) => t.id === slot.item)?.title ?? '없는 항목';
}

function sameSlot(a, b) {
  return a && b && a.start === b.start && a.end === b.end && slotKind(a) === slotKind(b)
    && a.days.length === b.days.length && a.days.every((day) => b.days.includes(day))
    && a.item === b.item && a.shortenable === b.shortenable && a.rest === b.rest;
}

export function openUsualWeek({ onClose, showAddSlot = false } = {}) {
  const today = now();
  const state = { day: (today.getDay() + 6) % 7, dirty: false, scrolled: false, reveal: null };
  const addSlot = () => openSlot(null, { day: state.day });
  const selectDay = (day) => { state.day = day; sheet.refresh(); };
  const sheet = openSheet({
    title: '일정 계획하기', full: true, closeLabel: '완료',
    onAdd: addSlot,
    headerActions: onClose ? [] : [button('설명 다시 보기', replaySetupGuide, { kind: 'plain', small: true })],
    onClose: async () => {
      off();
      onClose?.();
      if (!state.dirty) return;
      try {
        await store.write({}, { log: { kind: 'baseline', summary: '보통 주 변경' } });
        track('app_week_saved');
        const week = mondayOf(now());
        let filledNow = false;
        const doc = await ensureWeek(week, { onStamped: () => { filledNow = true; } });
        if (filledNow) toast('이번 주를 보통 주대로 채웠어요.');
        else if (doc && usualChanged(store.data, doc)) toast('Plan에서 이번 주를 다시 채울 수 있어요.');
      } catch {
        toast('이번 주 계획을 확인하지 못했어요. Plan에서 다시 확인해 주세요.');
      }
    },
    render(body) {
      const data = store.data;
      const isWide = wide.matches;
      const summary = totals(data);
      if (summary) body.append(summary);
      const strip = isWide ? null : h('div', { class: 'strip strip--plain', role: 'tablist', 'aria-label': '요일' },
        ...DAY_NAMES.map((name, d) => h('button', {
          type: 'button', role: 'tab', class: 'strip__day', 'aria-selected': String(d === state.day),
          onclick: () => selectDay(d),
        }, h('span', { class: 'strip__date' }, name[0]))));
      const tools = showAddSlot ? h('div', { class: 'usual-week-tools' },
        button('시간 칸 추가', addSlot, { coachTarget: true, kind: 'quiet' }), strip) : null;
      if (tools || strip) body.append(tools ?? strip);
      const days = isWide ? [0, 1, 2, 3, 4, 5, 6] : [state.day];
      const t = targets(data);
      const blocks = [];
      for (const f of lifeSpans(data)) {
        blocks.push({ ...f, kind: 'life', detail: `${clock(f.start)}–${clock(f.end)}`,
          onClick: () => openItem('life', f.id) });
      }
      for (const s of data.slots) {
        const kind = slotKind(s);
        for (const d of s.days) {
          const base = { day: d, start: s.start, end: s.end, detail: `${clock(s.start)}–${clock(s.end)}`, onClick: () => openSlot(s.id) };
          if (kind === 'item') {
            const target = t.find((x) => x.key === s.item);
            blocks.push({ ...base, kind: target?.kind === 'routine' ? 'routine' : 'project', title: `${slotTitle(data, s)}${s.shortenable ? ' (줄일 수 있음)' : ''}`, fill: over(target?.color ?? null, target?.kind === 'routine' ? 0.52 : 0.8) });
          } else if (kind === 'free') {
            const rest = Math.max(s.start, s.end - s.rest);
            if (rest > s.start) blocks.push({ ...base, end: rest, kind: 'free', title: '자유', detail: `${clock(s.start)}–${clock(rest)}` });
            if (s.end > rest) blocks.push({ ...base, start: rest, kind: 'rest', title: '보호 시간', detail: `${clock(rest)}–${clock(s.end)}` });
          } else {
            blocks.push({ ...base, kind: 'buffer', title: '완충' });
          }
        }
      }
      const grid = timeGrid({
        days, blocks,
        heads: isWide ? days.map((d) => ({ text: DAY_NAMES[d][0], selected: state.day === d, onClick: () => selectDay(d) })) : null,
        onEmpty: (d, minute) => openSlot(null, { day: d, start: minute }),
        label: '매주 반복하는 시간표',
      });
      body.append(grid);
      requestAnimationFrame(() => {
        if (!grid.isConnected) return;
        const scrollToMorning = !state.scrolled;
        const reveal = state.reveal;
        state.scrolled = true;
        const weekHead = grid.querySelector('.grid__heads');
        const toolsHeight = tools ? tools.offsetHeight : 0;
        if (weekHead && tools) weekHead.style.top = `${toolsHeight}px`;
        const headerHeight = tools
          ? toolsHeight + (weekHead?.offsetHeight ?? 0)
          : strip ? Math.max(0, strip.offsetHeight - 8) : (weekHead?.offsetHeight ?? 0);
        if (strip || tools) grid.style.setProperty('--grid-header-height', `${headerHeight}px`);
        if (!scrollToMorning && !reveal) return;
        const grid0 = grid.querySelector('.grid__body').getBoundingClientRect();
        const firstMinute = grid0.top - body.getBoundingClientRect().top + body.scrollTop;
        const perMinute = grid0.height / DAY;
        if (reveal) {
          state.reveal = null;
          const top = firstMinute + reveal.start * perMinute;
          const bottom = firstMinute + reveal.end * perMinute;
          if (top >= body.scrollTop + headerHeight && bottom <= body.scrollTop + body.clientHeight) return;
          body.scrollTop = Math.max(0, top - headerHeight - 16);
        } else {
          body.scrollTop = Math.max(0, firstMinute + 7 * 60 * perMinute - headerHeight - 8);
        }
      });
    },
  });
  const off = store.subscribe(() => sheet.refresh());
  return sheet;

  function openSlot(id, { day = state.day, start = 18 * 60 } = {}) {
    const data = store.data;
    const existing = id ? data.slots.find((s) => s.id === id) : null;
    const kind0 = existing ? slotKind(existing) : 'schedule';
    const first = targets(data)[0];
    const draft = existing ? structuredClone(existing) : {
      id: newId('s'), days: [day], start, end: Math.min(DAY, start + (first?.minutes ?? 60)),
      title: '', item: first?.key, shortenable: false, rest: 0,
    };
    let kind = kind0;
    let saving = false;
    const availabilityChoices = new Map();
    openSheet({
      title: existing ? '시간 칸 편집' : '새 칸',
      render(body, close, api) {
        const error = errorLine();
        const t = targets(store.data);
        const target = itemOf(store.data, draft.item);
        const length = draft.end - draft.start;
        const types = [['item', '활동'], ['free', '자유'], ['buffer', '완충']];
        if (!existing) types.unshift(['schedule', '반복 일정']);
        const form = h('div', { class: 'form' },
          h('div', { class: 'field' }, h('span', { class: 'field__label' }, '종류'),
            segmented({ options: types, value: kind, label: '종류', onChange: (v) => { kind = v; if (v === 'item' && !draft.item) draft.item = t[0]?.key; api.refresh(); } })),
          kind === 'schedule' ? field('일정 이름', textInput({ value: draft.title, max: 40, placeholder: '예: 월요 수업', onInput: (v) => { draft.title = v; } })) : null,
          kind === 'schedule' ? h('p', { class: 'note' }, '선택한 요일마다 반복하는 일정이에요.') : null);
        if (kind === 'item') {
          if (!t.length && !target) {
            form.append(h('div', { class: 'notice notice--stack' }, h('p', null, '이 칸에 넣을 루틴 또는 프로젝트 없음'),
              h('div', { class: 'actions actions--row' },
                button('루틴 만들기', () => { if (!openItem('routine')) error.show('관리에서 루틴을 추가할 수 있어요.'); }, { kind: 'quiet', small: true }),
                button('프로젝트 만들기', () => { if (!openItem('project')) error.show('관리에서 프로젝트를 추가할 수 있어요.'); }, { kind: 'quiet', small: true }))));
          } else {
            const select = h('select', { class: 'select', onchange: (e) => { draft.item = e.target.value; const tt = t.find((x) => x.key === draft.item); if (tt?.minutes) draft.end = Math.min(DAY, draft.start + tt.minutes); if (tt?.kind === 'routine') draft.shortenable = false; api.refresh(); } },
              target && !t.some((x) => x.key === draft.item) ? h('option', { value: draft.item, selected: true }, target.item.title) : null,
              h('optgroup', { label: '루틴' }, ...t.filter((x) => x.kind === 'routine').map((x) => h('option', { value: x.key, selected: x.key === draft.item }, x.title))),
              h('optgroup', { label: '프로젝트' }, ...t.filter((x) => x.kind === 'project').map((x) => h('option', { value: x.key, selected: x.key === draft.item }, x.title))));
            form.append(field('항목', select));
          }
        }
        form.append(
          field('요일', daysPicker({ value: draft.days, onChange: (v) => { draft.days = v; } })),
          h('div', { class: 'pair' },
            field('시작', timeSelect({ value: draft.start, onChange: (v) => { draft.end = Math.min(DAY, v + length); draft.start = v; api.refresh(); } })),
            field('끝', timeSelect({ value: draft.end, from: draft.start + 15, to: DAY, onChange: (v) => { draft.end = v; api.refresh(); } }))));
        if (kind === 'item' && target?.kind === 'project') {
          form.append(field('재계획에서 시간 조정', segmented({ options: [[false, '고정'], [true, '줄일 수 있음']], value: !!draft.shortenable, onChange: (v) => { draft.shortenable = v; } })));
        }
        if (kind === 'item' && target?.kind === 'routine') form.append(h('p', { class: 'note' }, '루틴은 한 번 할 시간만큼 배치해요.'));
        if (kind === 'item' && target?.item.availability) {
          const value = target.item.availability;
          const selected = availabilityChoices.get(draft.item) ?? value.kind;
          const options = [['usualSlots', '평소 칸만'], ['anytime', '언제든']];
          if (value.kind === 'windows') options.push(['windows', '직접 정한 시간']);
          const hours = value.kind === 'windows' ? h('p', { class: 'note', hidden: selected !== 'windows' },
            windowRows(value).map(({ days, start, end }) => `${daysText(days)} ${clock(start)}–${clock(end)}`).join(', ')) : null;
          form.append(h('div', { class: 'field' }, h('span', { class: 'field__label' }, '할 수 있는 시간'),
            segmented({ options, value: selected, label: '할 수 있는 시간', onChange(next) {
              availabilityChoices.set(draft.item, next);
              if (hours) hours.hidden = next !== 'windows';
            } }), hours));
        }
        if (kind === 'free' || kind === 'buffer') form.append(h('p', { class: 'note' }, kind === 'free'
          ? '시간표에 자유 시간을 표시할 때 골라요.'
          : '밀린 계획을 옮길 시간을 따로 비워 둬요.'));
        form.append(error, h('div', { class: 'actions' },
          button(existing ? '저장' : '넣기', save, { kind: 'primary', wide: true }),
          existing ? button('칸 지우기', remove, { kind: 'danger', wide: true }) : null));
        body.append(form);

        async function save() {
          if (saving) return;
          saving = true;
          try {
            if (kind === 'schedule') return await saveRecurring();
            const latest = store.data;
            if (existing && !sameSlot(existing, latest.slots.find((s) => s.id === id))) {
              return error.show('이 칸이 바뀌었어요. 닫고 다시 열어 주세요.');
            }
            const base = { id: draft.id, days: [...draft.days].sort((a, b) => a - b), start: draft.start, end: draft.end };
            const owner = kind === 'item' ? itemOf(latest, draft.item) : null;
            const slot = kind === 'item' ? { ...base, item: draft.item, shortenable: owner?.kind !== 'routine' && !!draft.shortenable }
              : kind === 'free' ? { ...base, free: true, rest: Math.min(draft.rest ?? 0, draft.end - draft.start) } : { ...base, buffer: true };
            const changed = !sameSlot(existing, slot);
            const put = {};
            if (changed) {
              const problem = check();
              if (problem) return error.show(problem);
              put.slots = [slot];
            }
            const availability = availabilityChoices.get(draft.item);
            if (owner?.item.availability && availability && availability !== owner.item.availability.kind) {
              if (availability === 'windows') return error.show('직접 정한 시간이 바뀌었어요. 닫고 다시 열어 주세요.');
              const collection = owner.kind === 'routine' ? 'routines' : 'projects';
              put[collection] = [{ ...owner.item, availability: { kind: availability } }];
            }
            const writes = Object.entries(put);
            if (writes.length) {
              await store.write({ put }, { expectedData: latest });
              if (!writes.every(([collection, [doc]]) => store.find(collection, doc.key ?? doc.id) === doc)) {
                return error.show('시간표가 바뀌었어요. 다시 저장해 주세요.');
              }
            }
            state.dirty ||= changed;
            close();
            if (!existing) revealAddedSlot(slot);
          } catch {
            error.show('저장하지 못했어요. 다시 시도해 주세요.');
          } finally {
            saving = false;
          }
        }
        async function saveRecurring() {
          const problem = check();
          if (problem) return error.show(problem);
          const entry = { ...lifeDraft(), ...draft };
          const issue = lifeProblem(store.data, entry, draft.id);
          if (issue) return error.show(issue);
          await store.write({ put: { life: [lifeOf(entry, draft.id)] } }, {
            undo: '반복 일정 추가', log: { kind: 'baseline', summary: `‘${draft.title.trim()}’ 반복 일정 추가` },
          });
          close();
          revealAddedSlot(draft);
        }
        async function remove() {
          if (!(await ask({ title: '보통 주 항목 삭제', text: '보통 주에서 칸을 지워요. 이미 채운 주는 다시 채우면 바뀌어요.', confirm: '지우기', danger: true }))) return;
          await store.write({ remove: { slots: [existing.id] } });
          state.dirty = true;
          close();
        }
        function check() {
          if (kind === 'item' && !itemOf(store.data, draft.item)) return '이 칸에 넣을 항목을 선택하세요.';
          if (!draft.days.length) return '요일을 하나 이상 선택하세요.';
          if (draft.end <= draft.start) return '끝나는 시간은 시작 시간 뒤로 정해 주세요.';
          const others = store.data.slots.filter((s) => s.id !== draft.id);
          for (const d of draft.days) {
            const clash = others.find((s) => s.days.includes(d) && s.start < draft.end && draft.start < s.end);
            if (clash) return `${DAY_NAMES[d]} ${clock(clash.start)} ${slotTitle(store.data, clash)} 칸과 시간이 겹쳐요.`;
            const life = lifeSpans(store.data).find((f) => f.need == null && f.day === d && f.start < draft.end && draft.start < f.end);
            if (life) return `${DAY_NAMES[d]} ${life.title} 시간대와 겹쳐요.`;
          }
          return null;
        }
      },
    });
  }

  function revealAddedSlot({ days, start, end }) {
    if (!showAddSlot) return;
    if (!days.includes(state.day)) state.day = days[0];
    state.reveal = { start, end };
    sheet.refresh();
  }
}

/** Hours by category, plus explicitly reserved free and buffer time. */
function totals(data) {
  const t = targets(data);
  const by = new Map();
  let free = 0, buffer = 0;
  for (const s of data.slots) {
    const minutes = (s.end - s.start) * s.days.length;
    const kind = slotKind(s);
    if (kind === 'free') free += minutes;
    else if (kind === 'buffer') buffer += minutes;
    else {
      const cat = t.find((x) => x.key === s.item)?.category ?? null;
      by.set(cat, (by.get(cat) ?? 0) + minutes);
    }
  }
  const cats = data.categories.filter((c) => !c.parent).sort((a, b) => a.order - b.order);
  const cells = cats.filter((c) => by.get(c.key)).map((c) => [c.name, by.get(c.key), c.color]);
  if (by.get(null)) cells.push(['카테고리 없음', by.get(null), null]);
  if (free) cells.push(['자유', free, null]);
  if (buffer) cells.push(['완충', buffer, null]);
  if (!cells.length) return null;
  return h('div', { class: 'totals' }, ...cells.map(([name, m, color]) => h('div', { class: 'totals__cell' },
    h('span', { class: 'totals__name' }, color ? h('i', { style: { background: color } }) : null, name),
    h('b', null, m ? durationText(m) : '없음'))));
}
