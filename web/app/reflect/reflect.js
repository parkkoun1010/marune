// The Reflect tab (RF-01, RF-02, RF-03), as iOS's MaruneReflectView: a week, month, quarter, half, or year; 카테고리별
// 시간; the 루틴, 프로젝트, and 할 일 cards; and one row to 기록, 항목별, and 일정별 기록, screens pushed in the tab. 돌아보기
// (Plan's 지난주 돌아보기, ReviewView) is here too. The unit is not kept: leaving Reflect brings it back to this week.

import { currentTab, go, refresh } from '../shell.js';
import { store } from '../store.js';
import { button, h, iconButton, openSheet, segmented, svg, toast } from '../ui.js';
import { applyPatch, calibrations } from './logic/calibration.js';
import { UNITS, arrowNames, isFuture, nextWith, periodOf, periodText, previousWith, shift, span } from './logic/period.js';
import { NEUTRAL, countedSpans, lookBack, review } from './logic/review.js';
import { STATE_NAMES, dateText, duration, interval, nowStamp } from './words.js';

const view = { unit: 'week', start: null };
const ROWS = 5;

/** Back to this week, as when Reflect is left. */
export function resetReflect() {
  view.unit = 'week';
  view.start = null;
}

const today = () => nowStamp().slice(0, 10);
const periodNow = () => periodOf(view.unit, view.start ?? today());

// ---- parts

/** iOS's MaruneSurface: a card, with its title inside when it has one. */
const card = (title, ...children) => h('section', { class: 'rf-card' }, title ? h('h2', { class: 'rf-card__title' }, title) : null, ...children);
const footnote = (text) => h('p', { class: 'rf-foot' }, text);
const empty = (text) => h('p', { class: 'rf-empty' }, text);

function navRow(title, onClick, { detail = null, label = null } = {}) {
  return h('button', { type: 'button', class: 'rf-nav', 'aria-label': label, onclick: onClick },
    h('span', { class: 'rf-nav__title' }, title), detail ? h('span', { class: 'rf-nav__detail' }, detail) : null,
    h('span', { class: 'rf-nav__chevron', 'aria-hidden': 'true' }, svg('next')));
}

/** iOS's MaruneReflectNavigationRow: a row on a card of its own, its detail beside the title. */
const navCard = (...args) => h('div', { class: 'rf-card rf-card--nav' }, navRow(...args));

/** A row read as one: `label` for screen readers, `children` for the eye. */
const unit = (label, ...children) => h('div', { class: 'rf-row', role: 'group', 'aria-label': label },
  ...children.filter(Boolean).map((c) => { c.setAttribute('aria-hidden', 'true'); return c; }));

/** A screen pushed in the tab (iOS's NavigationLink): 이전 and the title inline. It draws again on any change. */
function push(title, draw) {
  let api = null;
  const back = iconButton('back', '이전', () => api.close({ immediate: true }));
  api = openSheet({
    title, full: true, pushed: true, className: 'rf-push', headerActions: [back], onClose: () => off(),
    render: (body, close, sheet) => draw(body, sheet),
  });
  const off = store.subscribe(() => api.refresh());
}

// ---- the period (R3–R8)

function controls(period, nowS, spans) {
  const current = span(period, nowS).current;
  const back = previousWith(period, spans);
  const units = segmented({
    options: UNITS, value: view.unit, label: '기간',
    onChange: (u) => {
      // The new unit's period that holds the start of the one shown, or its own current one from the current.
      view.start = current ? null : periodOf(u, period.start).start;
      view.unit = u;
      refresh();
    },
  });
  const [backName, nextName] = arrowNames(view.unit);
  const prev = iconButton('back', backName, () => { view.start = back.start; refresh(); });
  const next = iconButton('next', nextName, () => {
    const to = nextWith(period, spans, nowS);
    view.start = to.start === periodOf(view.unit, today()).start ? null : to.start;
    refresh();
  });
  prev.disabled = !back;
  next.disabled = current;
  return h('div', { class: 'rf-period' }, units,
    h('div', { class: 'rf-stepper' }, prev, h('p', { class: 'rf-stepper__label' }, periodText(period, nowS)), next));
}

// ---- 카테고리별 시간 (R12–R19)

/** A part's fill: its 카테고리 color or the neutral, and a 1px edge when the color is under 3:1 on the card. */
const fill = (color, edge) => ({ background: color ?? NEUTRAL, ...(edge ? { boxShadow: `inset 0 0 0 1px ${edge}` } : {}) });

