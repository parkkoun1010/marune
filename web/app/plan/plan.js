// Today owns the calendar. Plan uses the same saved week to review and adjust plans.

import { clampZoom } from '../../core/calendar-layout.js';
import { shiftMemo } from '../../core/calendar.js';
import { addDays, dateKey, daysBetween, dayKey, mondayOf, parseStamp } from '../../core/time.js';
import { makeReport } from '../../core/replan.js';
import { readWeek } from '../../core/week.js';
import { now } from '../clock.js';
import { dayTimeline, putDown, weekTimeline } from '../grid.js';
import { categoryLook } from '../manage/logic.js';
import { blockRows } from '../reflect/logic/today.js';
import { recordMark } from '../reflect/mark.js';
import { renderDayList } from '../reflect/today.js';
import { currentTab, go, openItem, refresh } from '../shell.js';
import { store } from '../store.js';
import { ask, button, h, iconButton, notice, openDatePicker, segmented } from '../ui.js';
import { ensureWeek } from '../weeks.js';
import { dayLabel, dayMemoLane, memoBars, monthGrid, yearGrid } from './calendar.js';
import { blockMenu, blockTimes, cancelBlock, dropBlock, duplicateBlock, noticeText } from './logic/drag.js';
import { overlapText } from './logic/event.js';
import { dateTitle, goToday, heading, initialHour, pickDate, setMode, step, timelineDays, weekdayLabel } from './logic/timeline.js';

/**
 * Where Today's calendar is: the chosen date (`week`, and `day` from 0 for Monday), which stays when the view changes;
 * the month 월 and 년 show (`month`, 'YYYY-MM', null for the chosen date's); and the minute at the top of 일 and of 주
 * (`dayTop`, `weekTop`), null until a day or a week first opens.
 */
export const view = { week: null, day: 0, mode: 'day', month: null, dayTop: null, weekTop: null, expandedMemoDate: null, today: null };

export async function showWeek(week, day = null) {
  const today = now();
  view.week = week;
  view.day = day ?? (mondayOf(today) === week ? (today.getDay() + 6) % 7 : 0);
  refresh();
  await ensureWeek(week);
}

/** Where the calendar is, as logic/timeline.js moves it. */
function position() {
  const date = dayKey(view.week, view.day);
  return { date, month: view.month ?? date.slice(0, 7), mode: view.mode };
}

/** Puts the calendar at `pos`. 주 that opens again where it was scrolled to the top opens at a day's first hour (T21). */
function show(pos) {
  if (pos.mode === 'week' && view.mode !== 'week' && !(view.weekTop > 0)) view.weekTop = null;
  view.month = pos.month;
  return showDate(pos.date, pos.mode);
}

function showDate(date, mode) {
  const week = mondayOf(date);
  const day = daysBetween(week, date);
  view.mode = mode;
  if (mode === 'day' || mode === 'week') return showWeek(week, day);
  Object.assign(view, { week, day });
  refresh();
}

export function openCalendarDate(date) {
  if (date) void showDate(date, 'day');
  if (currentTab() !== 'today') go('today');
}

/**
 * On coming back to Today from another tab or the app (shell.js onReturn): when the day turned while 일 showed the day
 * that was today, it shows the new today, and any other date stays, as iOS's readAgain (T69).
 */
export function followToday() {
  const today = dateKey(now());
  if (!view.week || view.today === today) return;
  const followed = view.mode === 'day' && dayKey(view.week, view.day) === view.today;
  view.today = today;
  if (followed) void showDate(today, 'day');
}

let memo = { key: null, report: null };

/** The week's 이번 주 맞추기 report, made again only when something it reads has changed. */
export function weekReport(data, doc, nowMinute) {
  const key = [doc, data.events, data.records, data.tasks, data.slots, data.routines, data.projects, data.categories, data.life, nowMinute];
  if (!memo.key || key.some((k, i) => k !== memo.key[i])) memo = { key, report: makeReport(readWeek(data, doc, nowMinute)) };
  return memo.report;
}

