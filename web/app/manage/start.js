// FirstRun's direct-entry journey. The draft stays in this tab until the user starts Marune.
import { DAY, DAY_NAMES, clock, mondayOf } from '../../core/time.js';
import { lifePieces } from '../../core/week.js';
import { CATEGORIES, ITEMS, LIFE, SLOTS } from '../../demo/preset.js';
import { firstRunAccountActions } from '../account.js';
import { now } from '../clock.js';
import { store } from '../store.js';
import { button, daysPicker, durationSelect, field, h, textInput, timeSelect } from '../ui.js';
import { openResetBackup, openRestoreReview, pickFile } from './backup.js';
import { group } from './common.js';
import * as L from './logic.js';

const KEPT = store.scope ? `marune.manage.start:${store.scope}` : 'marune.manage.start';
const FLOW = ['intro', 'sleep', 'fixed', 'daily', 'reality', 'categories', 'review'];
const initialDraft = () => ({
  step: 'intro',
  sleep: [{ nights: [6, 0, 1, 2, 3], start: 23 * 60 + 30, end: 7 * 60 + 30 },
    { nights: [4, 5], start: 30, end: 9 * 60 }],
  life: [], fixed: L.lifeDraft(), daily: L.lifeDraft(), categories: [], projects: [], routines: [],
});

let draft = initialDraft();
try {
  const kept = JSON.parse(sessionStorage.getItem(KEPT));
  if (kept) {
    draft = { ...draft, ...kept };
    if (typeof draft.step === 'number') {
      draft.step = ['intro', 'sleep', 'fixed', 'categories', 'review', 'review'][draft.step] ?? 'intro';
      if (kept.lifeForm) draft.fixed = { ...draft.fixed, ...kept.lifeForm };
    }
    if (['project', 'routine', 'ready'].includes(draft.step)) draft.step = 'review';
    if (!FLOW.includes(draft.step)) draft.step = 'intro';
    for (const entry of [draft.fixed, draft.daily, ...draft.life]) entry.flexible = false;
  }
} catch {
  // A draft that cannot be read starts over.
}

let host, finish;
let error = null;
let saving = false;
let editIndex = null;
let returnToReview = false;

function keep() {
  try { sessionStorage.setItem(KEPT, JSON.stringify(draft)); } catch { /* The draft can still stay in this tab. */ }
}
function forget() {
  try { sessionStorage.removeItem(KEPT); } catch { /* No saved draft. */ }
  draft = initialDraft();
  error = null;
  editIndex = null;
  returnToReview = false;
}
addEventListener('pagehide', () => { if (!store.settings.onboarded) keep(); });

export function renderStart(root, done) {
  host = root;
  finish = done;
  redraw();
}

function redraw() {
  host.replaceChildren(h('div', { class: `start m-start${draft.step === 'intro' ? ' m-start--welcome' : ''}` }, draft.step === 'intro' ? null : progress(), VIEWS[draft.step](),
    error ? h('p', { class: 'error', role: 'alert' }, error) : null));
}

function go(step) {
  if (draft.step !== step && ['sleep', 'fixed', 'daily'].includes(draft.step)) {
    if (editIndex != null) draft[draft.step] = L.lifeDraft();
    editIndex = null;
    returnToReview = false;
  }
  draft.step = step;
  error = null;
  keep();
  redraw();
  scrollTo(0, 0);
  const heading = host.querySelector('h1');
  heading.setAttribute('tabindex', '-1');
  heading.focus({ preventScroll: true });
}

function fail(message) {
  error = message;
  redraw();
}

function progress() {
  const stage = FLOW.indexOf(draft.step) < FLOW.indexOf('categories') ? 1 : 2;
  return h('div', { class: 'm-progress', role: 'progressbar', 'aria-label': '처음 설정', 'aria-valuemin': 1,
    'aria-valuemax': 2, 'aria-valuenow': stage, 'aria-valuetext': stage === 1 ? '1단계 평소 시간' : '2단계 카테고리와 저장' },
  Array.from({ length: 2 }, (_, i) => h('span', { class: i < stage ? 'is-on' : null })));
}

function prompt(text) {
  return h('div', { class: 'm-prompt' },
    h('img', { src: '../assets/iru.png', width: 48, height: 48, alt: '' }), h('h1', null, text));
}

