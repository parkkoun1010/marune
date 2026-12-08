// Today owns the calendar. Plan uses the same saved week to review and adjust plans.

import { itemOf, topCategory } from '../../core/model.js';
import { placePlan } from '../../core/manual-plan.js';
import { stepDate } from '../../core/calendar.js';
import { DAY, DAY_NAMES, dateKey, daysBetween, dayKey, duration, mondayOf, monthDay, nowIn, stamp } from '../../core/time.js';
import { makeReport } from '../../core/replan.js';
import { eventPieces, lifePieces, lifeUnder, readWeek, refillWeek, saveEvent, usualChanged } from '../../core/week.js';
import { now } from '../clock.js';
import { timeGrid } from '../grid.js';
import { categoryLook } from '../manage/logic.js';
import { renderDayList } from '../reflect/today.js';
import { currentTab, go, openItem, refresh } from '../shell.js';
import { store } from '../store.js';
import { ask, button, dateInput, field, h, iconButton, josa, openSheet, over, segmented, svg, toast } from '../ui.js';
import { ensureWeek } from '../weeks.js';
import { dayMemoLane, memoBars, monthGrid, yearGrid } from './calendar.js';
import { renderBalanceCard } from './replan.js';

/** The selected day stays the same when switching calendar views. */
export const view = { week: null, day: 0, mode: 'day', scrolled: null, expandedMemoDate: null };

export async function showWeek(week, day = null) {
  const today = now();
  view.week = week;
  view.day = day ?? (mondayOf(today) === week ? (today.getDay() + 6) % 7 : 0);
  view.scrolled = null;
  refresh();
  await ensureWeek(week);
}

function showDate(date, mode) {
  const week = mondayOf(date);
  const day = daysBetween(week, date);
  view.mode = mode;
  if (mode === 'day' || mode === 'week') return showWeek(week, day);
  Object.assign(view, { week, day, scrolled: null });
  refresh();
}

export function openCalendarDate(date) {
  if (date) void showDate(date, 'day');
  if (currentTab() !== 'today') go('today');
}

function jumpToDate(date, mode) {
  let selected = date;
  openSheet({ title: '날짜로 이동', render(body, close) {
    const input = dateInput({ value: date, onChange: (value) => { selected = value; } });
    body.append(field('날짜', input), h('div', { class: 'actions' }, button('이동', () => {
      if (!input.reportValidity() || !selected) return;
      close();
      showDate(selected, mode);
    }, { kind: 'primary', wide: true })));
  } });
}

let memo = { key: null, report: null };

/** The week's 이번 주 맞추기 report, made again only when something it reads has changed. */
function weekReport(data, doc, nowMinute) {
  const key = [doc, data.events, data.records, data.tasks, data.slots, data.routines, data.projects, data.categories, data.life, nowMinute];
  if (!memo.key || key.some((k, i) => k !== memo.key[i])) memo = { key, report: makeReport(readWeek(data, doc, nowMinute)) };
  return memo.report;
}

function weekTitle(week) {
  const diff = daysBetween(mondayOf(now()), week) / 7;
  if (diff === 0) return '이번 주';
  if (diff === 1) return '다음 주';
  if (diff === -1) return '지난주';
  return `${monthDay(week)} 주`;
}

