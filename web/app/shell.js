// The app around the screens: the three tabs, the top bar with 관리, the + button, first run, and the clock. Screens
// do not build any of this; they register into it (web/app/CONTRACT.md).

import { mondayOf } from '../core/time.js';
import { siteFunnel } from '../js/funnel.js';
import { bindLaunchSignup, launchNoticeSeen, rememberLaunchNotice } from '../js/launch-notice.js';
import { openAccount, openAccountCalendar, prepareAccount, renderAccountSignIn, startAccountAutosave } from './account.js';
import { now } from './clock.js';
import { pausedSetupGuide, rememberFirstUseComplete, showFirstUseCoach } from './coach.js?v=20261208-guide-anchor';
import { openAppFeedback } from './feedback.js';
import { openManagementMenu } from './manage/menu.js';
import { store } from './store.js';
import { track } from './track.js';
import { ensureWeek } from './weeks.js';

export { now };
import { button, closeAllSheets, h, iconButton, openSheet, svg } from './ui.js';

const TABS = [['today', 'Today', 'today'], ['plan', 'Plan', 'plan'], ['reflect', 'Reflect', 'reflect']];
const tabs = new Map();
const manageEntries = [];
const addEntries = [];
let startScreen = null;
const entryParams = new URLSearchParams(location.search);
const requestedTab = entryParams.get('tab');
let current = TABS.some(([id]) => id === requestedTab) ? requestedTab : 'today';
let scheduled = false;
let booted = false;
let coach = null;

// ---- registration

/** A tab's screen. id: 'today' | 'plan' | 'reflect'. render({ header, root }) fills the bar's title side and the page. */
export function registerTab(id, { render }) {
  tabs.set(id, { render });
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

/**
 * First run, shown while settings.onboarded is false: render(root, finish), then finish with the setup patch.
 */
export function registerStart(def) {
  startScreen = def;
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

export function go(tab) {
  current = tab;
  scrollTo(0, 0);
  render();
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
  requestAnimationFrame(() => { scheduled = false; render(); });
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

function openManagement(options) {
  return openManagementMenu(manageEntries, {
    onAdd: () => openAdd(),
    tabbar: () => h('nav', { class: 'tabbar', 'aria-label': '탭' }, tabButtons((id) => {
      closeAllSheets();
      if (id !== current) go(id);
    })),
  }, options);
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
  els.boot.hidden = true;
  if (!store.settings.onboarded && startScreen) {
    document.body.classList.add('is-start');
    els.app.hidden = true;
    els.start.hidden = false;
    els.start.textContent = '';
    startScreen.render(els.start, async (patch, { guide = false } = {}) => {
      if (patch) await store.completeSetup(patch, { kind: 'baseline', summary: '초기 시간표 저장' });
      else await store.completeSetup({});
      if (!guide) rememberFirstUseComplete(store.scope);
      requestPersistence();
      go('today');
      showCoach(guide);
    });
    return;
  }
  document.body.classList.remove('is-start');
  els.start.hidden = true;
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

function openAdd(focusId = null) {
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
  els.tabbar.append(...tabButtons(go));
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
  try {
    await store.open(scope);
    await openAccountCalendar();
  } catch (err) {
    els.boot.hidden = true;
    els.app.hidden = true;
    els.start.hidden = false;
    els.start.append(h('div', { class: 'start' }, h('h1', { class: 'start__title' }, '저장 공간 사용 불가'),
      h('p', { class: 'start__text' }, '일반 브라우저 창에서 사이트 데이터 저장을 허용한 후 다시 열어 보세요.')));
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
  showCoach();
}

boot();
