// The visit's ids and flags, and the funnel events (docs/xyz-preregistration.md). With no endpoint nothing leaves
// the page: events are only kept in memory (window.marune.events()) so a local run can be checked.

import { ENDPOINT, PRODUCTION_HOSTS } from '../config.js';
import { buildApplication, buildEvent, buildFeedback, deviceFrom, isUuid, randomId, sourceFrom } from './records.js?v=20261208-web-cta';
import { createTransport } from './transport.js';

const KEY_BROWSER = 'marune_web_browser_id';
const KEY_INTERNAL = 'marune_web_internal';
const KEY_SESSION = 'marune_web_session_id';
const KEY_SRC = 'marune_web_src';

function storage(kind) {
  try {
    const s = window[kind];
    s.getItem('marune_probe');
    return s;
  } catch (_) {
    return null;
  }
}

function remembered(store, key, make) {
  const value = store?.getItem(key);
  if (isUuid(value)) return value;
  const fresh = make();
  try { store?.setItem(key, fresh); } catch (_) { /* the page works without storage */ }
  return fresh;
}

/** The context every record carries. `?team=1` marks this browser internal for good. */
export function visitContext({ location, navigator, productionHosts }) {
  const local = storage('localStorage'), session = storage('sessionStorage');
  const params = new URLSearchParams(location.search);
  if (params.get('team') === '1') {
    try { local?.setItem(KEY_INTERNAL, '1'); } catch (_) { /* this visit is still marked below */ }
  }
  const src = sourceFrom(location.search) || session?.getItem(KEY_SRC) || '';
  try { if (src) session?.setItem(KEY_SRC, src); } catch (_) { /* fine */ }
  return {
    browserId: remembered(local, KEY_BROWSER, randomId),
    sessionId: remembered(session, KEY_SESSION, randomId),
    src,
    isInternal: params.get('team') === '1' || local?.getItem(KEY_INTERNAL) === '1',
    isTest: !productionHosts.includes(location.hostname),
    webdriver: navigator.webdriver === true,
    device: deviceFrom(navigator.userAgent, navigator.maxTouchPoints),
    newId: () => randomId(),
    now: () => Date.now(),
  };
}

export function createFunnel({ endpoint, context }) {
  const transport = endpoint ? createTransport(endpoint) : null;
  const log = [];
  const once = new Set();

  function track(name, props) {
    const event = buildEvent(name, props, context);
    if (!event) return null;
    log.push(event);
    transport?.queueEvent(event);
    return event;
  }

  if (transport) {
    window.addEventListener('pagehide', () => transport.flushEvents());
    document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') transport.flushEvents(); });
  }

  return {
    sends: !!transport,
    track,
    /** Tracks `name` at most once per key in this page view. */
    trackOnce(key, name, props) {
      if (once.has(key)) return null;
      once.add(key);
      return track(name, props);
    },
    async apply(email, consentVersion) {
      const record = buildApplication({ email, consentVersion }, context);
      if (!transport) return { ok: false, sent: false };
      return { ...(await transport.submit('application', record, record.application_id)), sent: true };
    },
    async feedback(choice, text) {
      const record = buildFeedback({ choice, text }, context);
      if (!record) return { ok: false, sent: false };
      if (!transport) return { ok: false, sent: false };
      const res = await transport.submit('feedback', record, record.feedback_id);
      if (res.ok && choice !== 'general') track('feedback_submit', { choice });
      return { ...res, sent: true };
    },
    events: () => log.slice(),
  };
}

let shared = null;

/** This page's funnel, built once from config.js and the visit; every page of the site uses it. */
export function siteFunnel() {
  shared ??= createFunnel({ endpoint: ENDPOINT, context: visitContext({ location, navigator, productionHosts: PRODUCTION_HOSTS }) });
  return shared;
}

/** One event with this visit's ids and flags and no props, for the web app. Does nothing while ENDPOINT is empty. */
export function track(name) {
  if (!ENDPOINT) return null;
  return siteFunnel().track(name, {});
}