export const nowStamp = () => {
  const d = now();
  return `${dateKey(d)}T${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
};

export async function writePlan(patch, moving) {
  const label = moving ? '계획 옮기기' : '시간 잡기';
  const summary = moving ? '계획 이동 완료' : '달력에 계획 추가 완료';
  await store.write(patch, { undo: label, log: { kind: 'schedule', summary } });
  toast(moving ? '계획을 옮겼어요.' : '달력에 계획을 추가했어요.', { label: '되돌리기', run: undoLast });
}

/** The category color of a plan's item, and whether it is a routine. */
function look(data, key) {
  const found = itemOf(data, key);
  if (!found) return null;
  const { kind, item } = found;
  const catKey = kind === 'task' && item.project ? data.projects.find((p) => p.key === item.project)?.category : item.category;
  const cat = data.categories.find((c) => c.key === catKey);
  const top = cat?.parent ? data.categories.find((c) => c.key === cat.parent) : cat;
  return { title: item.title, kind, color: top?.color ?? null };
}

const span = (a, z) => `${String(Math.trunc(a / 60)).padStart(2, '0')}:${String(a % 60).padStart(2, '0')}–${String(Math.trunc(z / 60)).padStart(2, '0')}:${String(z % 60).padStart(2, '0')}`;

/** The week's blocks as the grid draws them. */
function gridBlocks(data, doc, week) {
  const nowMin = nowIn(week, now());
  const read = doc ? readWeek(data, doc, nowMin) : null;
  const records = new Map(data.records.map((r) => [r.id, r]));
  const out = [];
  for (const b of read?.blocks ?? []) {
    const base = { day: b.day, start: b.start, end: b.end };
    if (b.kind === 'free') out.push({ ...base, kind: b.protected ? 'rest' : 'free', title: b.protected ? '꼭 쉬는 시간' : '자유' });
    else if (b.kind === 'buffer') out.push({ ...base, kind: 'buffer', title: '완충' });
  }
  for (const f of lifePieces(data, week)) {
    out.push({ ...f, kind: 'life', color: categoryLook(data, f.category).color, detail: span(f.start, f.end),
      onClick: () => openItem('life', f.id) });
  }
  for (const p of doc?.plans ?? []) {
    const l = look(data, p.item);
    if (!l) continue;
    const base = { day: p.day, start: p.start, end: p.end, title: l.title, detail: span(p.start, p.end), color: l.color, onClick: () => openItem('plan', p.id) };
    const movable = p.state === 'planned' && p.day * DAY + p.start > nowMin && !records.has(`rec:block:${p.id}`);
    if (p.state === 'pushed') out.push({ ...base, kind: 'ghost', detail: null, label: `${l.title}, 빠진 계획` });
    if (p.state !== 'planned') continue;
    const record = records.get(`rec:block:${p.id}`);
    const fill = over(l.color, l.kind === 'routine' ? 0.52 : 0.8);
    const kind = record?.status === 'missed' ? 'missed' : p.source === 'balance' || p.source === 'deadline' ? 'applied' : l.kind === 'routine' ? 'routine' : 'project';
    out.push({ ...base, kind: `${kind}${record?.status === 'done' ? ' blk--done' : ''}`, fill, drag: movable ? { kind: 'plan', id: p.id } : null });
  }
  for (const e of eventPieces(data, week)) {
    const whole = data.events.find((x) => x.id === e.id);
    const movable = whole.start.slice(0, 10) === whole.end.slice(0, 10) && e.day * DAY + e.start > nowMin;
    const color = data.categories.find((c) => c.key === topCategory(data, e.category) && !c.archived)?.color;
    out.push({ day: e.day, start: e.start, end: e.end, kind: 'event', title: e.title, detail: span(e.start, e.end),
      color, fill: color ? over(color, 0.3) : null, onClick: () => openItem('event', e.id), drag: movable ? { kind: 'event', id: e.id } : null });
  }
  return out;
}

/** A block dropped at `day` and `start` of `week`: an 일정 moves with its push-out, a plan moves and is pinned (CA-11). */
async function moveBlock(block, day, start, week) {
  const data = store.data;
  const length = block.end - block.start;
  const from = stamp(dayKey(week, day), start), to = stamp(dayKey(week, day), start + length);
  if (from <= nowStamp()) { toast('지난 시간으로 옮길 수 없어요.'); refresh(); return; }
  if (block.drag.kind === 'event') {
    const event = data.events.find((e) => e.id === block.drag.id);
    if (!event || event.start <= nowStamp()) { refresh(); return; }
    const moved = { ...event, start: from, end: to };
    const protectedTimes = lifeUnder(data, moved);
    if (protectedTimes.length && !(await ask({ title: '보호 일정과 겹침', text: `${protectedTimes.join(', ')} 시간대와 겹쳐요. 이대로 옮길까요?`, confirm: '옮기기' }))) return;
    if (store.data.events.find((e) => e.id === event.id) !== event || from <= nowStamp()) { refresh(); return; }
    const out = saveEvent(store.data, moved, nowStamp());
    if (out.error) { toast(`${out.with.title}${josa(out.with.title, '과/와')} 시간이 겹쳐요.`); refresh(); return; }
    await store.write(out.patch, { undo: '일정 옮기기', log: { kind: 'schedule', summary: `일정 이동 완료${out.pushed.length ? `, 계획 ${out.pushed.length}개 제외` : ''}` } });
    const notes = [out.pushed.length ? `계획 ${out.pushed.length}개가 빠졌어요.` : '', out.restored.length ? `계획 ${out.restored.length}개가 돌아왔어요.` : ''].filter(Boolean).join(' ');
    toast(`일정을 옮겼어요.${notes ? ` ${notes}` : ''}`, { label: '되돌리기', run: undoLast });
    return;
  }
  const result = placePlan(store.data, { id: block.drag.id, date: dayKey(week, day), start, end: start + length }, nowStamp());
  if (!result.patch) { toast(result.error); refresh(); return; }
  await writePlan(result.patch, true);
}

export function renderTodayCalendar({ header, root }) {
  const data = store.data;
  const today = now();
  const todayKey = dateKey(today);
  if (!view.week) {
    view.week = mondayOf(today);
    view.day = (today.getDay() + 6) % 7;
  }
  const mode = view.mode;
  const week = view.week;
  const doc = store.find('weeks', week);
  const thisWeek = mondayOf(today);
  const todayIndex = thisWeek === week ? (today.getDay() + 6) % 7 : -1;

  const date = dayKey(week, view.day);
  if (view.expandedMemoDate !== date) view.expandedMemoDate = null;
  const month = date.slice(0, 7);
  const [year, monthNumber, dayNumber] = date.split('-').map(Number);
  const titles = { day: `${monthNumber}월 ${dayNumber}일 ${DAY_NAMES[view.day]}`,
    week: `${monthDay(week)}–${monthDay(dayKey(week, 6))}`, month: `${year}년 ${monthNumber}월`, year: `${year}년` };
  const unit = { day: '날', week: '주', month: '달', year: '해' }[mode];
  const step = (n) => showDate(stepDate(date, mode, n), mode);
  const selectDay = (key) => showDate(key, 'day');
  const openMemo = (id) => openItem('memo', id);
  const list = store.settings.todayStyle === 'list';
  const includesToday = { day: date === todayKey, week: week === thisWeek,
    month: month === todayKey.slice(0, 7), year: year === today.getFullYear() }[mode];
  header.append(h('span', { class: 'bar__spacer' }), h('div', { class: 'calendar-tools' },
    mode === 'day' ? iconButton(list ? 'timeline' : 'list', list ? '시간표로 보기' : '목록으로 보기',
      () => store.setSettings({ todayStyle: list ? 'timeline' : 'list' })) : null,
    iconButton('search', '일정 검색', () => openItem('search'))));

  root.append(h('header', { class: 'calendar-heading' }, h('div', { class: 'calendar-nav' },
    h('h1', { class: 'calendar-nav__date' }, button(titles[mode], () => jumpToDate(date, mode), { kind: 'plain', label: `${titles[mode]}, 날짜로 이동` })),
    includesToday ? null : button('오늘', () => showDate(todayKey, mode), { kind: 'plain', small: true }),
    iconButton('back', `이전 ${unit}`, () => step(-1)),
    iconButton('next', `다음 ${unit}`, () => step(1))),
  h('div', { class: 'modes' }, segmented({
    options: [['day', '일'], ['week', '주'], ['month', '월'], ['year', '년']], value: mode, label: '달력 보기',
    onChange: (value) => showDate(date, value),
  }))));
  if (mode === 'month') { root.append(monthGrid(data, month, todayKey, selectDay, openMemo)); return; }
  if (mode === 'year') { root.append(yearGrid(year, todayKey, (key) => showDate(key, 'month'))); return; }
  if (mode === 'day' && list) { renderDayList(root, date); return; }
  homeHint(root);

  // Memos of the day, or of the week.
  const days = mode === 'day' ? [view.day] : [0, 1, 2, 3, 4, 5, 6];
  const memos = data.memos.filter((m) => days.some((d) => m.start <= dayKey(week, d) && dayKey(week, d) <= m.end));
  const expanded = view.expandedMemoDate === date;
  const memoLane = mode === 'day' && memos.length ? dayMemoLane(
    memos.map((item) => ({ ...item, color: categoryLook(data, item.category).color })), expanded, () => {
      view.expandedMemoDate = expanded ? null : date;
      refresh();
      requestAnimationFrame(() => root.querySelector('.day-memo-toggle button')?.focus({ preventScroll: true }));
    }, openMemo) : null;

  const heads = mode === 'week' ? days.map((d) => ({
    text: DAY_NAMES[d][0], sub: String(Number(dayKey(week, d).slice(8))), today: d === todayIndex,
    onClick: () => selectDay(dayKey(week, d)),
  })) : null;
  const grid = timeGrid({
    days, heads, blocks: gridBlocks(data, doc, week),
    lane: mode === 'week' && memos.length ? h('div', { class: 'week-memos' }, memoBars(memos, week, selectDay, openMemo)) : null,
    now: todayIndex >= 0 ? { day: todayIndex, minute: today.getHours() * 60 + today.getMinutes() } : null,
    onEmpty: (d, minute) => openItem('event', null, { date: dayKey(week, d), start: minute }),
    onMove: (block, d, start) => moveBlock(block, d, start, week),
    label: `${weekTitle(week)} 시간표`,
  });
  const viewport = h('div', { class: 'calendar-scroll', tabindex: 0, 'aria-label': '시간표 스크롤' }, grid);
  root.append(h('div', { class: 'calendar-timeline' }, memoLane, viewport));
  const available = innerHeight - viewport.getBoundingClientRect().top - scrollY - document.getElementById('tabbar').offsetHeight;
  viewport.style.height = `${Math.max(250, available - 8)}px`;

  // First look at a day or week starts at the morning, or an hour before now this week.
  const key = `${week}:${mode}:${mode === 'day' ? view.day : ''}`;
  const savedScroll = view.scrolled?.key === key ? view.scrolled.top : null;
  const minute = todayIndex >= 0 && (mode === 'week' || todayIndex === view.day) ? Math.max(0, today.getHours() * 60 - 60) : 7 * 60;
  viewport.scrollTop = savedScroll ?? minute / DAY * grid.querySelector('.grid__body').offsetHeight;
  viewport.addEventListener('scroll', () => { if (viewport.isConnected) view.scrolled = { key, top: viewport.scrollTop }; });
}

export function renderPlan({ root }) {
  const data = store.data;
  const today = now();
  const week = mondayOf(today);
  const doc = store.find('weeks', week);
  root.append(h('h1', { class: 'display-title plan-title' }, 'Plan'));

  const minute = nowIn(week, today);
  const report = doc?.usual.slots.length ? weekReport(data, doc, minute) : null;
  const hasBaseline = data.slots.length > 0;
  const changed = doc && usualChanged(data, doc);
  if (report) root.append(renderBalanceCard(data, week, report));
  const list = weeklyItems(data, doc);
  if (list) root.append(list);
  if (!report || changed) root.append(h('section', { class: 'plan-week plan-week--setup' },
    h('h2', null, '이번 주'),
    !hasBaseline ? h('p', { class: 'note' }, '보통 주에 반복할 시간을 먼저 등록하세요.') : null,
    hasBaseline && !doc ? button('이번 주 채우기', () => ensureWeek(week), { kind: 'primary', wide: true }) : null,
    hasBaseline && changed ? button('이번 주 다시 채우기', () => refill(doc), { kind: 'quiet', wide: true }) : null,
    !hasBaseline ? button('일정 계획하기', () => openItem('usualWeek'), { kind: 'primary', wide: true }) : null));
}

function weeklyItems(data, doc) {
  if (!doc) return null;
  const counts = new Map();
  for (const plan of doc.plans) {
    if (plan.state === 'planned') counts.set(plan.item, (counts.get(plan.item) ?? 0) + 1);
  }
  const activeProjects = data.projects.filter((p) => !p.archived && ['focus', 'maintain'].includes(p.status));
  const itemRow = (icon, title, detail, fact, open) => h('button', { type: 'button', class: 'plan-list__row', onclick: open },
    svg(icon, 17), h('span', null, h('strong', null, title), detail ? h('small', null, detail) : null),
    fact ? h('small', { class: 'plan-list__fact' }, fact) : null, svg('next', 14));
  const projectRows = (project) => {
    const tasks = data.tasks.filter((task) => task.project === project.key && task.status !== 'done' && task.status !== 'hold');
    return [itemRow('project', project.title, null, tasks.length ? `할 일 ${tasks.length}개` : null, () => openItem('project', project.key)),
      ...tasks.map((task) => h('div', { class: 'plan-list__task' }, itemRow('task', task.title,
        task.due ? `${monthDay(task.due.slice(0, 10))}까지` : null,
        task.estimate ? `예상 ${duration(task.estimate)}` : null, () => openItem('task', task.id))))];
  };
  const groups = [['focus', '집중'], ['maintain', '유지']].map(([level, label]) => {
    const projects = activeProjects.filter((p) => p.status === level);
    const routines = data.routines.filter((r) => !r.archived && r.level === level
      && (!r.project || activeProjects.some((p) => p.key === r.project)));
    if (!projects.length && !routines.length) return null;
    return h('section', { class: 'plan-list', 'aria-label': label }, h('h3', null, label), projects.flatMap(projectRows),
      routines.map((routine) => itemRow('routine', routine.title, counts.get(routine.key) ? `이번 주 ${counts.get(routine.key)}회 배치` : null,
        routine.weeklyTarget ? `주 ${routine.weeklyTarget}회` : null, () => openItem('routine', routine.key))));
  }).filter(Boolean);
  return groups.length ? h('section', { class: 'plan-items' }, h('h2', null, '이번 주'), groups) : null;
}

/** On an iPhone or iPad Safari page, once: how to put the app on the home screen, where it opens like an app. */
function homeHint(root) {
  const ios = /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  if (!ios || navigator.standalone || store.settings.homeHintDismissed) return;
  root.append(h('div', { class: 'notice notice--stack hint' },
    h('p', null, 'Safari 공유 메뉴에서 ‘홈 화면에 추가’를 눌러 주세요.'),
    button('확인', () => store.setSettings({ homeHintDismissed: true }), { kind: 'quiet', small: true })));
}

async function refill(doc) {
  const ok = await ask({
    title: `${weekTitle(doc.week)} 다시 채우기`,
    text: '바뀐 보통 주를 기준으로 지금부터의 계획을 다시 채워요. 이미 시작했거나 기록한 계획과 일정은 그대로 둬요.',
    confirm: '다시 채우기',
  });
  if (!ok) return;
  const next = refillWeek(store.data, doc, nowIn(doc.week, now()));
  await store.write({ put: { weeks: [next] } }, { undo: '다시 채우기', log: { kind: 'baseline', summary: `${weekTitle(doc.week)}${josa(weekTitle(doc.week), '을/를')} 보통 주로 다시 채우기 완료` } });
  toast('바뀐 시간표로 이번 주를 다시 채웠어요.', { label: '되돌리기', run: undoLast });
}

export async function undoLast() {
  const out = await store.undo();
  if (out.ok) toast('되돌렸어요.');
  else if (out.reason === 'recorded') toast('이후에 기록한 계획이 있어 되돌릴 수 없어요.');
  else if (out.reason === 'changed') toast('이후에 수정한 내용이 있어 되돌릴 수 없어요.');
}
