// Tests for backend/beta/Code.gs. Every Apps Script service is a mock, so nothing here reaches Google.
// Run from web/: node --test tests/beta-backend.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import vm from 'node:vm';

const R = await import(new URL('../js/records.js', import.meta.url));
const XYZ = await import(new URL('../../tools/analyze-xyz.mjs', import.meta.url));
const GAS_SRC = fs.readFileSync(new URL('../backend/beta/Code.gs', import.meta.url), 'utf8');
const MERGE_SRC = fs.readFileSync(new URL('../backend/beta/Merge.gs', import.meta.url), 'utf8');
const README = fs.readFileSync(new URL('../backend/beta/README.md', import.meta.url), 'utf8');

// The header rows the owner types into the two workbooks. The mocks use these, never the server's own copy.
const HEADERS = {
  events: ['received_at', 'event_id', 'schema_version', 'name', 'at', 'browser_id', 'session_id', 'src', 'is_internal', 'is_test', 'webdriver', 'device', 'preset', 'changes', 'choice', 'test_email'],
  beta_applications: ['application_id', 'received_at', 'schema_version', 'email', 'browser_id', 'consent_version', 'is_test', 'test_email'],
  feedback: ['feedback_id', 'created_date', 'schema_version', 'choice', 'text', 'is_test'],
};
const PUBLIC_ID = 'test-public-events-workbook-01';
const PRIVATE_ID = 'test-private-beta-workbook-02';
const MIME = { JSON: 'json', JAVASCRIPT: 'javascript' };
const FORMULA_START = /^[=+\-@\t\r]/;

/* ---------- mocked Apps Script services ---------- */

// blank: each workbook holds only the empty default tab a new spreadsheet starts with.
function makeEnv({ configure = true, blank = false, now = '2026-12-07T03:00:00.000Z' } = {}) {
  const log = { opened: [], lockAvailable: true, lockHeld: false, writesOutsideLock: 0, mailCalls: 0, console: [], sheetsDown: false };
  const clock = { now: Date.parse(now) };
  const props = new Map();
  const cache = new Map();
  const sheet = (headers) => mockSheet(headers, log);
  const tabs = blank ? {} : { events: sheet(HEADERS.events), beta_applications: sheet(HEADERS.beta_applications), feedback: sheet(HEADERS.feedback) };
  const book = (t) => ({
    tabs: t,
    getSheetByName: (name) => (Object.hasOwn(t, name) ? t[name] : null),
    insertSheet(name) {
      if (Object.hasOwn(t, name)) throw new Error('A sheet with this name already exists');
      t[name] = sheet(null);
      return t[name];
    },
  });
  const books = blank
    ? { [PUBLIC_ID]: book({ Sheet1: sheet(null) }), [PRIVATE_ID]: book({ Sheet1: sheet(null) }) }
    : { [PUBLIC_ID]: book({ events: tabs.events }), [PRIVATE_ID]: book({ beta_applications: tabs.beta_applications, feedback: tabs.feedback }) };
  if (configure) {
    props.set('EVENTS_SHEET_ID', PUBLIC_ID);
    props.set('PRIVATE_SHEET_ID', PRIVATE_ID);
  }
  const mailTrap = new Proxy({}, { get() { log.mailCalls++; throw new Error('mail must never be used'); } });
  const writeLine = (...parts) => log.console.push(parts.join(' '));
  const services = {
    SpreadsheetApp: {
      openById(id) {
        log.opened.push(id);
        if (log.sheetsDown) throw new Error('Service Spreadsheets failed');
        if (!Object.hasOwn(books, id)) throw new Error('Requested entity was not found');
        return books[id];
      },
      flush() {},
    },
    ContentService: {
      MimeType: MIME,
      createTextOutput(text) {
        const out = { text, mime: null, setMimeType(m) { out.mime = m; return out; } };
        return out;
      },
    },
    LockService: {
      getScriptLock: () => ({
        tryLock() {
          if (!log.lockAvailable) return false;
          log.lockHeld = true;
          return true;
        },
        releaseLock() { log.lockHeld = false; },
      }),
    },
    CacheService: { getScriptCache: () => ({ get: (k) => (cache.has(k) ? cache.get(k) : null), put: (k, v) => { cache.set(k, String(v)); } }) },
    PropertiesService: {
      getScriptProperties: () => ({
        getProperty: (k) => (props.has(k) ? props.get(k) : null),
        setProperty: (k, v) => { props.set(k, String(v)); },
        deleteProperty: (k) => { props.delete(k); },
        getKeys: () => [...props.keys()],
      }),
    },
    Utilities: {
      formatDate: formatSeoul,
      DigestAlgorithm: { SHA_256: 'SHA_256' },
      Charset: { UTF_8: 'UTF_8' },
      // Apps Script returns the digest as signed bytes.
      computeDigest(algorithm, value, charset) {
        assert.deepEqual([algorithm, charset], ['SHA_256', 'UTF_8']);
        return [...crypto.createHash('sha256').update(String(value), 'utf8').digest()].map((b) => (b > 127 ? b - 256 : b));
      },
    },
    MailApp: mailTrap,
    GmailApp: mailTrap,
    console: { error: writeLine, warn: writeLine, info: writeLine, log: writeLine },
  };
  return { gas: loadGas(services, clock), tabs, books, props, cache, log, clock, services, sheet };
}

// Utilities.formatDate for the patterns Code.gs uses. Any zone other than Seoul fails the test.
function formatSeoul(date, tz, pattern) {
  assert.equal(tz, 'Asia/Seoul');
  const k = new Date(date.getTime() + 9 * 3600e3);
  const two = (n) => String(n).padStart(2, '0');
  return pattern.replace('yyyy', String(k.getUTCFullYear())).replace('MM', two(k.getUTCMonth() + 1)).replace('dd', two(k.getUTCDate()));
}

const cellKey = (row, col) => row * 64 + col;

function mockSheet(headers, log) {
  const s = {
    rows: headers ? [headers.slice()] : [],
    maxRows: 1000,
    textCells: new Set(),
    failWrites: false,
    untyped: 0,
    formulaLike: 0,
    getLastRow: () => s.rows.length,
    getLastColumn: () => (s.rows.length ? s.rows[0].length : 0),
    getMaxRows: () => s.maxRows,
    insertRowsAfter(after, count) { s.maxRows += count; },
    clearContents() { s.rows = []; return s; },
    getRange: (row, col, rows = 1, cols = 1) => mockRange(s, log, row, col, rows, cols),
  };
  return s;
}

function mockRange(s, log, r, c, nr, nc) {
  const range = {
    getValues() {
      const out = [];
      for (let i = 0; i < nr; i++) {
        const row = s.rows[r - 1 + i] || [];
        const line = [];
        for (let j = 0; j < nc; j++) line.push(row[c - 1 + j] ?? '');
        out.push(line);
      }
      return out;
    },
    setNumberFormat(format) {
      if (format === '@') for (let i = 0; i < nr; i++) for (let j = 0; j < nc; j++) s.textCells.add(cellKey(r + i, c + j));
      return range;
    },
    setValues(values) {
      if (!log.lockHeld) log.writesOutsideLock++;
      if (s.failWrites) throw new Error('Service Spreadsheets timed out');
      if (values.length !== nr || values.some((v) => v.length !== nc)) throw new Error('The number of rows or columns does not match the range');
      if (r - 1 + nr > s.maxRows) throw new Error('The range is outside the grid');
      for (let i = 0; i < nr; i++) {
        const row = (s.rows[r - 1 + i] || []).slice();
        for (let j = 0; j < nc; j++) {
          const v = values[i][j];
          if (!s.textCells.has(cellKey(r + i, c + j)) || typeof v !== 'string') s.untyped++;
          if (FORMULA_START.test(String(v))) s.formulaLike++;
          row[c - 1 + j] = v;
        }
        s.rows[r - 1 + i] = row;
      }
      return range;
    },
    createTextFinder(text) {
      const opts = { entire: false, matchCase: false };
      const finder = {
        matchEntireCell(v) { opts.entire = v; return finder; },
        matchCase(v) { opts.matchCase = v; return finder; },
        findNext() {
          const norm = (x) => (opts.matchCase ? String(x) : String(x).toLowerCase());
          const want = norm(text);
          const values = range.getValues();
          for (let i = 0; i < values.length; i++) {
            for (let j = 0; j < values[i].length; j++) {
              const got = norm(values[i][j]);
              if (opts.entire ? got === want : got.includes(want)) return { getRow: () => r + i, getColumn: () => c + j };
            }
          }
          return null;
        },
      };
      return finder;
    },
  };
  return range;
}

// Rows that already hold data, for the cap tests. One shared blank row keeps memory flat.
function fill(sheet, n) {
  const blank = sheet.rows[0].map(() => '');
  for (let i = 0; i < n; i++) sheet.rows.push(blank);
  sheet.maxRows = Math.max(sheet.maxRows, sheet.rows.length);
}