function areaCard(cat) {
  const note = footnote('완료는 계획한 길이로 셈 · 보호 일정과 캘린더 일정은 빼고 계산');
  // Nothing planned: only the sentence and the footnote, as iOS.
  if (!cat.totals.plan) return card('카테고리별 시간', empty('이 기간에 계획한 시간이 없어요.'), note);
  const bars = [['plan', '계획'], ['done', '한 것']].map(([basis, name]) => {
    const total = duration(cat.totals[basis]);
    const parts = cat.rows.filter((r) => r.minutes[basis] > 0).map((r) => `${r.name} ${r.percent[basis]}%`);
    return h('div', { class: 'rf-bar', role: 'img', 'aria-label': [`${name} ${total}`, ...parts].join(', ') },
      h('span', { class: 'rf-bar__name' }, name),
      h('span', { class: 'rf-bar__track' },
        ...cat.bars[basis].map((p) => h('span', { class: 'rf-bar__part', style: { flexGrow: String(p.minutes), ...fill(p.color, p.edge) } }))),
      h('span', { class: 'rf-bar__total' }, total));
  });
  const head = h('div', { class: 'rf-share rf-share--head', 'aria-hidden': 'true' }, h('span'), h('span', null, '계획'), h('span', null, '한 것'));
  const rows = cat.rows.map((r) => h('div', { class: `rf-share${r.empty ? ' is-empty' : ''}`, role: 'group', 'aria-label': `${r.name}, 계획 ${r.percent.plan}%, 한 것 ${r.percent.done}%` },
    h('span', { class: 'rf-share__name', 'aria-hidden': 'true' },
      h('span', { class: 'rf-swatch', style: r.empty ? { boxShadow: `inset 0 0 0 1.5px ${r.edge ?? r.color ?? NEUTRAL}` } : fill(r.color, r.edge) }), h('span', null, r.name)),
    h('span', { class: 'rf-share__pct', 'aria-hidden': 'true' }, `${r.percent.plan}%`),
    h('span', { class: 'rf-share__pct', 'aria-hidden': 'true' }, `${r.percent.done}%`)));
  return card('카테고리별 시간', h('div', { class: 'rf-bars' }, ...bars), h('div', { class: 'rf-shares' }, head, ...rows), note);
}

// ---- 루틴, 프로젝트, 할 일 (R20–R26)

function routineRow(e) {
  const amount = e.planned > 0 ? `${e.planned}회 중 ${e.done}회` : e.resting ? '쉬는 중' : '이 기간에 계획이 없어요';
  const tokens = [e.resting && e.planned > 0 ? '지금 쉬는 중' : null, e.normal > 0 ? `평소 ${e.normal}` : null, e.partial > 0 ? `일부 ${e.partial}회` : null].filter(Boolean);
  return unit([e.title, amount, ...tokens].join(', '),
    h('div', { class: 'rf-row__head' }, h('span', { class: 'rf-row__title' }, e.title), h('span', { class: 'rf-row__amount' }, amount)),
    tokens.length ? h('p', { class: 'rf-row__detail' }, tokens.join(' · ')) : null);
}

function projectRow(e, nowS) {
  const deadline = e.due ? `마감 ${dateText(e.due.slice(0, 10), nowS)}` : null;
  const steps = e.steps === 0 ? '할 일 없음' : `할 일 ${e.steps}개 중 ${e.stepsDone}개 끝`;
  const time = duration(e.minutes);
  const extras = [e.onHold ? '지금 보류' : null, e.stepsOnHold > 0 ? `보류 ${e.stepsOnHold}개` : null].filter(Boolean);
  const fact = (tag, value) => h('span', { class: 'rf-fact' }, h('span', { class: 'rf-fact__tag' }, tag), h('span', null, value));
  return unit([e.title, deadline, `지금 ${steps}`, `이 기간 ${time}`, ...extras].filter(Boolean).join(', '),
    h('div', { class: 'rf-row__head' }, h('span', { class: 'rf-row__title' }, e.title), deadline ? h('span', { class: 'rf-row__amount' }, deadline) : null),
    h('div', { class: 'rf-facts' }, fact('지금', steps), fact('이 기간', time)),
    extras.length ? h('p', { class: 'rf-row__detail' }, extras.join(' · ')) : null);
}

