// Sends to the Apps Script backend the way the survey does (survey/collection.js): a no-cors text/plain POST, whose
// response the page cannot read, and for an application or feedback a cookie-less GET receipt by id, which is the only
// thing that counts as success. Events go in batches and are retried; the server drops repeated event ids.

import { MAX_EVENTS, wire } from './records.js';

const FIRST_ROUND_MS = [1000, 2000, 3000, 5000, 8000];
const SECOND_ROUND_MS = [1000, 2000, 3000, 5000, 8000, 12000];
const POLL_TIMEOUT_MS = 8000;
const EVENT_FLUSH_MS = 3000;


/** deps (injectable for tests): fetch, receipt(url, timeoutMs) -> true | false | null, sleep(ms), now() */
export function createTransport(endpoint, deps = {}) {
  const doFetch = deps.fetch ?? (typeof fetch === 'function' ? fetch.bind(globalThis) : null);
  const receipt = deps.receipt ?? fetchReceipt;

  // A CORS GET that carries no cookies. A JSONP <script> carries the visitor's Google cookies, and with more than one
  // signed-in Google account Apps Script answers it with an HTML error page, so a stored application looked failed.
  async function fetchReceipt(url, timeoutMs) {
    if (!doFetch) return null;
    const abort = typeof AbortController === 'function' ? new AbortController() : null;
    const timer = abort ? setTimeout(() => abort.abort(), timeoutMs) : null;
    try {
      const res = await doFetch(url, { credentials: 'omit', cache: 'no-store', signal: abort?.signal });
      if (!res.ok) return null;
      const data = await res.json();
      return data && data.ack === true ? true : data && data.ack === false ? false : null;
    } catch (_) {
      return null;
    } finally {
      if (timer !== null) clearTimeout(timer);
    }
  }
  const sleep = deps.sleep ?? ((ms) => new Promise((r) => setTimeout(r, ms)));
  const now = deps.now ?? Date.now;
  const pending = [];
  const inflight = new Set();
  let flushTimer = null;
  let flushing = false;

  async function post(payload) {
    if (!doFetch) return false;
    try {
      await doFetch(endpoint, {
        method: 'POST', mode: 'no-cors', headers: { 'Content-Type': 'text/plain;charset=utf-8' },
        body: JSON.stringify(payload), keepalive: true,
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  const receiptUrl = (kind, id) => `${endpoint}?route=receipt&kind=${encodeURIComponent(kind)}&id=${encodeURIComponent(id)}&_=${now()}`;

  async function pollRound(kind, id, delays) {
    for (const ms of delays) {
      await sleep(ms);
      if (await receipt(receiptUrl(kind, id), POLL_TIMEOUT_MS) === true) return true;
    }
    return false;
  }

  /** kind: 'application' or 'feedback'. Resolves { ok } only from the server's receipt; the same id is re-sent once. */
  async function submit(kind, record, id) {
    const payload = wire[kind](record);
    await post(payload);
    if (await pollRound(kind, id, FIRST_ROUND_MS)) return { ok: true };
    await post(payload);
    if (await pollRound(kind, id, SECOND_ROUND_MS)) return { ok: true };
    return { ok: false };
  }

  function scheduleFlush() {
    if (flushTimer !== null || !pending.length) return;
    flushTimer = setTimeout(() => { flushTimer = null; flushEvents(); }, EVENT_FLUSH_MS);
  }

  function queueEvent(record) {
    pending.push(record);
    scheduleFlush();
  }

  // Best effort: events leave the queue once the network took the request.
  async function flushEvents() {
    if (flushing) return;
    flushing = true;
    try {
      while (pending.length) {
        const batch = pending.filter((r) => !inflight.has(r.event_id)).slice(0, MAX_EVENTS);
        if (!batch.length) break;
        batch.forEach((r) => inflight.add(r.event_id));
        const ok = await post(wire.events(batch));
        batch.forEach((r) => inflight.delete(r.event_id));
        if (!ok) break;
        for (const r of batch) pending.splice(pending.indexOf(r), 1);
      }
    } finally {
      flushing = false;
      scheduleFlush();
    }
  }

  return { submit, queueEvent, flushEvents, pendingCount: () => pending.length };
}