// A Date whose "now" the test sets. Dates built from a value behave as usual.
function clockDate(clock) {
  return class extends Date {
    constructor(...args) {
      if (args.length) super(...args);
      else super(clock.now);
    }
    static now() { return clock.now; }
  };
}

const SERVER_LISTS = ['EVENT_NAMES', 'PRESETS', 'FEEDBACK_CHOICES', 'EVENT_PROPS', 'CONSENT_VERSIONS', 'TEXT_MAX', 'MAX_EVENTS', 'MAX_CHANGES'];

// Runs Code.gs and Merge.gs in one scope with the mocks as their globals, the way Apps Script runs a project's
// files. compileFunction keeps this realm, so the server's lists compare equal to the client's.
function loadGas(services, clock) {
  const names = [...Object.keys(services), 'Date'];
  const factory = vm.compileFunction(`${GAS_SRC}\n${MERGE_SRC}\nreturn { doGet, doPost, setupWorkbooks, writeMergeGroups, ${SERVER_LISTS.join(', ')} };`, names);
  return factory(...Object.values(services), clockDate(clock));
}

/* ---------- requests and records ---------- */

const postText = (env, msg) => env.gas.doPost({ postData: { type: 'text/plain', contents: typeof msg === 'string' ? msg : JSON.stringify(msg) } }).text;
const post = (env, msg) => JSON.parse(postText(env, msg)).ok;

function get(env, parameter) {
  const out = env.gas.doGet({ parameter, parameters: Object.fromEntries(Object.entries(parameter).map(([k, v]) => [k, [v]])) });
  const jsonp = out.text.match(/^([A-Za-z_]\w*)\(([\s\S]*)\)$/);
  return { out, body: JSON.parse(jsonp ? jsonp[2] : out.text) };
}
const receipt = (env, kind, id) => get(env, { route: 'receipt', kind, id, callback: 'cb' }).body.ack;
const health = (env) => get(env, { route: 'health', callback: 'cb' }).body.configured;

const sheetOf = (env, tab) => env.books[tab === 'events' ? PUBLIC_ID : PRIVATE_ID].tabs[tab];
const rowsOf = (env, tab) => sheetOf(env, tab).rows.slice(1).map((row) => Object.fromEntries(HEADERS[tab].map((h, i) => [h, row[i]])));
const applies = (env) => rowsOf(env, 'events').filter((r) => r.name === 'beta_apply');
const allSheets = (env) => Object.values(env.books).flatMap((b) => Object.values(b.tabs));
const storedRowCount = (env) => allSheets(env).reduce((n, s) => n + s.rows.length - 1, 0);

const W = R.wire;
const mail = (local, domain = 'example.test') => local + '@' + domain;
// What the analysis computes from a private row's browser_id to find the same browser in the public tab.
const publicId = (raw) => crypto.createHash('sha256').update(raw, 'utf8').digest('hex').slice(0, 32);
const newId = () => R.randomId();
const visitCtx = (over = {}) => ({
  newId, now: () => Date.now(), browserId: R.randomId(), sessionId: R.randomId(), src: '',
  isInternal: false, isTest: false, webdriver: false, device: 'mobile', ...over,
});
const event = (name, props = {}, ctx = visitCtx()) => R.buildEvent(name, props, ctx);
const application = (email, ctx = visitCtx()) => R.buildApplication({ email }, ctx);
const feedback = (choice, text = '', isTest = false) => R.buildFeedback({ choice, text }, { newId, isTest });
const clone = (x) => JSON.parse(JSON.stringify(x));

/* ---------- contract with records.js ---------- */

test('landing accepts text-only feedback without producing an experiment response', () => {
  const env = makeEnv();
  const suggestion = feedback('general', '  달력에 주간 목표도 보고 싶어요.  ');
  assert.equal(post(env, W.feedback(suggestion)), true);
  assert.equal(rowsOf(env, 'feedback')[0].choice, 'general');
  assert.equal(rowsOf(env, 'feedback')[0].text, '달력에 주간 목표도 보고 싶어요.');
  assert.equal(feedback('general', '   '), null);
  assert.equal(post(env, W.feedback({ ...suggestion, feedback_id: newId(), text: ' ' })), false);
  assert.equal(rowsOf(env, 'events').length, 0);
});

test('the server allowlists equal the ones records.js builds from', () => {
  const { gas } = makeEnv();
  assert.deepEqual(gas.EVENT_NAMES, R.EVENT_NAMES);
  assert.deepEqual(gas.PRESETS, R.PRESETS);
  assert.deepEqual(gas.FEEDBACK_CHOICES, R.FEEDBACK_CHOICES);
  assert.deepEqual(gas.EVENT_PROPS, R.EVENT_PROPS);
  assert.deepEqual(gas.CONSENT_VERSIONS, [R.CONSENT_VERSION, R.LAUNCH_CONSENT_VERSION]);
  assert.equal(gas.TEXT_MAX, R.TEXT_MAX);
  assert.equal(gas.MAX_EVENTS, R.MAX_EVENTS);
  assert.equal(gas.MAX_CHANGES, R.MAX_CHANGES);
});

test('every record the records.js builders make is accepted and stored', () => {
  const env = makeEnv();
  const contexts = [
    visitCtx(),
    visitCtx({ src: R.sourceFrom('?utm_source=Insta.Story_2026-12'), isInternal: true, isTest: true, webdriver: true, device: R.deviceFrom('Mozilla/5.0 (Macintosh)', 0) }),
    visitCtx({ src: R.sourceFrom('?src=' + 'x'.repeat(60)), device: R.deviceFrom('Mozilla/5.0 (iPhone; CPU iPhone OS 18_0)') }),
  ];
  const events = [];
  for (const ctx of contexts) {
    for (const name of R.EVENT_NAMES) events.push(event(name, { preset: 'weekday', changes: 3, choice: 'would_use' }, ctx));
    for (const preset of R.PRESETS) events.push(event('demo_start', { preset }, ctx));
    for (let changes = 0; changes <= R.MAX_CHANGES; changes++) events.push(event('proposal_view', { changes }, ctx), event('demo_complete', { changes }, ctx));
    for (const choice of R.FEEDBACK_CHOICES) events.push(event('feedback_submit', { choice }, ctx));
    events.push(event('demo_start', { preset: 'holiday' }, ctx), event('proposal_view', { changes: 12 }, ctx));
  }
  for (let i = 0; i < events.length; i += R.MAX_EVENTS) assert.equal(post(env, W.events(events.slice(i, i + R.MAX_EVENTS))), true);
  assert.deepEqual(rowsOf(env, 'events').map((r) => r.event_id), events.map((e) => e.event_id));

  const emails = [
    mail('beta.user'), '  ' + mail('Mixed.Case', 'Example.TEST') + '\u0007 ', mail('first+tag', 'mail.example.test'), mail('한글'),
    mail('reserved', 'example.com'), 'a'.repeat(64) + '@' + 'b'.repeat(184) + '.test',
  ];
  const apps = emails.map((email, i) => {
    assert.deepEqual(R.validateApplication({ email, consent: true }), {}, email);
    return application(email, visitCtx({ src: 'class-demo', isInternal: i % 2 === 1, isTest: i % 3 === 0, webdriver: i === 1, device: i % 2 ? 'desktop' : 'mobile' }));
  });
  for (const a of apps) {
    assert.equal(post(env, W.application(a)), true, a.email);
    assert.equal(receipt(env, 'application', a.application_id), true);
  }
  assert.deepEqual(rowsOf(env, 'beta_applications').map((r) => r.email), apps.map((a) => a.email));
  assert.deepEqual(applies(env).map((r) => r.event_id), apps.map((a) => a.application_id));

  const notes = [];
  for (const choice of R.FEEDBACK_CHOICES) {
    for (const text of ['', '주간 계획이 편해요', '  앞뒤 공백  ', '가'.repeat(R.TEXT_MAX + 100), 'a\u0000b\nc']) notes.push(feedback(choice, text, notes.length % 2 === 0));
  }
  for (const f of notes) {
    assert.equal(post(env, W.feedback(f)), true, JSON.stringify(f.text));
    assert.equal(receipt(env, 'feedback', f.feedback_id), true);
  }
  assert.deepEqual(rowsOf(env, 'feedback').map((r) => r.text), notes.map((f) => f.text));
});