export const nowStamp = () => {
  const d = now();
  return `${dateKey(d)}T${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
};

let shownShape = null;

/** A 메모 dragged `days` on 월. iOS's notice names it and its first day, with 되돌리기; failing, iOS's words (T56). */
async function moveMemo(memo, days) {
  const moved = shiftMemo(memo, days);
  const id = await store.write({ put: { memos: [moved] } }, { undo: '메모 옮기기', log: { kind: 'schedule', summary: '메모 이동 완료' } }).catch(() => null);
  if (!id) { notice('날짜를 바꾸지 못했어요. 다시 시도해 주세요.'); return; }
  notice(`${moved.title}, ${dayLabel(moved.start)}`, () => undoTo(id));
}

/**
 * What 일 and 주 edit through (grid.js), as iOS's CalendarGridEditing (CA-11): each change is written at once, and the
 * notice at the bottom says what it did, with 되돌리기 (T53, T54).
 */
const edit = {
  times: (ref) => blockTimes(store.data, ref),
  // A long press's hour opens + 일정 there, its name to type (T39, A6).
  create: (interval) => openItem('event', null, { date: interval.start.slice(0, 10), start: parseStamp(interval.start).minute }),
  save: saveDrop,
  duplicate: duplicateLifted,
  cancel: cancelLifted,
};

/**
 * A lifted block let go at `times`, as iOS's ScheduleBlockTimeChange with .allow: nothing under it is refused, asked
 * about, pushed out, or given back (T48–T50), but a fixed 보호 일정 is asked about once (T51); refused, iOS's words
 * (T56). Resolves where the block now stands, or null for it to go back.
 */
async function saveDrop(lifted, times) {
  let out = dropBlock(store.data, lifted.ref, times, nowStamp());
  if (out.review) {
    if (!(await ask({ title: '보호 일정과 겹쳐요', text: overlapText(out.review), confirm: '바꾸기', cancel: '취소' }))) return null;
    out = dropBlock(store.data, lifted.ref, times, nowStamp(), out.review);
  }
  if (out.refusal) { notice(out.refusal); return null; }
  const event = lifted.ref.kind === 'event';
  const id = await store.write(out.patch, { undo: event ? '일정 옮기기' : '계획 옮기기',
    log: { kind: 'schedule', summary: event ? '일정 이동 완료' : '계획 이동 완료' } }).catch(() => null);
  if (!id) { notice('시간을 바꾸지 못했어요. 다시 시도해 주세요.'); return null; }
  notice(noticeText(lifted.block.title, times, lifted.stored), () => undoTo(id));
  return { ref: { kind: lifted.ref.kind, id: out.id }, interval: times };
}

/** 복제 from the menu (T46): the same 일정 again at its time; the notice can take it back. Resolves the copy's ref. */
async function duplicateLifted(lifted) {
  const out = duplicateBlock(store.data, lifted.ref);
  const id = out && await store.write(out.patch, { undo: '일정 복제', log: { kind: 'schedule', summary: '일정 복제 완료' } }).catch(() => null);
  if (!id) { notice('복제하지 못했어요. 다시 시도해 주세요.'); return null; }
  notice(`${lifted.block.title} 복제함`, () => undoTo(id));
  return out.ref;
}

/** 삭제 or 계획 취소 from the menu (T46), asked first in iOS's words; done, nothing more is said. */
async function cancelLifted(lifted) {
  const choices = blockMenu(lifted.block);
  if (!(await ask({ title: choices.question, confirm: choices.cancel, cancel: '닫기', danger: true }))) return false;
  const out = cancelBlock(store.data, lifted.ref, nowStamp());
  const id = out && await store.write(out.patch, { undo: out.undo, log: { kind: 'schedule', summary: out.summary } }).catch(() => null);
  if (!id) notice('지우지 못했어요. 다시 시도해 주세요.');
  return Boolean(id);
}

/** 되돌리기 on the notice, as iOS's undoLast: the write `id` is taken back without a word, or iOS's words say it could not be (T55). */
async function undoTo(id) {
  putDown();
  const out = await store.undo(id).catch(() => ({ ok: false }));
  if (!out.ok) notice('되돌리지 못했어요. 그사이 일정이 바뀌었어요.');
}

export function renderTodayCalendar({ header, root }) {
  const data = store.data;
  const today = now();
  const todayKey = dateKey(today);
  if (!view.week) {
    view.week = mondayOf(today);
    view.day = (today.getDay() + 6) % 7;
    view.today = todayKey;
  }
  const pos = position();
  const { mode, date } = pos;
  if (view.expandedMemoDate !== date) view.expandedMemoDate = null;
  const { title, unit, holdsToday } = heading(pos, todayKey);
  const openMemo = (id) => openItem('memo', id);
  const list = store.settings.todayStyle === 'list';
  // Another view puts a lifted block down, as iOS's calendar does when its mode changes.
  const shape = mode === 'day' && list ? 'list' : mode;
  if (shape !== shownShape) putDown();
  shownShape = shape;
  header.append(h('span', { class: 'bar__spacer' }), h('div', { class: 'calendar-tools' },
    mode === 'day' ? iconButton(list ? 'timeline' : 'list', list ? '시간표로 보기' : '목록으로 보기', () => {
      // Back from the list, the hours open anew where a day first opens, as iOS's do (T21).
      if (list) Object.assign(view, { dayTop: null, weekTop: null });
      store.setSettings({ todayStyle: list ? 'timeline' : 'list' });
    }) : null,
    iconButton('search', '검색', () => openItem('search'))));

  // The title opens a date picker that moves the calendar at each pick (T5); ‹ › and 오늘 move as iOS's (T6, T7).
  const titleButton = button(title, () => openDatePicker(titleButton, { value: position().date, today: todayKey, label: '날짜 선택',
    onPick: (key) => show(pickDate(position(), key)) }), { kind: 'plain' });
  titleButton.setAttribute('aria-description', '두 번 탭하면 날짜 선택기가 열려요');
  root.append(h('header', { class: 'calendar-heading' }, h('div', { class: 'calendar-nav' },
    h('h1', { class: 'calendar-nav__date' }, titleButton),
    holdsToday ? null : button('오늘', () => show(goToday(pos, todayKey)), { kind: 'plain', small: true }),
    iconButton('back', `이전 ${unit}`, () => show(step(pos, -1))),
    iconButton('next', `다음 ${unit}`, () => show(step(pos, 1)))),
  h('div', { class: 'modes' }, segmented({
    options: [['day', '일'], ['week', '주'], ['month', '월'], ['year', '년']], value: mode, label: '보기',
    onChange: (value) => show(setMode(pos, value)),
  }))));
  if (mode === 'month') {
    root.append(monthGrid(data, pos.month, todayKey, (key) => show({ ...pos, date: key, mode: 'day' }), openMemo,
      (key) => openItem('memo', null, { date: key }), moveMemo, { selected: date, step: (n) => show(step(position(), n)) }));
    return;
  }
  if (mode === 'year') {
    root.append(yearGrid(Number(pos.month.slice(0, 4)), todayKey, (key) => show({ ...pos, month: key.slice(0, 7), mode: 'month' })));
    return;
  }
  if (mode === 'day' && list) { renderDayList(root, date); return; }
  homeHint(root);

  const nowS = nowStamp();
  const wrap = h('div', { class: 'calendar-timeline' });
  root.append(wrap);
  // The hours take the screen from where they start (`top`) down to the tab bar.
  const fit = (top) => Math.max(250, innerHeight - top - scrollY - document.getElementById('tabbar').offsetHeight - 8);
  const common = {
    date, today: todayKey, now: today.getHours() * 60 + today.getMinutes(), zoom: clampZoom(store.settings.calendarZoom),
    edit, onBlock: (b) => openItem(b.ref.kind, b.ref.id),
    onPeek: (key) => { titleButton.textContent = heading({ ...pos, date: key }, todayKey).title; }, onZoom: keepZoom,
  };
  let hours, shown;
  if (mode === 'day') {
    // The day's 메모 over its hours (DayAllDayLane), and two days either side of it to swipe to (T22).
    const memos = data.memos.filter((m) => m.start <= date && date <= m.end);
    const expanded = view.expandedMemoDate === date;
    if (memos.length) {
      wrap.append(dayMemoLane(memos.map((item) => ({ ...item, color: categoryLook(data, item.category).color })), expanded, () => {
        view.expandedMemoDate = expanded ? null : date;
        refresh();
        requestAnimationFrame(() => root.querySelector('.day-memo-toggle button')?.focus({ preventScroll: true }));
      }, openMemo));
    }
    shown = [-2, -1, 0, 1, 2].map((n) => addDays(date, n));
    const days = timelineDays(data, shown, nowS);
    // 일 takes each block's record from a mark at its top right, as iOS's time grid (T26).
    const rows = new Map();
    const rowsOf = (key) => rows.get(key) ?? rows.set(key, new Map(blockRows(data, key, nowS).map((r) => [r.id, r]))).get(key);
    view.dayTop ??= initialHour(date, nowS, days.get(date).blocks) * 60;
    hours = dayTimeline(wrap, { ...common, dates: shown, days, dayOf: (key) => timelineDays(data, [key], nowS).get(key),
      top: view.dayTop, height: fit(wrap.getBoundingClientRect().bottom),
      mark: (b, height) => (rowsOf(b.date).has(b.id) ? recordMark(rowsOf(b.date).get(b.id), { height }) : null),
      onBand: (band) => openItem('life', band.id), onTurn: (key) => showDate(key, 'day'), onTop: (top) => { view.dayTop = top; } });
  } else {
    // Five weeks of days, from two weeks before the chosen date's, the chosen date first (T57, T58).
    const first = addDays(mondayOf(date), -14);
    const dates = Array.from({ length: 35 }, (_, i) => addDays(first, i));
    const days = timelineDays(data, dates, nowS);
    const memos = data.memos.filter((m) => m.start <= dates[34] && m.end >= first);
    view.weekTop ??= initialHour(date, nowS, days.get(date).blocks) * 60;
    hours = weekTimeline(wrap, { ...common, dates, days, top: view.weekTop, height: fit(wrap.getBoundingClientRect().bottom),
      heads: dates.map((key) => {
        const count = memos.filter((m) => m.start <= key && key <= m.end).length;
        return { text: weekdayLabel(key), label: `${dateTitle(key)}, 일간 보기`, lane: count ? `메모 ${count}개` : null };
      }),
      bars: memoBars(data, memos, first, openMemo, { days: 35 }),
      onDay: (key) => show({ ...position(), date: key, mode: 'day' }), onLead: (key) => showDate(key, 'week'),
      onTop: (top) => { view.weekTop = top; } });
    shown = Array.from({ length: 7 }, (_, i) => addDays(date, i));
  }
  // The first time the app opens, its fonts come after this and can move where the hours start.
  document.fonts?.ready.then(() => { if (hours.isConnected) hours.style.height = `${fit(hours.getBoundingClientRect().top)}px`; });
  // A later week gets its plans the first time Today shows it (weeks.js): here once a page or a column can show it.
  for (const week of new Set(shown.map(mondayOf))) if (!store.find('weeks', week)) void ensureWeek(week);
}

/** A pinch's zoom, kept for 일 and 주 alike as iOS keeps CalendarGridZoom (T20). */
function keepZoom(zoom) {
  if (zoom !== store.settings.calendarZoom) store.setSettings({ calendarZoom: zoom });
}

/** On an iPhone or iPad Safari page, once: how to put the app on the home screen, where it opens like an app. */
function homeHint(root) {
  const ios = /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  if (!ios || navigator.standalone || store.settings.homeHintDismissed) return;
  root.append(h('div', { class: 'notice notice--stack hint' },
    h('p', null, 'Safari 공유 메뉴에서 ‘홈 화면에 추가’를 눌러 주세요.'),
    button('확인', () => store.setSettings({ homeHintDismissed: true }), { kind: 'quiet', small: true })));
}