/** The 루틴 or 프로젝트 card: five rows and 모두 보기, or, `all`, every row without the title, as its pushed list. */
function workCard(kind, rows, nowS, all = false) {
  const title = kind === 'routines' ? '루틴' : '프로젝트';
  if (!rows.length) return card(all ? null : title, empty(kind === 'routines' ? '이 기간에 루틴이 없어요.' : '이 기간에 프로젝트가 없어요.'));
  const draw = kind === 'routines' ? routineRow : (e) => projectRow(e, nowS);
  const more = !all && rows.length > ROWS
    ? navRow('모두 보기', () => openWorkList(kind), { detail: `${rows.length}개`, label: `${title} 모두 보기, ${rows.length}개` }) : null;
  return card(all ? null : title, h('div', { class: 'rf-rows' }, ...(all ? rows : rows.slice(0, ROWS)).map(draw), more),
    kind === 'projects' ? footnote('완료는 계획한 길이로 셈') : null);
}

function openWorkList(kind) {
  const period = periodNow();
  push(kind === 'routines' ? '루틴' : '프로젝트', (body) => {
    const nowS = nowStamp();
    const r = review(store.data, period, nowS);
    body.append(workCard(kind, kind === 'routines' ? r.routines : r.projects, nowS, true));
  });
}

function tasksCard(t, nowS) {
  let nearest = '없음';
  if (t.nearest) {
    const [first] = t.nearest.titles;
    nearest = `${t.nearest.titles.length > 1 ? `${first} 외 ${t.nearest.titles.length - 1}개` : first} ${dateText(t.nearest.due, nowS)}`;
  }
  const group = (caption, ...lines) => h('div', { class: 'rf-group' }, h('p', { class: 'rf-group__caption' }, caption), ...lines.map((l) => h('p', { class: 'rf-line' }, l)));
  return card('할 일',
    group('이 기간', `끝낸 할 일 ${t.done}개`),
    group('지금', `남은 할 일 ${t.left}개`, `마감 가까운 것 · ${nearest}`),
    footnote('상태를 완료로 바꾼 할 일만 셈'));
}

// ---- 기록, 항목별, 일정별 기록 (R27–R40)

const BAR_KINDS = ['done', 'partial', 'missed', 'unknown'];

/** A bar of how blocks ended, each part by its weight; 진행 중 is never in it. */
function kindBar(weights, size) {
  return h('span', { class: `rf-kinds rf-kinds--${size}`, 'aria-hidden': 'true' },
    ...BAR_KINDS.filter((k) => weights[k] > 0).map((k) => h('span', { class: `rf-kind rf-kind--${k}`, style: { flexGrow: String(weights[k]) } })));
}

/** 기록 (R29): how the counted blocks ended, and the way to 항목별 and 일정별 기록. */
function openRecords(period) {
  push('기록', (body) => {
    const r = review(store.data, period, nowStamp());
    const c = r.records;
    body.append(
      card('기록',
        BAR_KINDS.some((k) => c[k] > 0) ? kindBar(c, 'record') : null,
        h('div', { class: 'rf-legend' }, ...BAR_KINDS.map((k) => h('span', { class: 'rf-legend__item' },
          h('span', { class: `rf-swatch rf-kind--${k}`, 'aria-hidden': 'true' }), STATE_NAMES[k], h('strong', null, String(c[k]))))),
        c.ongoing ? h('p', { class: 'rf-extra' }, `${STATE_NAMES.ongoing} ${c.ongoing}`) : null),
      navCard('항목별로 보기', () => openItems(period)),
      navCard('일정별 기록', () => openFacts(period), { detail: `${r.blocks.length}건` }));
  });
}

const KINDS = ['done', 'partial', 'missed', 'unknown', 'ongoing'];

function itemRow(it, unitName) {
  const aimed = it.target.kind === 'desired' || it.target.kind === 'band';
  const amount = it.routine ? (aimed ? `목표 ${it.target.desired}회` : `계획 ${it.count}회`) : `계획 ${duration(it.planned)}`;
  const figures = it.routine
    ? KINDS.filter((k) => it.counts[k]).map((k) => `${STATE_NAMES[k]} ${it.counts[k]}회`)
    : KINDS.filter((k) => it.minutes[k] > 0).map((k) => (k !== 'partial' ? `${STATE_NAMES[k]} ${duration(it.minutes[k])}`
      : it.entered > 0 ? `${STATE_NAMES.partial} ${duration(it.entered)}` : STATE_NAMES.partial));
  const visual = it.routine && unitName === 'week'
    ? h('span', { class: 'rf-dots' }, ...it.kinds.map((k) => h('span', { class: `rf-dot rf-kind--${k}` })))
    : kindBar(it.routine ? it.counts : it.minutes, 'item');
  return unit([it.title, amount, figures.join(' · ')].filter(Boolean).join(', '),
    h('div', { class: 'rf-row__head' }, h('span', { class: 'rf-row__title' }, it.title), h('span', { class: 'rf-row__amount' }, amount)),
    visual,
    figures.length ? h('p', { class: 'rf-row__detail' }, figures.join(' · ')) : null);
}