test('page events go to the public tab, an application stores its private row and the public beta_apply event, feedback stays private', () => {
  const env = makeEnv({ now: '2026-12-07T15:30:00.000Z' }); // 00:30 on 8 December in Seoul
  const ctx = visitCtx({ src: 'class-demo', isInternal: true, device: 'desktop' });
  const evs = [event('visit', {}, ctx), event('demo_start', { preset: 'weekend' }, ctx), event('demo_complete', { changes: 0 }, ctx), event('feedback_submit', { choice: 'with_changes' }, ctx)];
  assert.equal(post(env, W.events(evs)), true);
  const rows = rowsOf(env, 'events');
  assert.deepEqual(rows[1], {
    received_at: '2026-12-07T15:30:00.000Z', event_id: evs[1].event_id, schema_version: '1', name: 'demo_start', at: evs[1].at,
    browser_id: publicId(ctx.browserId), session_id: ctx.sessionId, src: 'class-demo', is_internal: 'true', is_test: 'false', webdriver: 'false', device: 'desktop',
    preset: 'weekend', changes: '', choice: '', test_email: '',
  });
  assert.deepEqual([rows[0].preset, rows[0].changes, rows[0].choice], ['', '', '']);
  assert.equal(rows[2].changes, '0');
  assert.equal(rows[3].choice, 'with_changes');

  env.clock.now = Date.parse('2026-12-07T15:31:02.345Z');
  const a = application(mail('route.check', 'notexample.com'), ctx); // not a reserved test domain
  assert.equal(post(env, W.application(a)), true);
  assert.deepEqual(rowsOf(env, 'beta_applications'), [{
    application_id: a.application_id, received_at: '2026-12-07T15:31:02.345Z', schema_version: '1', email: mail('route.check', 'notexample.com'),
    browser_id: ctx.browserId, consent_version: 'beta-consent-1', is_test: 'false', test_email: 'false',
  }]);
  assert.deepEqual(applies(env), [{
    received_at: '2026-12-07T15:31:02.345Z', event_id: a.application_id, schema_version: '1', name: 'beta_apply', at: '2026-12-07T15:31:02.345Z',
    browser_id: publicId(ctx.browserId), session_id: ctx.sessionId, src: 'class-demo', is_internal: 'true', is_test: 'false', webdriver: 'false', device: 'desktop',
    preset: '', changes: '', choice: '', test_email: 'false',
  }]);

  const f = feedback('would_use', '요일별로 보고 싶어요');
  assert.equal(post(env, W.feedback(f)), true);
  env.clock.now = Date.parse('2026-12-08T14:59:59.999Z'); // 23:59 on 8 December in Seoul
  const late = feedback('not_for_me', '', true);
  assert.equal(post(env, W.feedback(late)), true);
  assert.deepEqual(rowsOf(env, 'feedback'), [
    { feedback_id: f.feedback_id, created_date: '2026-12-08', schema_version: '1', choice: 'would_use', text: '요일별로 보고 싶어요', is_test: 'false' },
    { feedback_id: late.feedback_id, created_date: '2026-12-08', schema_version: '1', choice: 'not_for_me', text: '', is_test: 'true' },
  ]);

  const publicCells = JSON.stringify(env.tabs.events.rows);
  assert.ok(!publicCells.includes('route.check') && !publicCells.includes('요일별'), 'no email or feedback text reaches the public workbook');
});

test('a launch signup records its own consent even if the browser already requested the beta', () => {
  const env = makeEnv();
  const ctx = visitCtx();
  const email = mail('launch', 'example.test');
  const launch = () => R.buildApplication({ email, consentVersion: R.LAUNCH_CONSENT_VERSION }, ctx);
  assert.equal(post(env, W.application(application(email, ctx))), true);
  assert.equal(post(env, W.application(launch())), true);
  assert.equal(post(env, W.application(launch())), true);
  assert.deepEqual(rowsOf(env, 'beta_applications').map((row) => row.consent_version), ['beta-consent-1', 'launch-consent-1']);
  assert.equal(applies(env).length, 2);
});

test('an application on a domain reserved for testing is stored and flagged exactly where records.js isTestEmail says so', () => {
  const env = makeEnv();
  const domains = ['example.com', 'mail.example.org', 'example.net', 'notexample.com', 'example.com.kr', 'lab.test', 'x.invalid', 'dev.localhost', 'x.testing', 'my-example.co'];
  const apps = domains.map((d) => application(mail('tester', d)));
  for (const a of apps) assert.equal(post(env, W.application(a)), true, a.email);
  const flags = apps.map((a) => String(R.isTestEmail(a.email)));
  assert.ok(flags.includes('true') && flags.includes('false'));
  assert.deepEqual(rowsOf(env, 'beta_applications').map((r) => r.test_email), flags);
  assert.deepEqual(applies(env).map((r) => r.test_email), flags);
});

test('public rows carry a 32-character SHA-256 prefix of the browser id, never the raw id, and the private raw id hashes to it', () => {
  const env = makeEnv();
  // A fixed id whose digest has bytes below 0x10 and above 0x7f, so leading zeros and Apps Script's signed bytes both count.
  const ctx = visitCtx({ browserId: '00000000-0000-4000-8000-000000000001' });
  const bytes = crypto.createHash('sha256').update(ctx.browserId, 'utf8').digest().subarray(0, 16);
  assert.ok(bytes.some((b) => b < 0x10) && bytes.some((b) => b > 0x7f));
  assert.equal(post(env, W.events([event('visit', {}, ctx), event('demo_complete', { changes: 2 }, ctx)])), true);
  assert.equal(post(env, W.application(application(mail('hash.check'), ctx))), true);
  const [stored] = rowsOf(env, 'beta_applications');
  assert.equal(stored.browser_id, ctx.browserId, 'the private row keeps the raw id');
  const hashed = publicId(stored.browser_id);
  assert.equal(hashed, '11e594f481958c10e3015d0bf0447a22');
  assert.deepEqual(rowsOf(env, 'events').map((r) => [r.name, r.browser_id]), [['visit', hashed], ['demo_complete', hashed], ['beta_apply', hashed]]);
  assert.ok(!JSON.stringify(env.tabs.events.rows).includes(ctx.browserId), 'no public cell holds the raw id');

  assert.equal(post(env, W.application(application(mail('hash.again'), ctx))), true);
  assert.equal(rowsOf(env, 'beta_applications').length, 1, 'the same browser is still recognized by its raw id');
});

