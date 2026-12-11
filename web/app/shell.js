// The app around the screens: the three tabs, the top bar with 관리, the + button, first run, and the clock. Screens
// do not build any of this; they register into it (web/app/CONTRACT.md).

import { mondayOf } from '../core/time.js';
import { siteFunnel } from '../js/funnel.js';
import { bindLaunchSignup, launchNoticeSeen, rememberLaunchNotice } from '../js/launch-notice.js';
import { openAccount, openAccountCalendar, prepareAccount, renderAccountSignIn, startAccountAutosave } from './account.js';
import { now } from './clock.js';
import { pausedSetupGuide, showFirstUseCoach } from './coach.js?v=20261210-ios-parity';
import { openAppFeedback } from './feedback.js';
import { openManagementMenu } from './manage/menu.js';
import { store } from './store.js';
import { track } from './track.js';
import { ensureWeek } from './weeks.js';

export { now };
import { button, closeAllSheets, h, iconButton, openSheet, popPushed, restorePushed, stowPushed, svg } from './ui.js';

const TABS = [['today', 'Today', 'today'], ['plan', 'Plan', 'plan'], ['reflect', 'Reflect', 'reflect']];
const tabs = new Map();
const manageEntries = [];
const addEntries = [];
const entryParams = new URLSearchParams(location.search);
const requestedTab = entryParams.get('tab');
let current = TABS.some(([id]) => id === requestedTab) ? requestedTab : 'today';
let scheduled = false;
let drawHeld = () => false;
let drawWaits = false;
let booted = false;
let coach = null;

// ---- registration

/**
 * A tab's screen. id: 'today' | 'plan' | 'reflect'. render({ header, root }) fills the bar's title side and the page;
 * onReturn(), if given, runs before the tab is drawn again on coming back to it from another tab or the app.
 */
export function registerTab(id, { render, onReturn = null }) {
  tabs.set(id, { render, onReturn });
  if (booted && id === current) schedule();
}

/** A row in 관리: { id, title, order, open() }. open() usually calls openSheet({ full: true, ... }). */
export function registerManage(entry) {
  manageEntries.push(entry);
  manageEntries.sort((a, b) => a.order - b.order);
}

/** A choice under +: { id, title, detail, icon, order, open(onBack) }. */
export function registerAdd(entry) {
  addEntries.push(entry);
  addEntries.sort((a, b) => a.order - b.order);
}

const openers = new Map();

/** How to open one kind of thing from anywhere: fn(id, options) opens it, usually as a sheet. */
export function registerOpen(kind, fn) {
  openers.set(kind, fn);
}

/** Opens a thing by kind and id through its registered opener; false when no opener is registered. `options` go along. */
export function openItem(kind, id = null, options = {}) {
  const fn = openers.get(kind);
  if (!fn) return false;
  fn(id, options);
  return true;
}

/** Draws the current tab again without a store change, keeping the scroll position. */
export function refresh() {
  schedule();
}

// What Today and Plan keep while another tab shows: the screens pushed on them (관리) and where the page was scrolled.
const kept = new Map();
const scrolls = new Map();

/**
 * Shows `tab`. Today and Plan come back as they were left, with their date, view, scroll, and any 관리 they pushed;
 * Reflect is built anew each time, as iOS keeps the first two and rebuilds Reflect (N2). The tab shown is drawn again
 * from its top.
 */
export function go(tab) {
  if (tab === current) {
    scrollTo(0, 0);
    render();
    return;
  }
  const pushed = stowPushed();
  if (current === 'reflect') for (const entry of pushed) entry.close({ immediate: true });
  else {
    kept.set(current, pushed);
    scrolls.set(current, scrollY);
  }
  current = tab;
  restorePushed(kept.get(tab) ?? []);
  kept.delete(tab);
  tabs.get(tab)?.onReturn?.();
  render();
  scrollTo(0, tab === 'reflect' ? 0 : scrolls.get(tab) ?? 0);
}

/** A tap on a tab: another tab shows it; the tab shown goes back to its first screen, and at it nothing happens (N3). */
function tapTab(tab) {
  if (tab === current) popPushed();
  else go(tab);
}

export const currentTab = () => current;

// ---- drawing

const els = {};
const replayHintKey = () => `marune.app.setupCoachReplayHintSeen:${store.scope}`;

export function replaySetupGuide() {
  if (!store.settings.onboarded || coach || els.launchNotice.open) return;
  hideReplayHint();
  const pause = pausedSetupGuide(store.scope);
  function play(resume = null) {
    closeAllSheets();
    showCoach(true, resume);
  }
  if (!pause) { play(); return; }
  openSheet({ title: '첫 시간표 안내', render(body) {
    body.append(h('div', { class: 'actions' },
      button('이어서 보기', () => play(pause), { kind: 'primary', wide: true }),
      button('처음부터 보기', () => play(), { kind: 'quiet', wide: true })));
  } });
}

