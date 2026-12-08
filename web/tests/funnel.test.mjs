// The funnel's privacy and its wire: what an event may carry, how a visit is marked, and that an empty endpoint
// sends nothing anywhere.
import test from 'node:test';
import assert from 'node:assert/strict';
import * as R from '../js/records.js';
import { createTransport } from '../js/transport.js';

class Mem {
  constructor() { this.m = new Map(); }
  getItem(k) { return this.m.has(k) ? this.m.get(k) : null; }
  setItem(k, v) { this.m.set(k, String(v)); }
}

function page(search = '', hostname = 'admirable-crostata-6a72f4.netlify.app', local = new Mem()) {
  globalThis.window = { localStorage: local, sessionStorage: new Mem(), addEventListener() {} };
  return { location: { search, hostname }, navigator: { userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Mobile/15E148', maxTouchPoints: 5, webdriver: false }, productionHosts: ['admirable-crostata-6a72f4.netlify.app'], local };
}

const { visitContext, createFunnel } = await import('../js/funnel.js');
const at = (user, domain) => [user, domain].join('@'); // keeps address-looking literals out of the published files

test('an event carries the visit fields and allowed props only: no email, text, IP or user agent', () => {
  const ctx = visitContext(page(`?utm_source=Insta Story!&email=${at('a', 'b.c')}`));
  const e = R.buildEvent('demo_start', { preset: 'weekday', email: at('a', 'b.c'), text: 'hi', changes: 2 }, ctx);
  assert.deepEqual(Object.keys(e).sort(), ['at', 'browser_id', 'device', 'event_id', 'is_internal', 'is_test', 'name', 'props', 'schema_version', 'session_id', 'src', 'webdriver'].sort());
  assert.deepEqual(e.props, { preset: 'weekday' });
  assert.equal(e.src, 'instastory');
  assert.equal(e.device, 'mobile');
  assert.equal(JSON.stringify(e).includes(at('a', 'b.c')), false);
  assert.equal(R.buildEvent('beta_apply', {}, ctx), null, 'only the server writes beta_apply');
  for (const name of R.APP_EVENT_NAMES) assert.deepEqual(R.buildEvent(name, { preset: 'weekday', changes: 1 }, ctx).props, {});
});

test('?team=1 marks the browser internal for good; other hosts are test; webdriver is recorded', () => {
  const local = new Mem();
  assert.equal(visitContext(page('?team=1', undefined, local)).isInternal, true);
  const later = visitContext(page('', undefined, local));
  assert.equal(later.isInternal, true);
  assert.equal(later.isTest, false);
  assert.equal(visitContext(page('', '127.0.0.1')).isTest, true);
  const robot = page();
  robot.navigator.webdriver = true;
  assert.equal(visitContext(robot).webdriver, true);
});

test('the browser id stays the same across visits; the session id is new per tab', () => {
  const local = new Mem();
  const a = visitContext(page('', undefined, local));
  const b = visitContext(page('', undefined, local));
  assert.equal(a.browserId, b.browserId);
  assert.notEqual(a.sessionId, b.sessionId);
  assert.ok(R.isUuid(a.browserId) && R.isUuid(a.sessionId));
});

test('with no endpoint nothing is sent: events stay in memory, applications and feedback go nowhere', async () => {
  const calls = [];
  globalThis.fetch = (...args) => { calls.push(args); throw new Error('no request expected'); };
  const funnel = createFunnel({ endpoint: '', context: visitContext(page()) });
  assert.equal(funnel.sends, false);
  funnel.track('visit');
  assert.deepEqual(funnel.events().map((e) => e.name), ['visit']);
  assert.deepEqual(await funnel.apply(at('me', 'school.ac.kr')), { ok: false, sent: false });
  assert.deepEqual(await funnel.feedback('would_use', 'good'), { ok: false, sent: false });
  assert.equal(calls.length, 0);
});

test('beta form rules: email and consent required; reserved test domains are recognized', () => {
  assert.deepEqual(Object.keys(R.validateApplication({ email: '', consent: false })).sort(), ['consent', 'email']);
  assert.deepEqual(R.validateApplication({ email: ` ${at('Me', 'School.AC.kr')} `, consent: true }), {});
  for (const d of ['example.com', 'x.example.org', 'b.test', 'b.invalid', 'localhost']) assert.equal(R.isTestEmail(at('a', d)), true, d);
  for (const d of ['gmail.com', 'examples.com', 'school.ac.kr']) assert.equal(R.isTestEmail(at('a', d)), false, d);
  const app = R.buildApplication({ email: ` ${at('Me', 'School.AC.kr')} ` }, visitContext(page()));
  assert.equal(app.email, at('me', 'school.ac.kr'));
  assert.equal(app.consent_version, R.CONSENT_VERSION);
});

test('transport: no-cors text/plain POST, success only from the receipt, one resend with the same id', async () => {
  const posts = [];
  const acks = [null, false, false, false, false, false, true];
  const tr = createTransport('https://example.invalid/exec', {
    fetch: async (url, init) => { posts.push({ url, init }); return {}; },
    receipt: async (url) => { assert.match(url, /route=receipt&kind=application&id=/); return acks.shift(); },
    sleep: async () => {},
  });
  const record = { application_id: R.randomId() };
  assert.deepEqual(await tr.submit('application', record, record.application_id), { ok: true });
  assert.equal(posts.length, 2);
  assert.equal(posts[0].init.mode, 'no-cors');
  assert.equal(posts[0].init.headers['Content-Type'], 'text/plain;charset=utf-8');
  assert.equal(JSON.parse(posts[0].init.body).kind, 'application');
});

test('transport: the default receipt is a plain GET without cookies or a callback, read as JSON', async () => {
  const gets = [];
  const tr = createTransport('https://example.invalid/exec', {
    fetch: async (url, init = {}) => {
      if (init.method === 'POST') return {};
      gets.push({ url, init });
      return { ok: true, json: async () => ({ ack: true }) };
    },
    sleep: async () => {},
  });
  const record = { application_id: R.randomId() };
  assert.deepEqual(await tr.submit('application', record, record.application_id), { ok: true });
  assert.equal(gets.length, 1);
  assert.match(gets[0].url, /route=receipt&kind=application&id=/);
  assert.doesNotMatch(gets[0].url, /callback=/);
  assert.equal(gets[0].init.credentials, 'omit');
});

test('transport: events go in batches of at most 50 and stay queued when the network fails', async () => {
  let fail = true;
  const bodies = [];
  const tr = createTransport('https://example.invalid/exec', {
    fetch: async (url, init) => { if (fail) throw new Error('offline'); bodies.push(JSON.parse(init.body)); return {}; },
    sleep: async () => {},
  });
  const ctx = visitContext(page());
  for (let i = 0; i < 60; i++) tr.queueEvent(R.buildEvent('visit', {}, ctx));
  await tr.flushEvents();
  assert.equal(tr.pendingCount(), 60);
  fail = false;
  await tr.flushEvents();
  assert.equal(tr.pendingCount(), 0);
  assert.deepEqual(bodies.map((b) => b.events.length), [50, 10]);
});