test('anything records.js would not build is refused, and nothing of a refused message is written', () => {
  const env = makeEnv();
  assert.equal(R.buildEvent('beta_apply', {}, visitCtx()), null, 'the page cannot build beta_apply');
  const good = {
    preset: event('demo_start', { preset: 'weekday' }),
    changes: event('proposal_view', { changes: 4 }),
    choice: event('feedback_submit', { choice: 'would_use' }),
    application: application(mail('strict.check')),
    feedback: feedback('would_use', '좋아요'),
  };
  const eventCases = {
    'unknown key': (e) => { e.extra = 1; },
    'the old team key': (e) => { e.team = false; },
    'missing key': (e) => { delete e.src; },
    'missing webdriver': (e) => { delete e.webdriver; },
    'unknown name': (e) => { e.name = 'page_view'; },
    'beta_apply sent by the page': (e) => { e.name = 'beta_apply'; e.props = {}; },
    'prop the name does not take': (e) => { e.props = { changes: 3 }; },
    'unknown prop': (e) => { e.props.text = 'free text'; },
    'unknown preset': (e) => { e.props.preset = 'holiday'; },
    'props null': (e) => { e.props = null; },
    'props a list': (e) => { e.props = []; },
    'schema_version 2': (e) => { e.schema_version = 2; },
    'event_id in upper case': (e) => { e.event_id = e.event_id.toUpperCase(); },
    'browser_id not a uuid': (e) => { e.browser_id = 'browser-1'; },
    'session_id empty': (e) => { e.session_id = ''; },
    'at without milliseconds': (e) => { e.at = e.at.replace(/\.\d{3}Z$/, 'Z'); },
    'at with an offset': (e) => { e.at = e.at.replace('Z', '+00:00'); },
    'at not a calendar day': (e) => { e.at = '2026-02-30T00:00:00.000Z'; },
    'at as a number': (e) => { e.at = Date.now(); },
    'src in upper case': (e) => { e.src = 'Insta'; },
    'src over 40': (e) => { e.src = 'a'.repeat(41); },
    'src with a space': (e) => { e.src = 'a b'; },
    'is_internal as a string': (e) => { e.is_internal = 'false'; },
    'is_test as a number': (e) => { e.is_test = 0; },
    'webdriver as a number': (e) => { e.webdriver = 0; },
    'unknown device': (e) => { e.device = 'tablet'; },
  };
  const applicationCases = {
    'unknown key': (r) => { r.name = 'x'; },
    'the old team key': (r) => { r.team = false; },
    'missing is_test': (r) => { delete r.is_test; },
    'missing browser_id': (r) => { delete r.browser_id; },
    'browser_id not a uuid': (r) => { r.browser_id = 'browser-1'; },
    'session_id in upper case': (r) => { r.session_id = r.session_id.toUpperCase(); },
    'src with a space': (r) => { r.src = 'a b'; },
    'is_internal as a string': (r) => { r.is_internal = 'false'; },
    'missing webdriver': (r) => { delete r.webdriver; },
    'unknown device': (r) => { r.device = 'tablet'; },
    'consent false': (r) => { r.consent = false; },
    'consent as a string': (r) => { r.consent = 'true'; },
    'older consent version': (r) => { r.consent_version = 'beta-consent-0'; },
    'email in upper case': (r) => { r.email = r.email.toUpperCase(); },
    'email with outer spaces': (r) => { r.email = ' ' + r.email + ' '; },
    'email with a control character': (r) => { r.email += '\u0007'; },
    'email without a dot in the domain': (r) => { r.email = mail('user', 'localhost'); },
    'email with a space': (r) => { r.email = mail('a b'); },
    'email over 254': (r) => { r.email = 'a'.repeat(64) + '@' + 'b'.repeat(185) + '.test'; },
    'email as a number': (r) => { r.email = 5; },
    'application_id not a uuid': (r) => { r.application_id = 'app-1'; },
    'is_test as a string': (r) => { r.is_test = 'false'; },
  };
  const feedbackCases = {
    'unknown key': (r) => { r.email = mail('x'); },
    'a browser id': (r) => { r.browser_id = R.randomId(); },
    'unknown choice': (r) => { r.choice = 'love_it'; },
    'text over 500': (r) => { r.text = '가'.repeat(R.TEXT_MAX + 1); },
    'text as a number': (r) => { r.text = 5; },
    'text null': (r) => { r.text = null; },
    'missing text': (r) => { delete r.text; },
    'feedback_id not a uuid': (r) => { r.feedback_id += '0'; },
    'missing is_test': (r) => { delete r.is_test; },
  };
  const refused = [];
  for (const [name, mutate] of Object.entries(eventCases)) {
    const e = clone(good.preset);
    mutate(e);
    refused.push(['event ' + name, W.events([event('visit'), e])]);
  }
  for (const changes of [12, -1, 1.5, '3', null]) {
    const e = clone(good.changes);
    e.props.changes = changes;
    refused.push(['changes ' + JSON.stringify(changes), W.events([e])]);
  }
  for (const choice of ['maybe', 1]) {
    const e = clone(good.choice);
    e.props.choice = choice;
    refused.push(['event choice ' + JSON.stringify(choice), W.events([e])]);
  }
  for (const [name, mutate] of Object.entries(applicationCases)) {
    const r = clone(good.application);
    mutate(r);
    refused.push(['application ' + name, W.application(r)]);
  }
  for (const [name, mutate] of Object.entries(feedbackCases)) {
    const r = clone(good.feedback);
    mutate(r);
    refused.push(['feedback ' + name, W.feedback(r)]);
  }
  refused.push(
    ['extra envelope key', { ...W.events([good.preset]), extra: 1 }],
    ['wire version 2', { ...W.events([good.preset]), v: 2 }],
    ['wire version as a string', { ...W.application(good.application), v: '1' }],
    ['unknown kind', { v: 1, kind: 'event', events: [good.preset] }],
    ['kind __proto__', { v: 1, kind: '__proto__', record: good.feedback }],
    ['kind constructor', { v: 1, kind: 'constructor', record: good.feedback }],
    ['events under record', { v: 1, kind: 'events', record: good.preset }],
    ['application under events', { v: 1, kind: 'application', events: [good.application] }],
    ['no events', W.events([])],
    ['51 events', W.events(Array.from({ length: R.MAX_EVENTS + 1 }, () => event('visit')))],
    ['events not a list', W.events(good.preset)],
    ['record null', W.feedback(null)],
    ['application sent as feedback', W.feedback(good.application)],
    ['malformed JSON', '{"v":1,'],
    ['a JSON list', '[]'],
    ['JSON null', 'null'],
    ['a JSON string', '"events"'],
    ['empty body', ''],
  );
  for (const [name, msg] of refused) assert.equal(post(env, msg), false, name);
  assert.equal(storedRowCount(env), 0, 'a valid event next to an invalid one is not written either');

  assert.equal(post(env, W.events([good.preset, good.changes, good.choice])), true, 'the untouched records still pass');
  assert.equal(post(env, W.application(good.application)), true);
  assert.equal(post(env, W.feedback(good.feedback)), true);
  assert.equal(storedRowCount(env), 6, 'three events, an application with its public event, and one feedback');
});

/* ---------- idempotence and receipts ---------- */

test('a resent record is acknowledged without a second row: events by event_id, applications by application_id, feedback by feedback_id', () => {
  const env = makeEnv();
  const ctx = visitCtx();
  const batch = [event('visit', {}, ctx), event('demo_start', { preset: 'custom' }, ctx)];
  assert.equal(post(env, W.events(batch)), true);
  assert.equal(post(env, W.events(batch)), true);
  const next = event('proposal_view', { changes: 2 }, ctx);
  assert.equal(post(env, W.events([batch[1], next, next])), true);
  assert.deepEqual(rowsOf(env, 'events').map((r) => r.event_id), [batch[0].event_id, batch[1].event_id, next.event_id]);

  const a = application(mail('resend'), ctx);
  const f = feedback('not_for_me', '아직은 필요 없어요');
  for (let i = 0; i < 3; i++) {
    assert.equal(post(env, W.application(a)), true);
    assert.equal(post(env, W.feedback(f)), true);
  }
  env.cache.clear();
  assert.equal(post(env, W.application(a)), true, 'still a duplicate once the cache is gone');
  assert.equal(post(env, W.feedback(f)), true);
  assert.equal(rowsOf(env, 'beta_applications').length, 1);
  assert.equal(applies(env).length, 1);
  assert.equal(rowsOf(env, 'feedback').length, 1);
});

test('the same browser applying again is acknowledged with no new rows, and two browsers with one email both get rows', () => {
  const env = makeEnv();
  const ctx = visitCtx();
  const first = application(mail('first.try'), ctx);
  const again = application(mail('second.try'), ctx);
  assert.equal(postText(env, W.application(first)), '{"ok":true}');
  assert.equal(postText(env, W.application(again)), '{"ok":true}');
  assert.deepEqual(rowsOf(env, 'beta_applications').map((r) => r.application_id), [first.application_id]);
  assert.deepEqual(applies(env).map((r) => r.event_id), [first.application_id]);
  assert.equal(receipt(env, 'application', again.application_id), true);

  const one = application(mail('shared.inbox'));
  const two = application(mail('shared.inbox'));
  assert.equal(post(env, W.application(one)), true);
  assert.equal(post(env, W.application(two)), true);
  const shared = rowsOf(env, 'beta_applications').filter((r) => r.email === mail('shared.inbox'));
  assert.deepEqual(shared.map((r) => r.browser_id), [one.browser_id, two.browser_id], 'the analysis merges these by email');
  assert.deepEqual(applies(env).slice(1).map((r) => r.browser_id), [publicId(one.browser_id), publicId(two.browser_id)]);
});

test('a run that stopped between the private row and the public event reads as unconfirmed, and the resend finishes it', () => {
  const env = makeEnv({ now: '2026-12-07T05:00:00.000Z' });
  const a = application(mail('heal'));
  env.tabs.events.failWrites = true;
  assert.equal(post(env, W.application(a)), false);
  assert.equal(rowsOf(env, 'beta_applications').length, 1, 'the private row was written');
  assert.equal(applies(env).length, 0, 'the public event was not');
  assert.equal(receipt(env, 'application', a.application_id), false, 'so the page sends it again');

  env.tabs.events.failWrites = false;
  env.clock.now = Date.parse('2026-12-07T05:00:09.000Z');
  assert.equal(post(env, W.application(a)), true);
  assert.equal(rowsOf(env, 'beta_applications').length, 1);
  const [ev] = applies(env);
  assert.deepEqual([ev.event_id, ev.at, ev.received_at, ev.browser_id], [a.application_id, '2026-12-07T05:00:00.000Z', '2026-12-07T05:00:00.000Z', publicId(a.browser_id)], 'the event keeps the time the application was stored');
  assert.equal(receipt(env, 'application', a.application_id), true);
  assert.equal(post(env, W.application(a)), true);
  assert.equal(applies(env).length, 1, 'a later resend adds nothing');

  const full = makeEnv();
  const b = application(mail('heal.full'));
  full.tabs.events.failWrites = true;
  assert.equal(post(full, W.application(b)), false);
  full.tabs.events.failWrites = false;
  fill(full.tabs.events, 300000);
  assert.equal(post(full, W.application(b)), false, 'no room for the public event, so no ack');
  assert.equal(receipt(full, 'application', b.application_id), false);
  full.tabs.events.rows.pop();
  assert.equal(post(full, W.application(b)), true);
  assert.equal(applies(full).length, 1);
});