const REASONS = { more: '기록이 더 필요해요', uneven: '기록한 시간이 고르지 않아요', same: '현재 예상과 같아요', locked: '지금은 바꿀 수 없는 항목이에요' };

/** 예상 시간 고치기 (R47–R53): applying reads again, with no notice and no 되돌리기, as iOS. */
function calibrationRow(c, sheet) {
  let action = null;
  if (c.status === 'suggest') {
    action = button(`${duration(c.suggested)}으로 바꾸기`, async () => {
      action.disabled = true;
      const out = applyPatch(store.data, { kind: c.kind, id: c.id }, c.current, c.suggested);
      if (!out) {
        toast('기록이 바뀌었어요', { label: '새로 불러오기', run: () => sheet.refresh() });
        action.disabled = false;
        return;
      }
      try {
        await store.write(out.patch, { log: { kind: 'estimate', summary: out.summary } });
      } catch {
        toast('돌아보기를 불러오지 못했어요.');
        action.disabled = false;
      }
    }, { kind: 'primary', small: true });
  }
  return h('div', { class: 'rf-calib' },
    h('p', { class: 'rf-row__title' }, c.title),
    h('p', { class: 'rf-calib__current' }, `현재 예상 ${duration(c.current)}`),
    h('p', { class: 'rf-calib__samples' }, c.samples.length ? `최근 완료 ${c.samples.length}건 · ${c.samples.map(duration).join(' / ')}` : '최근 완료 0건'),
    h('p', { class: 'rf-calib__proposed' }, c.status === 'suggest' ? `제안 ${duration(c.suggested)}` : `변경 제안 없음 · ${REASONS[c.status]}`),
    action);
}

/** The card at the end of 항목별 and 돌아보기, with its title inside, when anything has an estimate. */
function calibrationCard(sheet) {
  const rows = calibrations(store.data);
  return rows.length ? card('예상 시간 고치기', ...rows.map((c) => calibrationRow(c, sheet))) : null;
}

function openItems(period) {
  push('항목별', (body, sheet) => {
    const r = review(store.data, period, nowStamp());
    body.append(...[
      card(null, r.items.length ? h('div', { class: 'rf-rows' }, ...r.items.map((it) => itemRow(it, period.unit))) : empty('이 기간에 계획한 항목이 없어요.')),
      calibrationCard(sheet),
    ].filter(Boolean));
  });
}

/** How a block ended: the kind's name, 일부 with the minutes entered. */
const outcomeText = (b) => (b.kind === 'partial' && b.record?.minutes > 0 ? `${STATE_NAMES.partial} ${duration(b.record.minutes)}` : STATE_NAMES[b.kind]);
const swatch = (kind) => h('span', { class: `rf-swatch rf-kind--${kind}`, 'aria-hidden': 'true' });

/** A block's line in 일정별 기록: its title and how it ended, and when. Not a button. */
function factRow(b) {
  return h('div', { class: 'rf-row' },
    h('div', { class: 'rf-row__head' }, h('span', { class: 'rf-row__title' }, b.title),
      h('span', { class: `rf-outcome rf-outcome--${b.kind}` }, swatch(b.kind), outcomeText(b))),
    h('p', { class: 'rf-row__detail' }, interval(b.start, b.end)));
}

const unlinkedLine = (count) => (count > 0 ? h('p', { class: 'rf-unlinked' }, `항목에 안 묶인 기록 ${count}건`) : null);

function openFacts(period) {
  push('일정별 기록', (body) => {
    const r = review(store.data, period, nowStamp());
    body.append(card(null, r.blocks.length ? h('div', { class: 'rf-rows' }, ...r.blocks.map(factRow)) : empty('이 기간에 일정이 없어요.'), unlinkedLine(r.unlinked)));
  });
}

// ---- 돌아보기 (R44–R46)

const STATUS = { exact: '모두 기록됨', provisional: '진행 중', incomplete: '기록 없음 포함' };

function targetText(t) {
  if (t.kind === 'unknown') return '당시 목표 알 수 없음';
  if (t.kind === 'none') return '목표 없음';
  return t.kind === 'band' ? `최소 ${t.minimum}회 · 목표 ${t.desired}회` : `목표 ${t.desired}회`;
}