function nav(next, label = '다음', previous = FLOW[FLOW.indexOf(draft.step) - 1]) {
  return h('div', { class: 'start__actions' },
    button(label, next, { kind: 'primary', wide: true, disabled: saving }),
    previous ? button('이전', () => go(previous), { kind: 'plain', wide: true, disabled: saving }) : null);
}

function intro() {
  const restored = async () => {
    await finish();
    forget();
  };
  return [
    h('div', { class: 'm-welcome' },
      h('header', null,
        h('p', { class: 'm-welcome__brand', lang: 'en' }, h('img', { src: 'icons/icon-180.png', width: 34, height: 34, alt: '' }), 'Marune'),
        h('h1', { class: 'start__title' }, '평소의 시간을 지키는 한 주'),
        h('p', { class: 'start__text' }, '수면과 고정 일정은 지키고, 새 일정에 밀린 계획은 다시 잡아요.')),
      h('div', { class: 'm-welcome__actions' },
        button('나의 시간표 만들기', () => start(false, true), { kind: 'primary', wide: true, disabled: saving }),
        button('초기 설정 한 번에 입력', () => go('sleep'), { kind: 'quiet', wide: true, disabled: saving }),
        h('a', { class: 'btn btn--quiet btn--wide', href: '../#demo' }, '예시 시간표로 먼저 체험하기'),
        button('설정 없이 시작하기', () => start(false), { kind: 'quiet', wide: true, disabled: saving }),
        button('백업 파일 불러오기', () => pickFile(host, (text) => openRestoreReview(text, restored)), { kind: 'quiet', wide: true, disabled: saving }),
        store.hasResetBackup ? button('초기화 전 시간표 복구', () => openResetBackup(restored), { kind: 'quiet', wide: true, disabled: saving }) : null,
        firstRunAccountActions())),
    exampleWeek(),
    h('section', { class: 'm-welcome__guide', 'aria-labelledby': 'start-guide' },
      h('h2', { class: 'm-block__name', id: 'start-guide' }, '사용법'),
      h('ol', { class: 'm-welcome__steps' },
        h('li', null, h('h3', null, '평소 시간 등록'), h('p', null, '수면, 수업, 식사처럼 매주 지킬 시간을 먼저 정해요.')),
        h('li', null, h('h3', null, '달력에 일정 추가'), h('p', null, 'Today에서 날짜를 고르고 +를 눌러요.')),
        h('li', null, h('h3', null, '밀린 계획 조정'), h('p', null, 'Plan의 이번 주 맞추기에서 제안을 확인해요.')))),
  ];
}

function exampleWeek() {
  const items = new Map(ITEMS.map((item) => [item.key, item]));
  const colors = new Map(CATEGORIES.map(({ key, color }) => [key, color]));
  const fixed = LIFE.filter(({ title }) => title === '수업').map((slot) => ({ ...slot, kind: '고정 일정', color: 'var(--slate)' }));
  const activities = SLOTS.filter((slot) => slot.item).map((slot) => {
    const { title, category, target } = items.get(slot.item);
    return { ...slot, title, kind: target === 'project' ? '프로젝트' : '루틴', color: colors.get(category) };
  });
  const blocks = [...fixed, ...activities].sort((a, b) => a.start - b.start);
  const defaultDay = 2;
  const list = h('ul', { class: 'm-example__list', 'aria-live': 'polite', 'aria-label': DAY_NAMES[defaultDay] });
  const show = (day) => {
    list.setAttribute('aria-label', DAY_NAMES[day]);
    list.replaceChildren(...blocks.filter((block) => block.days.includes(day)).map(({ start, end, title, kind, color }) =>
      h('li', { class: 'm-example__row' },
        h('span', { class: 'm-example__time' }, `${clock(start)}–${clock(end)}`),
        h('span', { class: 'm-example__dot', style: { '--sample-color': color }, 'aria-hidden': 'true' }),
        h('strong', null, title),
        h('span', { class: 'm-example__kind' }, kind))));
  };
  show(defaultDay);
  return h('section', { class: 'm-example', 'aria-labelledby': 'example-title' },
    h('header', { class: 'm-example__head' }, h('h2', { id: 'example-title' }, '보통 주 예시')),
    h('fieldset', { class: 'm-example__days', 'aria-label': '예시 요일' }, DAY_NAMES.map((name, day) =>
      h('label', { class: 'm-example__day' },
        h('input', { type: 'radio', name: 'example-day', value: day, checked: day === defaultDay,
          'aria-label': name, onchange: () => show(day) }), h('span', null, name[0])))),
    list);
}