test('a receipt is true only for a stored id of that kind: from the cache first, from the sheets once the cache expires', () => {
  const env = makeEnv();
  const a = application(mail('receipt'));
  const f = feedback('with_changes', '알림이 있으면 좋겠어요');
  const e = event('visit');
  assert.equal(receipt(env, 'application', a.application_id), false, 'not sent yet');
  assert.equal(post(env, W.application(a)), true);
  assert.equal(post(env, W.feedback(f)), true);
  assert.equal(post(env, W.events([e])), true);
  assert.equal(receipt(env, 'application', a.application_id), true, 'an earlier false answer does not stick');
  assert.equal(receipt(env, 'feedback', f.feedback_id), true);
  assert.equal(receipt(env, 'feedback', a.application_id), false, 'kind and id must match');
  assert.equal(receipt(env, 'application', f.feedback_id), false);
  assert.equal(receipt(env, 'events', e.event_id), false, 'events have no receipt');
  assert.equal(receipt(env, 'application', R.randomId()), false);

  env.log.sheetsDown = true;
  assert.equal(receipt(env, 'application', a.application_id), true, 'a remembered ack needs no sheet');
  assert.equal(receipt(env, 'feedback', R.randomId()), false);
  env.log.sheetsDown = false;

  env.cache.clear();
  assert.equal(receipt(env, 'application', a.application_id), true, 'the exact id lookups outlive the cache');
  assert.equal(receipt(env, 'feedback', f.feedback_id), true);
  env.log.sheetsDown = true;
  assert.equal(receipt(env, 'feedback', f.feedback_id), true, 'a found id is remembered again');

  const res = get(env, { route: 'receipt', kind: 'feedback', id: f.feedback_id, callback: 'maruneReceipt_7' });
  assert.equal(res.out.text, 'maruneReceipt_7({"ack":true})');
  assert.equal(res.out.mime, MIME.JAVASCRIPT);
});

test('receipt parameters are strict, and a callback that is not a plain name is never echoed', () => {
  const env = makeEnv();
  const a = application(mail('params'));
  assert.equal(post(env, W.application(a)), true);
  const id = a.application_id;
  for (const bad of ['', 'x', id.toUpperCase(), id + 'a', ' ' + id, id.replace(/-/g, ''), id.slice(0, 35), "' OR 1=1"]) {
    assert.equal(receipt(env, 'application', bad), false, bad);
  }
  for (const kind of ['', 'APPLICATION', 'applications', 'beta_applications', 'events', '__proto__', 'constructor', 'toString', 'hasOwnProperty', undefined]) {
    assert.equal(receipt(env, kind, id), false, String(kind));
  }
  for (const callback of ['alert(1)//', '1abc', 'a.b', 'a-b', '<script>', 'cb;x', 'a'.repeat(42), '']) {
    const res = get(env, { route: 'receipt', kind: 'application', id, callback });
    assert.equal(res.out.text, '{"ack":true}', callback);
    assert.equal(res.out.mime, MIME.JSON);
  }
  const longest = 'a'.repeat(41);
  assert.equal(get(env, { route: 'receipt', kind: 'application', id, callback: longest }).out.text, `${longest}({"ack":true})`);
});

test('health says only whether the setup works, and unknown routes never open a workbook', () => {
  const env = makeEnv();
  assert.equal(get(env, { route: 'health', callback: 'cb' }).out.text, 'cb({"configured":true})');
  assert.equal(get(env, { route: 'health' }).out.text, '{"configured":true}');
  assert.equal(health(makeEnv({ configure: false })), false);

  env.log.opened.length = 0;
  const probes = [
    {}, { route: '' }, { route: 'Health' }, { route: 'events' }, { route: 'read', table: 'beta_applications' },
    { action: 'read', table: 'feedback' }, { route: '__proto__' }, { route: 'receipts', kind: 'application', id: R.randomId() },
  ];
  for (const p of probes) assert.equal(get(env, { ...p, callback: 'cb' }).out.text, 'cb({"error":"unknown_route"})', JSON.stringify(p));
  assert.equal(get(env, { route: 'nope', callback: 'alert(1)//' }).out.text, '{"error":"unknown_route"}');
  assert.equal(env.gas.doGet().text, '{"error":"unknown_route"}');
  assert.deepEqual(env.log.opened, [], 'no workbook was opened');
});

/* ---------- lock and configuration ---------- */

test('writes happen only under the script lock; while the lock is busy nothing is written or acknowledged', () => {
  const env = makeEnv();
  assert.equal(post(env, W.events([event('visit')])), true);
  assert.equal(post(env, W.application(application(mail('lock.first')))), true);
  assert.equal(post(env, W.feedback(feedback('would_use'))), true);
  assert.equal(env.log.writesOutsideLock, 0);
  assert.equal(env.log.lockHeld, false, 'released after each request');
  assert.equal(storedRowCount(env), 4);

  env.log.lockAvailable = false;
  const e = event('visit');
  const a = application(mail('lock.busy'));
  const f = feedback('not_for_me');
  assert.equal(post(env, W.events([e])), false);
  assert.equal(post(env, W.application(a)), false);
  assert.equal(post(env, W.feedback(f)), false);
  assert.equal(storedRowCount(env), 4);
  assert.equal(receipt(env, 'application', a.application_id), false);
  assert.equal(receipt(env, 'feedback', f.feedback_id), false);

  env.log.lockAvailable = true;
  env.tabs.feedback.failWrites = true;
  assert.equal(post(env, W.feedback(f)), false, 'a failed write is not acknowledged');
  assert.equal(env.log.lockHeld, false, 'the lock is released after a failed write');
  assert.equal(receipt(env, 'feedback', f.feedback_id), false);
  env.tabs.feedback.failWrites = false;
  assert.equal(post(env, W.feedback(f)), true, 'the same record goes through on retry');
  assert.equal(post(env, W.application(a)), true);
  assert.equal(receipt(env, 'feedback', f.feedback_id), true);
});

test('nothing is written or acknowledged unless both ids are set, differ, and each workbook holds exactly its own tabs', () => {
  assert.equal(health(makeEnv()), true);
  const ALL = ['events', 'application', 'feedback'];
  const ROWS = { events: 1, application: 2, feedback: 1 };
  const cases = [
    ['EVENTS_SHEET_ID unset', ALL, (env) => env.props.delete('EVENTS_SHEET_ID')],
    ['PRIVATE_SHEET_ID unset', ALL, (env) => env.props.delete('PRIVATE_SHEET_ID')],
    ['PRIVATE_SHEET_ID malformed', ALL, (env) => env.props.set('PRIVATE_SHEET_ID', 'not a workbook id')],
    ['both ids name the public workbook', ALL, (env) => env.props.set('PRIVATE_SHEET_ID', PUBLIC_ID)],
    ['both ids name the private workbook', ALL, (env) => env.props.set('EVENTS_SHEET_ID', PRIVATE_ID)],
    ['ids swapped', ALL, (env) => { env.props.set('EVENTS_SHEET_ID', PRIVATE_ID); env.props.set('PRIVATE_SHEET_ID', PUBLIC_ID); }],
    ['public workbook also holds feedback', ['events', 'application'], (env) => { env.books[PUBLIC_ID].tabs.feedback = env.sheet(HEADERS.feedback); }],
    ['public workbook also holds beta_applications', ['events', 'application'], (env) => { env.books[PUBLIC_ID].tabs.beta_applications = env.sheet(HEADERS.beta_applications); }],
    ['private workbook also holds events', ['application', 'feedback'], (env) => { env.books[PRIVATE_ID].tabs.events = env.sheet(HEADERS.events); }],
    ['renamed header', ['application'], (env) => { env.tabs.beta_applications.rows[0][3] = 'mail'; }],
    ['headers out of order', ['feedback'], (env) => { const h = env.tabs.feedback.rows[0]; [h[3], h[4]] = [h[4], h[3]]; }],
    ['extra header column', ['events', 'application'], (env) => { env.tabs.events.rows[0].push('note'); }],
    ['missing header column', ['feedback'], (env) => { env.tabs.feedback.rows[0].pop(); }],
    ['events tab missing', ['events', 'application'], (env) => { delete env.books[PUBLIC_ID].tabs.events; }],
    ['feedback tab missing', ['feedback'], (env) => { delete env.books[PRIVATE_ID].tabs.feedback; }],
  ];
  for (const [name, refused, breakSetup] of cases) {
    const env = makeEnv();
    breakSetup(env);
    const sent = { events: event('visit'), application: application(mail('setup')), feedback: feedback('would_use', '설정') };
    const wired = { events: W.events([sent.events]), application: W.application(sent.application), feedback: W.feedback(sent.feedback) };
    for (const kind of ALL) assert.equal(post(env, wired[kind]), !refused.includes(kind), `${name}: ${kind}`);
    const expected = ALL.filter((kind) => !refused.includes(kind)).reduce((n, kind) => n + ROWS[kind], 0);
    assert.equal(storedRowCount(env), expected, `${name}: a refused kind writes nothing anywhere`);
    assert.equal(receipt(env, 'application', sent.application.application_id), !refused.includes('application'), name);
    assert.equal(receipt(env, 'feedback', sent.feedback.feedback_id), !refused.includes('feedback'), name);
    assert.equal(health(env), false, name);
  }
});