function hideReplayHint() {
  els.replayHint.hidden = true;
  els.replay.removeAttribute('aria-describedby');
}

function showReplayHint() {
  const key = replayHintKey();
  try {
    if (localStorage.getItem(key)) return;
    localStorage.setItem(key, '1');
  } catch { /* Show the hint in this session if storage is unavailable. */ }
  els.replayHint.hidden = false;
  els.replay.setAttribute('aria-describedby', 'replay-hint-copy');
  els.replay.focus({ preventScroll: true });
}

function schedule() {
  if (scheduled) return;
  scheduled = true;
  requestAnimationFrame(() => {
    scheduled = false;
    if (drawHeld()) { drawWaits = true; return; }
    render();
  });
}

/**
 * A draw would drop what a finger holds, drags, swipes or pinches on Today's 일 and 주 (grid.js): while `held()` is
 * true a store change or the clock's minute draws nothing, and drawWaiting() then draws what waited.
 */
export function holdDraws(held) {
  drawHeld = held;
}

export function drawWaiting() {
  if (!drawWaits) return;
  drawWaits = false;
  schedule();
}

function showCoach(fresh = false, resume = null) {
  if (!store.settings.onboarded || coach || els.launchNotice.open) return;
  const url = new URL(location.href);
  const guide = url.searchParams.get('guide');
  if (guide === 'setup' || guide === 'reset') {
    if (guide === 'reset') {
      try { localStorage.removeItem(replayHintKey()); } catch { /* The guide still starts in this tab. */ }
    }
    fresh = true;
    url.searchParams.delete('guide');
    history.replaceState(history.state, '', url);
  }
  coach = showFirstUseCoach({ fresh, resume, scope: store.scope, manage: els.manage,
    openDrawer: openManagement, onFinish: ({ dismissed }) => {
      coach = null;
      els.replay.hidden = false;
      if (dismissed) showReplayHint();
    } });
  els.replay.hidden = Boolean(coach);
  if (coach) hideReplayHint();
}

function tabButtons(onSelect) {
  return TABS.map(([id, label, icon]) => h('button', { type: 'button', class: 'tab', data: { tab: id },
    'aria-current': current === id ? 'page' : 'false', onclick: () => onSelect(id) }, svg(icon), h('span', null, label)));
}

/** 관리, pushed into the tab shown with the bar of tabs still under it, as iOS's ≡ (N5). */
function openManagement(options) {
  return openManagementMenu(manageEntries, { onAdd: () => openAdd() }, options);
}

function showLaunchNotice() {
  if (launchNoticeSeen()) return;
  const notice = els.launchNotice;
  const close = notice.querySelector('.launch-notice__close');
  close.append(svg('close', 20));
  close.addEventListener('click', () => notice.close());
  bindLaunchSignup(notice.querySelector('form'), siteFunnel());
  notice.addEventListener('close', () => {
    if (booted) showCoach();
  });
  notice.showModal();
  rememberLaunchNotice();
}

function render() {
  // A reset, here or in another tab, leaves the calendar not set up: opening it again sets it up (boot).
  if (!store.settings.onboarded) {
    location.reload();
    return;
  }
  els.boot.hidden = true;
  els.app.hidden = false;
  els.view.dataset.screen = current;
  for (const b of els.tabbar.children) b.setAttribute('aria-current', b.dataset.tab === current ? 'page' : 'false');
  const y = scrollY;
  els.title.textContent = '';
  els.view.textContent = '';
  const tab = tabs.get(current);
  if (tab) tab.render({ header: els.title, root: els.view });
  else els.view.append(h('p', { class: 'empty' }, '화면 준비 중'));
  scrollTo(0, y);
}

/** The + menu, with the row of `focusId` focused; + 일정's 하나 더 추가 opens it again. */
export function openAdd(focusId = null) {
  if (addEntries.length === 1) { addEntries[0].open(); return; }
  openSheet({
    title: '무엇을 추가할까요?',
    className: 'sheet--direct-add',
    render(body, close) {
      const rows = addEntries.map((e) => {
        const protectedTime = e.id === 'life';
        return h('button', { type: 'button', class: `add-row${protectedTime ? ' add-row--protected' : ''}`,
          'aria-label': e.title, 'aria-describedby': `add-detail-${e.id}`, data: { addKind: e.id }, onclick: () => {
            close({ immediate: true });
            e.open(() => openAdd(e.id));
          } }, h('span', { class: 'add-row__icon' }, svg(e.icon, 20)),
          h('span', { class: 'add-row__copy' }, h('strong', null, e.title), h('span', { id: `add-detail-${e.id}` }, e.detail)),
          svg('next', 16));
      });
      const protect = rows.findIndex((el) => el.dataset.addKind === 'life');
      if (protect > 0) rows.splice(protect, 0, h('hr', { class: 'add-list__divider' }));
      body.append(h('div', { class: 'add-list' }, rows));
      if (focusId) body.querySelector(`[data-add-kind="${focusId}"]`)?.focus({ preventScroll: true });
    },
  });
}