function sleepStep() {
  const sleepGroup = (s, name) => h('div', { class: 'm-block' }, h('h2', { class: 'm-block__name' }, name),
    h('div', { class: 'pair' },
      field('자는 시간', timeSelect({ value: s.start, onChange: (m) => { s.start = m; } })),
      field('일어나는 시간', timeSelect({ value: s.end, onChange: (m) => { s.end = m; } }))));
  return [
    prompt('수면 시간'),
    sleepGroup(draft.sleep[0], '일요일부터 목요일 밤'), sleepGroup(draft.sleep[1], '금요일과 토요일 밤'),
    nav(() => {
      if (draft.sleep.some((s) => s.start === s.end)) return fail('자는 시간과 일어나는 시간을 다르게 정해 주세요.');
      go(returnToReview ? 'reality' : 'fixed');
    }, returnToReview ? '저장하고 돌아가기' : '다음', returnToReview ? 'reality' : undefined),
  ];
}

function lifeSummary(f) {
  const time = `${clock(f.start)}–${clock(f.end)}`;
  const travel = f.travelBefore + f.travelAfter;
  return `${L.daysText(f.days)} ${time}${travel ? ` · 이동 ${travel}분` : ''}`;
}

function editLife(index, toReview = false) {
  editIndex = index;
  returnToReview = toReview;
  const entry = draft.life[index];
  const kind = entry.kind ?? 'fixed';
  draft[kind] = { ...L.lifeDraft(), ...entry };
  go(kind);
}

function lifeStep(kind) {
  const daily = kind === 'daily';
  const form = draft[kind];
  const next = daily ? 'reality' : 'daily';
  const set = (key, value) => { form[key] = value; };
  const add = (advance = false) => {
    const issue = L.lifeProblem({ life: [] }, form, 'draft');
    if (issue) return fail(issue);
    const entry = { ...form, title: form.title.trim(), days: [...form.days], kind };
    if (editIndex == null) draft.life.push(entry);
    else draft.life[editIndex] = entry;
    editIndex = null;
    draft[kind] = L.lifeDraft();
    if (returnToReview || advance) {
      const target = returnToReview ? 'reality' : next;
      returnToReview = false;
      go(target);
    } else {
      error = null;
      keep();
      redraw();
    }
  };
  return [
    prompt(daily ? '생활시간' : '고정 일정'),
    !returnToReview ? draft.life.map((entry, i) => (entry.kind ?? 'fixed') === kind
      ? listRow(entry.title, lifeSummary(entry), () => {
        draft.life.splice(i, 1);
        editIndex = null;
        draft[kind] = L.lifeDraft();
        keep();
        redraw();
      }, () => editLife(i)) : null) : null,
    h('div', { class: 'm-block form' },
      field('이름', textInput({ value: form.title, max: 40, placeholder: daily ? '예: 저녁 식사' : '예: 수업', onInput: (v) => set('title', v) })),
      group('요일', daysPicker({ value: form.days, onChange: (v) => set('days', v) })),
      h('div', { class: 'pair' },
        field('시작', timeSelect({ value: form.start, onChange: (v) => set('start', v) })),
        field('종료', timeSelect({ value: form.end, onChange: (v) => set('end', v) }))),
      daily ? null : h('div', { class: 'pair' },
        field('가기 전 이동', durationSelect({ value: form.travelBefore || null, none: '없음', max: 180, onChange: (v) => set('travelBefore', v ?? 0) })),
        field('끝난 뒤 이동', durationSelect({ value: form.travelAfter || null, none: '없음', max: 180, onChange: (v) => set('travelAfter', v ?? 0) }))),
      button(editIndex == null ? '추가하기' : '저장', () => add(), { kind: 'quiet', wide: true })),
    nav(() => {
      if (form.title.trim() || editIndex != null) return add(true);
      go(next);
    }, returnToReview ? '저장하고 돌아가기' : '다음', returnToReview ? 'reality' : undefined),
  ];
}