/* ---------- caps ---------- */

test('daily caps close at 20000 event rows from the page, 300 applications, and 500 feedback, and reopen at midnight in Seoul', () => {
  const env = makeEnv({ now: '2026-12-07T14:00:00.000Z' }); // 23:00 in Seoul
  const ctx = visitCtx();

  const batches = Array.from({ length: 20000 / R.MAX_EVENTS }, () => Array.from({ length: R.MAX_EVENTS }, () => event('visit', {}, ctx)));
  for (const b of batches.slice(0, -1)) assert.equal(post(env, W.events(b)), true);

  const browsers = Array.from({ length: 300 }, () => visitCtx());
  const apps = browsers.map((b, i) => application(mail('cap' + i), b));
  for (const a of apps) assert.equal(post(env, W.application(a)), true);
  assert.equal(post(env, W.events(batches.at(-1))), true, 'the beta_apply rows the server wrote do not use up the page events cap');
  const lateEvent = event('demo_start', { preset: 'weekday' }, ctx);
  assert.equal(post(env, W.events([lateEvent])), false);
  assert.equal(post(env, W.events(batches[0])), true, 'a stored batch is still acknowledged');

  const newBrowser = application(mail('cap.new'));
  assert.equal(post(env, W.application(newBrowser)), false);
  assert.equal(post(env, W.application(application(mail('cap.again'), browsers[7]))), true, 'the same browser applying again is still acknowledged');
  assert.equal(post(env, W.application(apps[0])), true, 'a stored application_id is still acknowledged');

  const notes = Array.from({ length: 500 }, () => feedback('would_use'));
  for (const f of notes) assert.equal(post(env, W.feedback(f)), true);
  const lateNote = feedback('with_changes');
  assert.equal(post(env, W.feedback(lateNote)), false);
  assert.equal(post(env, W.feedback(notes[0])), true);

  assert.deepEqual(
    [rowsOf(env, 'events').length - applies(env).length, applies(env).length, rowsOf(env, 'beta_applications').length, rowsOf(env, 'feedback').length],
    [20000, 300, 300, 500],
  );
  assert.equal(receipt(env, 'application', newBrowser.application_id), false);
  assert.equal(receipt(env, 'feedback', lateNote.feedback_id), false);

  env.clock.now = Date.parse('2026-12-07T14:59:59.999Z');
  assert.equal(post(env, W.feedback(lateNote)), false, 'one millisecond before midnight in Seoul');
  const propsBefore = env.props.size;
  env.clock.now = Date.parse('2026-12-07T15:00:00.000Z'); // midnight in Seoul, still 7 December in UTC
  assert.equal(post(env, W.application(newBrowser)), true);
  assert.equal(post(env, W.feedback(lateNote)), true);
  assert.equal(post(env, W.events([lateEvent])), true);
  assert.equal(env.props.size, propsBefore, 'counters of the day before are dropped, so Script Properties do not grow per day');
});

test('total row caps hold events at 300000, beta_applications at 5000, and feedback at 5000 rows; a full events tab also stops applications', () => {
  const env = makeEnv();
  fill(env.tabs.events, 300000 - 1);
  const ctx = visitCtx();
  const [e1, e2] = [event('visit', {}, ctx), event('demo_start', { preset: 'custom' }, ctx)];
  assert.equal(post(env, W.events([e1, e2])), false, 'two rows would pass the cap, so neither is written');
  assert.equal(post(env, W.events([e1])), true);
  assert.equal(post(env, W.events([e2])), false);
  assert.equal(post(env, W.events([e1])), true, 'a stored event is still acknowledged');
  assert.equal(env.tabs.events.rows.length, 300001);
  const blocked = application(mail('no.room'), ctx);
  assert.equal(post(env, W.application(blocked)), false, 'no room for its public event');
  assert.deepEqual(rowsOf(env, 'beta_applications'), []);
  assert.equal(receipt(env, 'application', blocked.application_id), false);

  const priv = makeEnv();
  fill(priv.tabs.beta_applications, 5000 - 1);
  fill(priv.tabs.feedback, 5000 - 1);
  const [a1, a2] = [application(mail('total.one')), application(mail('total.two'))];
  assert.equal(post(priv, W.application(a1)), true);
  assert.equal(post(priv, W.application(a2)), false);
  assert.equal(post(priv, W.application(a1)), true);
  const [f1, f2] = [feedback('would_use'), feedback('would_use')];
  assert.equal(post(priv, W.feedback(f1)), true);
  assert.equal(post(priv, W.feedback(f2)), false);
  assert.equal(post(priv, W.feedback(f1)), true);
  assert.deepEqual([priv.tabs.beta_applications.rows.length, priv.tabs.feedback.rows.length, applies(priv).length], [5001, 5001, 1]);
  assert.equal(receipt(priv, 'application', a2.application_id), false);
  assert.equal(receipt(priv, 'feedback', f2.feedback_id), false);
});

/* ---------- cells, body size, logs ---------- */

test('every cell is written as text: formula starts get an apostrophe and control characters are dropped', () => {
  const env = makeEnv();
  for (const text of ['=HYPERLINK("http://x","y")', '+1+1', '-2+3', '@SUM(1)', '=cmd|calc!A0']) {
    assert.equal(post(env, W.feedback(feedback('with_changes', text))), true, text);
    assert.equal(rowsOf(env, 'feedback').at(-1).text, "'" + text);
  }
  const raw = (text) => ({ v: 1, kind: 'feedback', record: { feedback_id: R.randomId(), choice: 'would_use', text, is_test: false } });
  assert.equal(post(env, raw('\t=1+1  ')), true);
  assert.equal(rowsOf(env, 'feedback').at(-1).text, "'=1+1", 'trimmed, then guarded');
  assert.equal(post(env, raw('a\u0000b\u0007c\u007f\td\ne')), true);
  assert.equal(rowsOf(env, 'feedback').at(-1).text, 'abc\td\ne', 'tabs and line breaks inside the text stay');

  for (const email of ['+' + mail('plus'), '-' + mail('minus'), '=' + mail('equals')]) {
    assert.equal(post(env, W.application(application(email))), true, email);
    assert.equal(rowsOf(env, 'beta_applications').at(-1).email, "'" + email);
  }
  const promo = visitCtx({ src: '-promo' });
  assert.equal(post(env, W.events([event('visit', {}, promo)])), true);
  assert.equal(post(env, W.application(application(mail('promo'), promo))), true);
  assert.deepEqual(rowsOf(env, 'events').filter((r) => r.browser_id === publicId(promo.browserId)).map((r) => [r.name, r.src]), [['visit', "'-promo"], ['beta_apply', "'-promo"]]);

  for (const s of allSheets(env)) {
    assert.equal(s.untyped, 0, 'every written cell is a string in a text-formatted cell');
    assert.equal(s.formulaLike, 0, 'no written cell starts like a formula');
  }
});

test('the largest messages records.js can build fit the 24000-character body, and a longer body is refused', () => {
  const env = makeEnv();
  const ctx = visitCtx({ src: 'z'.repeat(40), isInternal: true, isTest: true, webdriver: true, device: 'desktop' });
  const widest = R.EVENT_NAMES.map((name) => event(name, { preset: 'deadline', changes: R.MAX_CHANGES, choice: 'with_changes' }, ctx))
    .reduce((x, y) => (JSON.stringify(y).length > JSON.stringify(x).length ? y : x));
  const eventsBody = JSON.stringify(W.events(Array.from({ length: R.MAX_EVENTS }, () => ({ ...widest, event_id: R.randomId() }))));
  assert.ok(eventsBody.length <= 24000, `${eventsBody.length}`);
  assert.equal(post(env, eventsBody), true);

  const applicationBody = JSON.stringify(W.application(application('a'.repeat(64) + '@' + 'b'.repeat(184) + '.test', ctx)));
  assert.ok(applicationBody.length <= 24000, `${applicationBody.length}`);
  assert.equal(post(env, applicationBody), true);

  // A lone surrogate is the character JSON.stringify widens most, to six characters.
  const feedbackBody = JSON.stringify(W.feedback(feedback('with_changes', '\ud800'.repeat(R.TEXT_MAX))));
  assert.ok(feedbackBody.length <= 24000, `${feedbackBody.length}`);
  assert.equal(post(env, feedbackBody), true);

  const padded = (length) => {
    const body = JSON.stringify(W.feedback(feedback('would_use', '경계')));
    return body + ' '.repeat(length - body.length);
  };
  assert.equal(post(env, padded(24000)), true, 'exactly 24000 characters');
  assert.equal(post(env, padded(24001)), false, '24001 characters');
});