function requestPersistence() {
  navigator.storage?.persist?.().catch(() => {});
}

async function boot() {
  els.boot = document.getElementById('boot');
  els.app = document.getElementById('app');
  els.start = document.getElementById('start');
  els.launchNotice = document.getElementById('launch-notice');
  els.title = document.getElementById('bar-title');
  els.view = document.getElementById('view');
  els.tabbar = document.getElementById('tabbar');
  const manage = iconButton('menu', '관리', () => {
    if (coach) coach.openManage();
    else openManagement();
  });
  manage.setAttribute('aria-haspopup', 'dialog');
  const replay = h('button', { type: 'button', class: 'icon-btn bar__replay', onclick: replaySetupGuide,
    'aria-label': '설명 다시 보기', title: '설명 다시 보기' }, h('img', { src: '../assets/iru.png', width: 30, height: 30, alt: '' }));
  function dismissReplayHint() {
    hideReplayHint();
    replay.focus({ preventScroll: true });
  }
  const replayHint = h('aside', { class: 'bar__replay-hint', hidden: true },
    h('p', { id: 'replay-hint-copy' }, '다시 설명을 보고 싶으면 이 버튼을 누르세요.'),
    iconButton('close', '다시 보기 안내 닫기', dismissReplayHint));
  const replayWrap = h('div', { class: 'bar__replay-wrap', onkeydown: (event) => {
    if (event.key === 'Escape' && !replayHint.hidden) dismissReplayHint();
  } }, replay, replayHint);
  const feedback = iconButton('feedback', '의견 남기기', openAppFeedback);
  feedback.classList.add('bar__feedback');
  feedback.setAttribute('aria-haspopup', 'dialog');
  document.getElementById('bar-manage').append(manage, replayWrap, feedback);
  const add = document.getElementById('add');
  els.manage = manage;
  els.replay = replay;
  els.replayHint = replayHint;
  els.add = add;
  add.append(svg('plus', 26));
  add.addEventListener('click', () => openAdd());
  els.tabbar.append(...tabButtons(tapTab));
  // Coming back to the app reads the tab shown again, as iOS's return to the foreground (T69).
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState !== 'visible' || !booted) return;
    // As iOS's RootView, this week is stamped again on every return (P73).
    ensureWeek(mondayOf(now())).catch(() => {});
    tabs.get(current)?.onReturn?.();
    schedule();
  });
  showLaunchNotice();
  const scope = await prepareAccount();
  if (!scope) {
    els.boot.hidden = true;
    els.app.hidden = true;
    els.start.hidden = false;
    document.body.classList.add('is-start');
    renderAccountSignIn(els.start);
    return;
  }
  // First run (S1): a calendar the account did not fill opens at once on Today with the first-use guide (S23). The web
  // has no first screen; 박건 chose the guide (2026-12-11).
  let firstRun = false;
  try {
    await store.open(scope);
    await openAccountCalendar();
    if (!store.settings.onboarded) {
      await store.completeSetup({});
      firstRun = true;
    }
  } catch (err) {
    els.boot.hidden = true;
    els.app.hidden = true;
    els.start.hidden = false;
    // As iOS (S48): data the app cannot vouch for is left untouched behind 데이터 복구가 필요해요.
    els.start.append(err?.recovery
      ? h('div', { class: 'start' }, h('h1', { class: 'start__title' }, '데이터 복구가 필요해요'),
        h('p', { class: 'start__text' }, '저장된 데이터를 확인하지 못해서 지금은 데이터를 바꿀 수 없어요.'),
        h('p', { class: 'start__text' }, '앱을 다시 실행해도 같은 화면이 보이면 백업을 지우지 말고 문의해 주세요.'))
      : h('div', { class: 'start' }, h('h1', { class: 'start__title' }, 'Marune을 열 수 없어요'),
        h('p', { class: 'start__text' }, '저장된 데이터를 열지 못했어요. 앱을 다시 실행해 주세요.')));
    console.error(err);
    return;
  }
  registerManage({ id: 'account', title: '계정', order: 5, open: openAccount });
  // Each folder's index.js registers its screens. A folder that is not there yet is skipped.
  await Promise.all(['./plan/index.js', './manage/index.js', './reflect/index.js'].map((path) => import(path).catch((err) => {
    if (!/Failed to fetch|Importing a module script failed|error loading dynamically imported module/i.test(String(err))) console.error(path, err);
  })));
  await ensureWeek(mondayOf(now()));
  booted = true;
  startAccountAutosave();
  store.subscribe(schedule);
  track('app_open');
  render();
  showCoach(firstRun);
  if (firstRun) requestPersistence();
}

boot();