function weeklyFrame() {
  const life = [
    ...draft.sleep.map((s) => ({ ...L.lifeDraft(), title: '수면', days: s.nights, start: s.start, end: s.end })),
    ...draft.life,
  ].map((value, i) => L.lifeOf(value, String(i)));
  const blocks = lifePieces({ life }, mondayOf(now()));
  return h('div', { class: 'm-week', 'aria-hidden': 'true' }, DAY_NAMES.map((name, day) =>
    h('div', null, h('span', null, name[0]), h('div', { class: 'm-week__day' }, blocks.filter((b) => b.day === day).map((b) =>
      h('i', { class: b.title === '수면' ? 'is-sleep' : null,
        style: { top: `${b.start / DAY * 100}%`, height: `${(b.end - b.start) / DAY * 100}%` } }))))));
}

function reality() {
  return [
    prompt('보통 주 확인'),
    weeklyFrame(),
    h('div', { class: 'group__body m-list' },
      listRow('수면', draft.sleep.map((s) => `${clock(s.start)}–${clock(s.end)}`).join(' · '), null, () => {
        returnToReview = true;
        go('sleep');
      }),
      draft.life.map((entry, index) => listRow(entry.title, lifeSummary(entry), null, () => editLife(index, true)))),
    nav(() => go('categories'), '다음'),
  ];
}

function categories() {
  let typed = '';
  const names = [...L.SUGGESTED_CATEGORIES, ...draft.categories.filter((n) => !L.SUGGESTED_CATEGORIES.includes(n))];
  const add = () => {
    const name = typed.trim();
    if (!name) return fail('추가할 카테고리 이름을 입력해 주세요.');
    if (!draft.categories.includes(name)) draft.categories.push(name);
    error = null;
    redraw();
  };
  return [
    prompt('카테고리 선택'),
    h('div', { class: 'm-ideas' }, names.map((name) => h('button', {
      type: 'button', class: 'm-chip', 'aria-pressed': String(draft.categories.includes(name)), onclick: () => {
        draft.categories = draft.categories.includes(name) ? draft.categories.filter((n) => n !== name) : [...draft.categories, name];
        redraw();
      },
    }, name))),
    h('div', { class: 'm-add' }, textInput({ max: 40, placeholder: '직접 입력', onInput: (value) => { typed = value; } }), button('추가', add, { kind: 'quiet' })),
    nav(() => { if (typed.trim() && !draft.categories.includes(typed.trim())) draft.categories.push(typed.trim()); go('review'); }),
  ];
}

function review() {
  const summary = (label, values, step) => values.length
    ? listRow(label, values.join(', '), null, step ? () => go(step) : null) : null;
  return [
    prompt('초기 시간표 확인'),
    h('div', { class: 'group__body' },
      summary('평소 한 주', ['수면', ...draft.life.map((x) => x.title)], 'reality'),
      summary('카테고리', draft.categories, 'categories'),
      summary('프로젝트', draft.projects.map((x) => x.title)),
      summary('루틴', draft.routines.map((x) => x.title))),
    nav(() => start(true), '저장하고 시작하기'),
  ];
}

async function start(withSetup, guide = false) {
  if (saving) return;
  saving = true;
  redraw();
  try {
    await finish(withSetup ? L.startPatch(draft, now().toISOString()) : undefined, { guide });
    forget();
  } catch (err) {
    console.error(err);
    saving = false;
    fail('설정 저장 실패. 다시 시도해 보세요.');
  } finally {
    saving = false;
  }
}

const VIEWS = {
  intro,
  sleep: sleepStep,
  fixed: () => lifeStep('fixed'),
  daily: () => lifeStep('daily'),
  reality,
  categories,
  review,
};

function listRow(title, detail, onRemove = null, onEdit = null) {
  const content = h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, title),
    detail ? h('span', { class: 'row__detail' }, detail) : null);
  return h('div', { class: 'row' },
    onEdit ? h('button', { type: 'button', class: 'm-task__open', onclick: onEdit }, content) : content,
    onRemove ? h('button', { type: 'button', class: 'm-remove', 'aria-label': `${title} 빼기`, onclick: onRemove }, '빼기') : null);
}