test('failure logs carry only an error name, and no mail service is ever touched', () => {
  const env = makeEnv();
  const sentinel = mail('private.sentinel');
  assert.equal(post(env, `{"v":1,"kind":"application","record":{"email":"${sentinel}"`), false);
  env.services.SpreadsheetApp.openById = () => { throw new TypeError('cannot open for ' + sentinel); };
  assert.equal(post(env, W.application(application(sentinel))), false);
  env.services.SpreadsheetApp.openById = () => {
    const err = new Error('x');
    err.name = sentinel;
    throw err;
  };
  assert.equal(post(env, W.feedback(feedback('would_use', sentinel))), false);
  assert.deepEqual(env.log.console.map((line) => line.match(/[A-Za-z]+$/)[0]), ['SyntaxError', 'TypeError', 'Error']);
  for (const line of env.log.console) assert.ok(!line.includes('sentinel') && !line.includes('\n'), line);
  assert.equal(env.log.mailCalls, 0);
});

/* ---------- one-time setup ---------- */

const tabNames = (env) => Object.fromEntries(Object.entries(env.books).map(([id, b]) => [id, Object.keys(b.tabs).sort()]));
const bookSnapshot = (env) => JSON.stringify(Object.entries(env.books).map(([id, b]) => [id, Object.entries(b.tabs).map(([name, s]) => [name, s.rows])]));

test('setupWorkbooks turns two blank workbooks into a working setup, and a second run changes nothing', () => {
  const env = makeEnv({ blank: true });
  assert.equal(health(env), false);
  assert.deepEqual(env.gas.setupWorkbooks(), { events: 'created', beta_applications: 'created', feedback: 'created' });
  assert.deepEqual(tabNames(env), { [PUBLIC_ID]: ['Sheet1', 'events'], [PRIVATE_ID]: ['Sheet1', 'beta_applications', 'feedback'] });
  for (const tab of Object.keys(HEADERS)) assert.deepEqual(sheetOf(env, tab).rows, [HEADERS[tab]], tab);
  assert.equal(health(env), true);

  const ctx = visitCtx();
  assert.equal(post(env, W.events([event('visit', {}, ctx)])), true);
  assert.equal(post(env, W.application(application(mail('after.setup'), ctx))), true);
  assert.equal(post(env, W.feedback(feedback('would_use', '설정 뒤'))), true);
  const before = bookSnapshot(env);
  assert.deepEqual(env.gas.setupWorkbooks(), { events: 'already fine', beta_applications: 'already fine', feedback: 'already fine' });
  assert.equal(bookSnapshot(env), before);
  assert.ok(env.log.console.some((line) => line.includes('"events":"already fine"')), 'the editor log shows the outcome');
});

test('setupWorkbooks writes the header into an empty tab and leaves a tab with matching content alone', () => {
  const env = makeEnv({ blank: true });
  env.books[PUBLIC_ID].tabs.events = env.sheet(null);
  const kept = env.sheet(HEADERS.feedback);
  kept.rows.push(['f-1', '2026-12-07', '1', 'would_use', '이미 있던 의견', 'false']);
  env.books[PRIVATE_ID].tabs.feedback = kept;
  const keptRows = JSON.stringify(kept.rows);
  assert.deepEqual(env.gas.setupWorkbooks(), { events: 'header written', beta_applications: 'created', feedback: 'already fine' });
  assert.equal(JSON.stringify(kept.rows), keptRows);
  assert.deepEqual(sheetOf(env, 'events').rows, [HEADERS.events]);
  assert.equal(health(env), true);
});

test('setupWorkbooks throws naming the tab and writes nothing when a tab holds other content or sits in the wrong workbook', () => {
  const cases = [
    ['feedback', 'a different header row', (env) => { env.books[PRIVATE_ID].tabs.feedback = env.sheet([...HEADERS.feedback.slice(0, -1), 'test_flag']); }],
    ['events', 'an extra header column', (env) => { env.books[PUBLIC_ID].tabs.events = env.sheet([...HEADERS.events, 'note']); }],
    ['events', 'data under an empty first row', (env) => { const s = env.sheet(null); s.rows.push([], ['stray']); env.books[PUBLIC_ID].tabs.events = s; }],
    ['beta_applications', 'a private tab in the public workbook', (env) => { env.books[PUBLIC_ID].tabs.beta_applications = env.sheet(null); }],
    ['events', 'the public tab in the private workbook', (env) => { env.books[PRIVATE_ID].tabs.events = env.sheet(HEADERS.events); }],
  ];
  for (const [tab, name, arrange] of cases) {
    const env = makeEnv({ blank: true });
    arrange(env);
    const before = bookSnapshot(env);
    assert.throws(() => env.gas.setupWorkbooks(), (err) => err.message.startsWith(tab + ':'), name);
    assert.equal(bookSnapshot(env), before, `${name}: nothing written or created`);
  }
});

test('setupWorkbooks refuses unset or equal workbook ids before opening a workbook', () => {
  const cases = [
    ['EVENTS_SHEET_ID', (env) => env.props.delete('EVENTS_SHEET_ID')],
    ['PRIVATE_SHEET_ID', (env) => env.props.delete('PRIVATE_SHEET_ID')],
    ['PRIVATE_SHEET_ID', (env) => env.props.set('PRIVATE_SHEET_ID', 'not a workbook id')],
    ['different workbooks', (env) => env.props.set('PRIVATE_SHEET_ID', PUBLIC_ID)],
  ];
  for (const [named, arrange] of cases) {
    const env = makeEnv({ blank: true });
    arrange(env);
    const before = bookSnapshot(env);
    assert.throws(() => env.gas.setupWorkbooks(), (err) => err.message.includes(named), named);
    assert.deepEqual(env.log.opened, []);
    assert.equal(bookSnapshot(env), before);
  }
});

test('no request reaches setupWorkbooks', () => {
  const env = makeEnv({ blank: true });
  const before = bookSnapshot(env);
  for (const p of [{ route: 'setupWorkbooks' }, { route: 'setup' }, { action: 'setupWorkbooks' }]) {
    assert.equal(get(env, { ...p, callback: 'cb' }).out.text, 'cb({"error":"unknown_route"})', JSON.stringify(p));
  }
  assert.equal(post(env, { v: 1, kind: 'setupWorkbooks' }), false);
  assert.equal(post(env, { v: 1, kind: 'setupWorkbooks', record: {} }), false);
  assert.deepEqual(env.log.opened, []);
  assert.equal(bookSnapshot(env), before);
});

/* ---------- merge groups for the analysis (Merge.gs) ---------- */

const MERGES_HEADER = ['group_id', 'browser_id'];
const mergesOf = (env) => env.books[PUBLIC_ID].tabs.merges?.rows;
const tabsBesideMerges = (env) => JSON.stringify(Object.values(env.books).map((b) => Object.entries(b.tabs).filter(([name]) => name !== 'merges').map(([name, s]) => [name, s.rows])));
const applyFrom = (env, ctx, email) => assert.equal(post(env, W.application(application(email, ctx))), true, email);

