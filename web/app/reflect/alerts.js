// 시작 알림 (CA-13) on the web: 관리 › 알림 picks when, and while the app or its tab is open the alerts come as a
// banner over the app, or as the browser's notification when the tab is in the background and notifications are
// allowed. There is no push server, so nothing comes while the app is closed; an alert missed then still shows when
// the app opens, until a little after its start. What was shown is kept in this browser so a reload does not repeat it.

import { now } from '../clock.js';
import { go } from '../shell.js';
import { store } from '../store.js';
import { button, field, h, openSheet } from '../ui.js';
import { LEADS, MEMO_TIMES, alertsBetween, stillDue } from './logic/alerts.js';
import { nowStamp } from './words.js';

const SHOWN_KEY = 'marune.alerts.shown';
const OFF = { event: null, plan: null, memo: null };
let timer = null;

const choices = () => ({ ...OFF, ...(store.settings.alerts ?? {}) });
const anyOn = (c) => c.event != null || c.plan != null || c.memo != null;
const supported = () => typeof Notification === 'function';
const isIOS = () => /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
const standalone = () => navigator.standalone === true || matchMedia('(display-mode: standalone)').matches;

function stampAt(ms) {
  const d = new Date(ms);
  const p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
}

function shown() {
  try { return JSON.parse(localStorage.getItem(SHOWN_KEY)) ?? {}; } catch (_) { return {}; }
}

function markShown(alert) {
  const list = shown();
  list[alert.tag] = alert.at;
  const old = stampAt(now().getTime() - 3 * 864e5);
  for (const [tag, at] of Object.entries(list)) if (at < old) delete list[tag];
  try { localStorage.setItem(SHOWN_KEY, JSON.stringify(list)); } catch (_) { /* private mode: it may repeat once */ }
}

// ---- showing an alert

function banner(alert) {
  let host = document.getElementById('alert-banners');
  if (!host) {
    host = h('div', { id: 'alert-banners', class: 'alert-banners' });
    document.body.append(host);
  }
  while (host.children.length >= 3) host.firstElementChild.remove();
  const node = h('div', { class: 'alert-banner', role: 'alert' },
    h('button', { type: 'button', class: 'alert-banner__body', onclick: () => { node.remove(); go('today'); } },
      h('strong', null, alert.title), h('span', null, alert.body)),
    button('닫기', () => node.remove(), { kind: 'plain', small: true }));
  host.append(node);
}

async function system(alert) {
  try {
    const reg = await navigator.serviceWorker?.getRegistration?.();
    if (reg?.showNotification) {
      await reg.showNotification(alert.title, { body: alert.body, tag: alert.tag, data: { tab: 'today' }, icon: 'icons/icon-192.png' });
      return true;
    }
    const n = new Notification(alert.title, { body: alert.body, tag: alert.tag, icon: 'icons/icon-192.png' });
    n.onclick = () => { focus(); go('today'); n.close(); };
    return true;
  } catch (_) {
    return false;
  }
}

/** Shows one alert: a banner while the app is in view, else the browser's notification when allowed. */
async function deliver(alert) {
  if (document.visibilityState === 'visible') {
    banner(alert);
    markShown(alert);
  } else if (supported() && Notification.permission === 'granted' && await system(alert)) {
    markShown(alert);
  }
  // Otherwise it waits: a banner when the app is back in view, while it is still due.
}

// ---- the clock of alerts

/** Shows what is due and sets a timer for the next one. Runs on start, on every change, and every 30초. */
function check() {
  clearTimeout(timer);
  const c = choices();
  if (!anyOn(c)) return;
  const nowS = nowStamp();
  const t = now().getTime();
  const seen = shown();
  for (const alert of alertsBetween(store.data, c, stampAt(t - 2 * 864e5), nowS)) {
    if (seen[alert.tag] !== alert.at && stillDue(alert, nowS)) deliver(alert);
  }
  const [next] = alertsBetween(store.data, c, nowS, stampAt(t + 2 * 864e5));
  if (next) timer = setTimeout(check, Math.max(1000, Date.parse(next.at) - t + 500));
}

export function startAlerts() {
  store.subscribe(({ collections }) => {
    if (collections.some((c) => ['settings', 'weeks', 'events', 'memos', 'records', 'routines', 'projects', 'tasks'].includes(c))) check();
  });
  document.addEventListener('visibilitychange', check);
  setInterval(check, 30000);
  check();
}

// ---- 관리 › 알림

function choice(options, value, onChange) {
  const select = h('select', { class: 'select', onchange: (e) => onChange(options.find(([v]) => String(v ?? '') === e.target.value)[0]) });
  for (const [v, text] of options) select.append(h('option', { value: String(v ?? ''), selected: v === value }, text));
  return select;
}

export function openAlertSettings() {
  const sheet = openSheet({
    title: '알림',
    full: true,
    render(body) {
      const c = choices();
      const set = async (key, value) => {
        // Asked in the pick's own turn, where a browser lets a page ask; the answer redraws the notes.
        const asking = value != null && supported() && Notification.permission === 'default' ? Notification.requestPermission() : null;
        await store.setSettings({ alerts: { ...choices(), [key]: value } });
        sheet.refresh();
        if (asking) {
          await asking.catch(() => {});
          sheet.refresh();
        }
      };
      body.append(h('div', { class: 'form' },
        field('일정', choice(LEADS, c.event, (v) => set('event', v))),
        field('할 일과 루틴', choice(LEADS, c.plan, (v) => set('plan', v))),
        field('메모', choice(MEMO_TIMES, c.memo, (v) => set('memo', v)))));
      const notes = h('div', { class: 'alert-notes' }, h('p', { class: 'note' }, '웹 알림은 마룬이 열려 있을 때만 보여요.'));
      if (isIOS() && !standalone()) notes.append(h('p', { class: 'note' }, 'iPhone에서 알림을 받으려면 마룬을 홈 화면에 추가해 주세요.'));
      else if (!supported()) notes.append(h('p', { class: 'note' }, '이 브라우저에서는 앱 안에서만 알림을 볼 수 있어요.'));
      if (anyOn(c) && supported() && Notification.permission === 'denied') notes.append(h('p', { class: 'warn' }, '브라우저 알림이 꺼져 있어 앱 안에서만 알림을 볼 수 있어요.'));
      if (anyOn(c) && supported() && Notification.permission === 'default') {
        notes.append(button('브라우저 알림 허용', async () => { await Notification.requestPermission().catch(() => {}); sheet.refresh(); }, { kind: 'quiet', wide: true }));
      }
      body.append(notes);
    },
  });
}