function coverageLines(c) {
  const rest = [['partial', c.partial], ['missed', c.missed], ['unknown', c.unknown], ['ongoing', c.ongoing]].filter(([, n]) => n > 0);
  if (c.by === 'occurrences') return [`계획 ${c.planned}회`, `${STATE_NAMES.done} ${c.done}회`, ...rest.map(([k, n]) => `${STATE_NAMES[k]} ${n}건`)];
  return [`계획 ${duration(c.planned)}`, ...(c.done > 0 ? [`${STATE_NAMES.done} ${duration(c.done)}`] : []), ...rest.map(([k, m]) => `${STATE_NAMES[k]} ${duration(m)}`)];
}

/** 돌아보기, from Plan's 지난주 돌아보기: last week or this week so far, each item against its target, and every block. */
export function openLastWeek() {
  let which = 'last';
  push('돌아보기', (body, sheet) => {
    const nowS = nowStamp();
    const thisWeek = periodOf('week', nowS.slice(0, 10));
    const period = which === 'last' ? shift(thisWeek, -1) : thisWeek;
    const lb = lookBack(store.data, period, nowS);
    // iOS's two filled buttons: the one chosen in the app's amber, the other gray.
    const pick = (key, label) => {
      const b = button(label, () => { which = key; sheet.refresh(); }, { kind: which === key ? 'primary' : 'quiet', small: true });
      b.setAttribute('aria-pressed', String(which === key));
      return b;
    };
    const commitment = (c) => h('div', { class: 'rf-look__item' },
      h('p', { class: 'rf-row__title' }, c.title),
      h('p', { class: 'rf-look__target' }, targetText(c.target)),
      ...coverageLines(c.coverage).map((line) => h('p', { class: 'rf-look__line' }, line)),
      h('p', { class: 'rf-row__detail' }, STATUS[c.complete]),
      c.hasUnknown ? h('p', { class: 'rf-look__line rf-label' }, swatch('unknown'), STATE_NAMES.unknown) : null);
    // ReviewView's block: its title, when, and how it ended, one under another, for every block of the week.
    const fact = (b) => h('div', { class: 'rf-look__item' },
      h('p', { class: 'rf-row__title' }, b.title),
      h('p', { class: 'rf-look__line rf-look__line--secondary' }, interval(b.start, b.end)),
      h('p', { class: 'rf-look__line rf-label' }, swatch(b.kind), outcomeText(b)));
    // ReviewView's sections are cards a little rounder than Reflect's, with their title inside.
    const section = (node) => { node?.classList.add('rf-card--look'); return node; };
    // As iOS, 실행 기록 확인 reads the week again and goes back to Plan, where the blocks are recorded.
    const check = lb.commitments.some((c) => c.hasUnknown)
      ? button('실행 기록 확인', () => { sheet.close({ immediate: true }); if (currentTab() !== 'plan') go('plan'); else refresh(); }, { kind: 'quiet', small: true })
      : null;
    body.append(...[
      h('div', { class: 'rf-picks' }, pick('last', '지난주'), pick('now', '이번 주 현재까지')),
      h('div', { class: 'rf-look' }, h('h2', { class: 'rf-look__title' }, which === 'now' ? '이번 주 현재까지' : '지난주 돌아보기'),
        h('p', { class: 'rf-look__line rf-look__line--secondary' }, periodText(period, nowS))),
      section(card('계획과 실행', ...(lb.commitments.length ? lb.commitments.map(commitment) : [empty('이 기간에 계획한 항목이 없어요.')]))),
      section(card('일정별 기록', ...lb.facts.map(fact), unlinkedLine(lb.unlinked), check)),
      section(calibrationCard(sheet)),
    ].filter(Boolean));
  });
}

// ---- the tab (R1, R2, R11)

export function renderReflect({ root }) {
  const nowS = nowStamp();
  let period = periodNow();
  if (isFuture(period, nowS)) { view.start = null; period = periodNow(); }
  const r = review(store.data, period, nowS);
  root.append(h('div', { class: 'reflect' },
    h('h1', { class: 'display-title reflect-title' }, 'Reflect'),
    controls(period, nowS, countedSpans(store.data)),
    areaCard(r.categories),
    workCard('routines', r.routines, nowS),
    workCard('projects', r.projects, nowS),
    tasksCard(r.tasks, nowS),
    navCard('기록 · 항목별 · 일정별', () => openRecords(period), { label: '기록, 항목별, 일정별' })));
}