test('writeMergeGroups lists each browser whose application email another browser used, hashed like the public rows, with no email', () => {
  const env = makeEnv();
  const [a1, a2, b1, b2, b3, solo] = Array.from({ length: 6 }, () => visitCtx());
  for (const [ctx, email] of [[a1, mail('shared.one')], [b1, mail('shared.two')], [solo, mail('solo')], [a2, mail('shared.one')], [b2, mail('shared.two')], [b3, mail('shared.two')]]) {
    applyFrom(env, ctx, email);
  }
  // Rows the server never writes: an email in another case with outer spaces, and one browser twice with one email.
  const handTyped = R.randomId();
  const twice = R.randomId();
  const privateRow = (email, browser) => env.tabs.beta_applications.rows.push([R.randomId(), '2026-12-07T03:00:00.000Z', '1', email, browser, 'beta-consent-1', 'false', 'false']);
  privateRow('  ' + mail('Shared.One').toUpperCase() + ' ', handTyped);
  privateRow(mail('only.me'), twice);
  privateRow(mail('only.me'), twice);
  const before = tabsBesideMerges(env);

  assert.deepEqual(env.gas.writeMergeGroups(), { applications: 9, groups: 2, browsers: 6 });
  assert.deepEqual(mergesOf(env), [
    MERGES_HEADER,
    ['1', publicId(a1.browserId)], ['1', publicId(a2.browserId)], ['1', publicId(handTyped)],
    ['2', publicId(b1.browserId)], ['2', publicId(b2.browserId)], ['2', publicId(b3.browserId)],
  ]);
  const applied = applies(env).map((r) => r.browser_id);
  for (const ctx of [a1, a2, b1, b2, b3]) assert.ok(applied.includes(publicId(ctx.browserId)), 'the id on that browser\'s public beta_apply row');
  assert.equal(tabsBesideMerges(env), before, 'no other tab changed');
  assert.deepEqual(tabNames(env), { [PUBLIC_ID]: ['events', 'merges'], [PRIVATE_ID]: ['beta_applications', 'feedback'] });

  const publicCells = JSON.stringify(Object.values(env.books[PUBLIC_ID].tabs).map((s) => s.rows));
  assert.ok(!publicCells.includes('@') && !publicCells.includes('shared') && !publicCells.includes(a1.browserId), 'no email and no raw id in the public workbook');
  const merges = env.books[PUBLIC_ID].tabs.merges;
  assert.deepEqual([merges.untyped, merges.formulaLike], [0, 0], 'every cell written as text');
  assert.equal(env.log.console.at(-1), 'writeMergeGroups {"applications":9,"groups":2,"browsers":6}');
  assert.ok(env.log.console.every((line) => !line.includes('@')), 'the log holds counts only');
});

test('a re-run of writeMergeGroups replaces the merges rows and leaves every other tab alone', () => {
  const env = makeEnv();
  const [x, y, z, w] = Array.from({ length: 4 }, () => visitCtx());
  applyFrom(env, x, mail('pair'));
  applyFrom(env, y, mail('pair'));
  applyFrom(env, z, mail('alone'));
  assert.deepEqual(env.gas.writeMergeGroups(), { applications: 3, groups: 1, browsers: 2 });
  const first = JSON.stringify(mergesOf(env));
  const before = tabsBesideMerges(env);
  assert.deepEqual(env.gas.writeMergeGroups(), { applications: 3, groups: 1, browsers: 2 });
  assert.equal(JSON.stringify(mergesOf(env)), first, 'the same rows again');
  assert.equal(tabsBesideMerges(env), before);

  applyFrom(env, w, mail('alone'));
  assert.deepEqual(env.gas.writeMergeGroups(), { applications: 4, groups: 2, browsers: 4 });
  env.tabs.beta_applications.rows.splice(1, 2); // the pair's rows leave the private tab
  const events = JSON.stringify(env.tabs.events.rows);
  assert.deepEqual(env.gas.writeMergeGroups(), { applications: 2, groups: 1, browsers: 2 });
  assert.deepEqual(mergesOf(env), [MERGES_HEADER, ['1', publicId(z.browserId)], ['1', publicId(w.browserId)]], 'no row of an earlier run is left');
  env.tabs.beta_applications.rows.splice(1);
  assert.deepEqual(env.gas.writeMergeGroups(), { applications: 0, groups: 0, browsers: 0 });
  assert.deepEqual(mergesOf(env), [MERGES_HEADER]);
  assert.equal(JSON.stringify(env.tabs.events.rows), events);
});

test('writeMergeGroups writes nothing when the merges tab holds other content or the setup does not hold', () => {
  const cases = [
    ['a merges tab with another header', (env) => { env.books[PUBLIC_ID].tabs.merges = env.sheet(['note']); env.books[PUBLIC_ID].tabs.merges.rows.push(['kept']); }, /merges: the tab has content/],
    ['EVENTS_SHEET_ID unset', (env) => env.props.delete('EVENTS_SHEET_ID'), /EVENTS_SHEET_ID/],
    ['both ids name the private workbook', (env) => env.props.set('EVENTS_SHEET_ID', PRIVATE_ID), /different workbooks/],
    ['the private workbook also holds events', (env) => { env.books[PRIVATE_ID].tabs.events = env.sheet(HEADERS.events); }, /crossover/],
    ['the events header differs', (env) => { env.tabs.events.rows[0][5] = 'browser'; }, /headers differ/],
  ];
  for (const [name, arrange, error] of cases) {
    const env = makeEnv();
    applyFrom(env, visitCtx(), mail('pair'));
    applyFrom(env, visitCtx(), mail('pair'));
    arrange(env);
    const before = bookSnapshot(env);
    assert.throws(() => env.gas.writeMergeGroups(), error, name);
    assert.equal(bookSnapshot(env), before, `${name}: nothing written or created`);
  }
});

test('no request reaches writeMergeGroups', () => {
  const env = makeEnv();
  applyFrom(env, visitCtx(), mail('pair'));
  applyFrom(env, visitCtx(), mail('pair'));
  const before = bookSnapshot(env);
  for (const p of [{ route: 'writeMergeGroups' }, { route: 'merges' }, { action: 'writeMergeGroups' }]) {
    assert.equal(get(env, { ...p, callback: 'cb' }).out.text, 'cb({"error":"unknown_route"})', JSON.stringify(p));
  }
  assert.equal(post(env, { v: 1, kind: 'writeMergeGroups' }), false);
  assert.equal(post(env, { v: 1, kind: 'merges', record: {} }), false);
  assert.equal(bookSnapshot(env), before);
  assert.equal(mergesOf(env), undefined);
});

test('the public events and merges tabs, as CSV, are what tools/analyze-xyz.mjs reads', () => {
  const env = makeEnv({ now: '2026-12-07T03:00:00.000Z' }); // noon in Seoul, inside the period
  const ctx = (over = {}) => visitCtx({ now: () => Date.parse('2026-12-07T01:00:00.000Z'), ...over });
  const [phone, laptop, solo, team, tester] = [ctx(), ctx(), ctx(), ctx({ isInternal: true }), ctx()];
  assert.equal(post(env, W.events([event('visit', {}, phone), event('demo_complete', { changes: 2 }, phone)])), true);
  assert.equal(post(env, W.events([event('visit', {}, solo), event('demo_complete', { changes: 0 }, solo)])), true);
  assert.equal(post(env, W.events([event('demo_complete', { changes: 1 }, team), event('demo_complete', { changes: 3 }, tester)])), true);
  applyFrom(env, phone, mail('same.person', 'notexample.com'));
  applyFrom(env, laptop, mail('same.person', 'notexample.com')); // the same person on a second browser, without the demo
  applyFrom(env, team, mail('team.member', 'notexample.com'));
  applyFrom(env, tester, mail('tester', 'example.com'));
  env.gas.writeMergeGroups();

  const csv = (rows) => `${rows.map((r) => r.map((c) => (/[",\r\n]/.test(c) ? `"${c.replace(/"/g, '""')}"` : c)).join(',')).join('\n')}\n`;
  const r = XYZ.analyze({ events: csv(env.tabs.events.rows), merges: csv(mergesOf(env)), t0: '2026-12-06T10:00:00+09:00', end: '2026-12-07T23:59:59+09:00' });
  assert.deepEqual([r.input.browsers, r.valid_browsers, r.test.y, r.test.z], [5, 3, 3, 1], 'phone and laptop are one browser, the team browser is out, the test address is not in Z');
  assert.deepEqual(r.merged_units, { units: 1, browsers: 2 });
  assert.equal(r.funnel.beta_apply, 1);
});

/* ---------- the shipped files ---------- */

test('Code.gs and Merge.gs name no mail, Drive, or fetch service and hold no workbook id', () => {
  for (const src of [GAS_SRC, MERGE_SRC]) {
    assert.ok(!/\b(MailApp|GmailApp|UrlFetchApp|DriveApp|DocumentApp|FormApp)\b/.test(src), 'the deploy asks only for spreadsheet access');
    assert.ok(!/openByUrl|docs\.google\.com/.test(src));
    assert.ok(!/['"][A-Za-z0-9_-]{25,}['"]/.test(src), 'no quoted value long enough to be a workbook id');
  }
});

test('Merge.gs declares no top-level name that Code.gs declares, since Apps Script files share one global scope', () => {
  const declared = (src) => [...src.matchAll(/^(?:function|var)\s+([A-Za-z_$][\w$]*)/gm)].map((m) => m[1]);
  const code = new Set(declared(GAS_SRC));
  assert.ok(code.has('openTab') && code.has('TABS') && declared(MERGE_SRC).includes('writeMergeGroups'), 'the pattern finds declarations');
  assert.deepEqual(declared(MERGE_SRC).filter((name) => code.has(name)), []);
});

test('the README gives each header row as one tab-separated line that matches the workbook contract', () => {
  const lines = README.split('\n').filter((line) => line.includes('\t'));
  assert.deepEqual(lines.sort(), Object.values(HEADERS).map((h) => h.join('\t')).sort());
});
