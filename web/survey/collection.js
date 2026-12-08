(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.MaruneCollection = factory();
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  const WIRE_VERSION = 1;
  const MAX_EVENTS = 50;
  const FIRST_ROUND_MS = [1000, 2000, 3000, 5000, 8000];
  const SECOND_ROUND_MS = [1000, 2000, 3000, 5000, 8000, 12000];
  const POLL_TIMEOUT_MS = 8000;
  const EVENT_FLUSH_MS = 3000;

  const wireResponse = (record) => ({ v: WIRE_VERSION, kind: 'response', record });
  const wireEvents = (events) => ({ v: WIRE_VERSION, kind: 'events', events });
  // Contact payload is rebuilt field by field: no survey id, answers, type, tags or fine timestamps can slip in.
  const wireApplication = (r) => ({
    v: WIRE_VERSION,
    kind: 'application',
    record: {
      application_id: r.application_id, email: r.email, wants_trial: !!r.wants_trial, wants_news: !!r.wants_news,
      consent: true, consent_version: r.consent_version, is_test: !!r.is_test,
    },
  });

  // deps (all injectable for tests): fetch, receipt(url, timeoutMs) -> true | false | null, sleep(ms), now(), uniq()
  function create(config) {
    const endpoint = config.endpoint;
    const deps = config.deps || {};
    const doFetch = deps.fetch || (typeof fetch === 'function' ? fetch.bind(globalThis) : null);
    // A CORS GET that carries no cookies. A JSONP <script> carries the visitor's Google cookies, and with more than one
    // signed-in Google account Apps Script answers it with an HTML error page, so a saved answer looked failed.
    async function fetchReceipt(url, timeoutMs) {
      if (!doFetch) return null;
      const abort = typeof AbortController === 'function' ? new AbortController() : null;
      const timer = abort ? setTimeout(() => abort.abort(), timeoutMs) : null;
      try {
        const res = await doFetch(url, { credentials: 'omit', cache: 'no-store', signal: abort ? abort.signal : undefined });
        if (!res.ok) return null;
        const data = await res.json();
        return data && data.ack === true ? true : data && data.ack === false ? false : null;
      } catch (_) {
        return null;
      } finally {
        if (timer !== null) clearTimeout(timer);
      }
    }
    const receipt = deps.receipt || fetchReceipt;
    const sleep = deps.sleep || ((ms) => new Promise((r) => setTimeout(r, ms)));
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
      } catch (_) { return false; }
    }

    const receiptUrl = (kind, id) => `${endpoint}?route=receipt&kind=${encodeURIComponent(kind)}&id=${encodeURIComponent(id)}&_=${deps.now ? deps.now() : Date.now()}`;

    async function pollRound(kind, id, delays) {
      for (const ms of delays) {
        await sleep(ms);
        const ack = await receipt(receiptUrl(kind, id), POLL_TIMEOUT_MS);
        if (ack === true) return true;
      }
      return false;
    }

    // The POST response is opaque, so success only ever comes from the server's receipt.
    // Same id is re-sent once after the first round; callers may call submit again with the same payload to retry.
    let inFlight = 0;
    async function submit(kind, payload, id) {
      inFlight++;
      try {
        return await submitOnce(kind, payload, id);
      } finally {
        inFlight--;
      }
    }
    async function submitOnce(kind, payload, id) {
      await post(payload);
      if (await pollRound(kind, id, FIRST_ROUND_MS)) return { ok: true };
      await post(payload);
      if (await pollRound(kind, id, SECOND_ROUND_MS)) return { ok: true };
      return { ok: false, reason: 'unconfirmed' };
    }

    function scheduleFlush() {
      if (flushTimer !== null || !pending.length) return;
      flushTimer = setTimeout(() => { flushTimer = null; flushEvents(); }, EVENT_FLUSH_MS);
    }

    function queueEvent(record) {
      if (!record || !record.event_id) return;
      pending.push(record);
      scheduleFlush();
    }

    // Best effort: events leave the queue only after the network accepted the request; the server dedupes by event_id.
    async function flushEvents() {
      if (flushing) return;
      flushing = true;
      try {
        while (pending.length) {
          const batch = pending.filter((r) => !inflight.has(r.event_id)).slice(0, MAX_EVENTS);
          if (!batch.length) break;
          batch.forEach((r) => inflight.add(r.event_id));
          const ok = await post(wireEvents(batch));
          batch.forEach((r) => inflight.delete(r.event_id));
          if (!ok) break;
          for (const r of batch) { const i = pending.indexOf(r); if (i >= 0) pending.splice(i, 1); }
        }
      } finally {
        flushing = false;
        scheduleFlush();
      }
    }

    return { submit, queueEvent, flushEvents, pendingCount: () => pending.length, submitting: () => inFlight > 0, wire: { response: wireResponse, application: wireApplication } };
  }

  return { WIRE_VERSION, MAX_EVENTS, FIRST_ROUND_MS, SECOND_ROUND_MS, wireResponse, wireEvents, wireApplication, create };
});
