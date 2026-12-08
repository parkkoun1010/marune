/* Marune beta experiment backend. A standalone Apps Script project, separate from the survey script.
 *
 * Web app routes (nothing else is reachable):
 *   POST text/plain JSON built by web/js/records.js -> {"ok":true|false}. The page posts with no-cors and cannot read it.
 *   GET ?route=receipt&kind=application|feedback&id=<uuid>&callback=<name> -> JSONP {"ack":true|false}
 *   GET ?route=health&callback=<name> -> JSONP {"configured":true|false}
 *   any other GET -> {"error":"unknown_route"}, and no workbook is opened
 *
 * Workbook ids come only from Script Properties:
 *   EVENTS_SHEET_ID   public workbook, tab events (anonymous funnel events keyed by a hash of a random browser id)
 *   PRIVATE_SHEET_ID  private workbook, tabs beta_applications and feedback
 * Writes are refused while either id is missing, the ids are equal, a header row differs,
 * or a workbook holds a tab of the other one.
 *
 * The page never sends beta_apply. Storing an application also writes its public beta_apply event under the
 * same lock, so the public funnel counts exactly the stored applications (docs/xyz-preregistration.md).
 *
 * setupWorkbooks() is run once by hand from the Apps Script editor. No route or request parameter reaches it.
 */

var TZ = 'Asia/Seoul';
var WIRE_VERSION = 1;
var SCHEMA_VERSION = 1;
var CONSENT_VERSIONS = ['beta-consent-1', 'launch-consent-1'];
var MAX_BODY = 24000;
var TEXT_MAX = 500;
var MAX_EVENTS = 50;
var MAX_CHANGES = 11;
var CACHE_TTL = 21600; // seconds, the CacheService maximum
var LOCK_WAIT_MS = 15000;

// These lists repeat web/js/records.js. tests/beta-backend.test.mjs fails when the two drift apart.
var EVENT_NAMES = ['visit', 'web_app_click', 'demo_start', 'proposal_view', 'demo_complete', 'feedback_submit',
  'app_open', 'app_week_saved', 'app_event_added', 'app_replan_applied', 'app_record_saved', 'app_backup_exported'];
var PRESETS = ['custom', 'weekday', 'weekend', 'deadline'];
var FEEDBACK_CHOICES = ['would_use', 'with_changes', 'not_for_me'];
var EVENT_PROPS = {
  visit: [],
  web_app_click: [],
  demo_start: ['preset'],
  proposal_view: ['changes'],
  demo_complete: ['changes'],
  feedback_submit: ['choice'],
  app_open: [],
  app_week_saved: [],
  app_event_added: [],
  app_replan_applied: [],
  app_record_saved: [],
  app_backup_exported: []
};
var PROP_OK = {
  preset: function (v) { return has(PRESETS, v); },
  changes: function (v) { return Number.isInteger(v) && v >= 0 && v <= MAX_CHANGES; },
  choice: function (v) { return has(FEEDBACK_CHOICES, v); }
};
// Domains reserved for testing (RFC 2606, RFC 6761), as isTestEmail in records.js treats them.
var TEST_DOMAINS = ['example.com', 'example.org', 'example.net', 'test', 'invalid', 'localhost'];

var EVENT_KEYS = ['schema_version', 'event_id', 'name', 'at', 'browser_id', 'session_id', 'src', 'is_internal', 'is_test', 'webdriver', 'device', 'props'];
var APPLICATION_KEYS = ['application_id', 'email', 'browser_id', 'session_id', 'src', 'is_internal', 'is_test', 'webdriver', 'device', 'consent', 'consent_version'];
var FEEDBACK_KEYS = ['feedback_id', 'choice', 'text', 'is_test'];

// Destination tabs. book names the Script Property that holds the workbook id. The events daily cap counts
// only what the page sends; the beta_apply events the server writes count only against the events total.
// hashed names a column that append() writes as hashId(value), so the public tab never holds a raw browser id.
var TABS = {
  events: {
    book: 'EVENTS_SHEET_ID', id: 'event_id', hashed: 'browser_id', perDay: 20000, total: 300000,
    headers: ['received_at', 'event_id', 'schema_version', 'name', 'at', 'browser_id', 'session_id', 'src', 'is_internal', 'is_test', 'webdriver', 'device', 'preset', 'changes', 'choice', 'test_email']
  },
  beta_applications: {
    book: 'PRIVATE_SHEET_ID', id: 'application_id', perDay: 300, total: 5000,
    headers: ['application_id', 'received_at', 'schema_version', 'email', 'browser_id', 'consent_version', 'is_test', 'test_email']
  },
  feedback: {
    book: 'PRIVATE_SHEET_ID', id: 'feedback_id', perDay: 500, total: 5000,
    headers: ['feedback_id', 'created_date', 'schema_version', 'choice', 'text', 'is_test']
  }
};

// Wire kinds that carry one record, each with a receipt route. Events come in batches and have none.
var RECORDS = {
  application: { tab: 'beta_applications', row: applicationRow, write: writeApplication },
  feedback: { tab: 'feedback', row: feedbackRow, write: writeFeedback }
};

var UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
var ISO_MS_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/;
var SRC_RE = /^[a-z0-9._-]{0,40}$/;
var EMAIL_RE = /^[^\s@]+@[^\s@.][^\s@]*\.[^\s@.]{2,}$/;
var CALLBACK_RE = /^[A-Za-z_][A-Za-z0-9_]{0,40}$/;
var BOOK_ID_RE = /^[A-Za-z0-9_-]{20,120}$/;
var CONTROL_RE = /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g;
var FORMULA_START_RE = /^[=+\-@\t\r]/;

/* ---------- web app entry points ---------- */

function doGet(e) {
  var p = (e && e.parameter) || {};
  var result;
  try {
    if (p.route === 'receipt') result = { ack: receipt(p.kind, p.id) };
    else if (p.route === 'health') result = { configured: health() };
    else result = { error: 'unknown_route' };
  } catch (err) {
    result = p.route === 'health' ? { configured: false } : { ack: false };
  }
  return output(result, p.callback);
}

function doPost(e) {
  var ok = false;
  try {
    var body = e && e.postData ? e.postData.contents : null;
    if (typeof body === 'string' && body.length > 0 && body.length <= MAX_BODY) ok = handle(JSON.parse(body)) === true;
  } catch (err) {
    ok = false;
    console.error('beta write failed: ' + errorName(err));
  }
  return output({ ok: ok }, null);
}

function output(obj, callback) {
  var text = JSON.stringify(obj);
  if (typeof callback === 'string' && CALLBACK_RE.test(callback)) {
    return ContentService.createTextOutput(callback + '(' + text + ')').setMimeType(ContentService.MimeType.JAVASCRIPT);
  }
  return ContentService.createTextOutput(text).setMimeType(ContentService.MimeType.JSON);
}

function errorName(err) {
  return err && /^[A-Za-z]{1,40}$/.test(String(err.name)) ? String(err.name) : 'Error';
}

/* ---------- validation: each record must be exactly what records.js builds ---------- */

function handle(msg) {
  if (!isObject(msg) || msg.v !== WIRE_VERSION) return false;
  if (msg.kind === 'events') {
    var rows = exactKeys(msg, ['v', 'kind', 'events']) ? eventRows(msg.events) : null;
    return rows ? writeEvents(rows) : false;
  }
  if (typeof msg.kind !== 'string' || !own(RECORDS, msg.kind) || !exactKeys(msg, ['v', 'kind', 'record'])) return false;
  var row = RECORDS[msg.kind].row(msg.record);
  return row ? RECORDS[msg.kind].write(row) : false;
}

// All events of a batch, or null when any one is off.
function eventRows(list) {
  if (!isArray(list) || list.length < 1 || list.length > MAX_EVENTS) return null;
  var rows = [];
  for (var i = 0; i < list.length; i++) {
    var row = eventRow(list[i]);
    if (!row) return null;
    rows.push(row);
  }
  return rows;
}

// The fields every record about a visit carries, as visitFields in records.js builds them, or null.
function visitFields(r) {
  if (!isUuid(r.browser_id) || !isUuid(r.session_id) || typeof r.src !== 'string' || !SRC_RE.test(r.src)) return null;
  if (typeof r.is_internal !== 'boolean' || typeof r.is_test !== 'boolean' || typeof r.webdriver !== 'boolean') return null;
  if (r.device !== 'mobile' && r.device !== 'desktop') return null;
  return { browser_id: r.browser_id, session_id: r.session_id, src: r.src, is_internal: r.is_internal, is_test: r.is_test, webdriver: r.webdriver, device: r.device };
}

function eventRow(ev) {
  if (!exactKeys(ev, EVENT_KEYS) || ev.schema_version !== SCHEMA_VERSION || !has(EVENT_NAMES, ev.name)) return null;
  var visit = visitFields(ev);
  var p = ev.props;
  if (!visit || !isUuid(ev.event_id) || !isIsoMillis(ev.at) || !isObject(p) || !keysWithin(p, EVENT_PROPS[ev.name])) return null;
  for (var k in p) if (own(p, k) && !PROP_OK[k](p[k])) return null;
  return Object.assign(visit, {
    event_id: ev.event_id, schema_version: ev.schema_version, name: ev.name, at: ev.at, preset: p.preset, changes: p.changes, choice: p.choice
  });
}

function applicationRow(r) {
  if (!exactKeys(r, APPLICATION_KEYS) || !isUuid(r.application_id) || !isEmail(r.email)) return null;
  if (r.consent !== true || !has(CONSENT_VERSIONS, r.consent_version)) return null;
  var visit = visitFields(r);
  return visit && Object.assign(visit, {
    application_id: r.application_id, schema_version: SCHEMA_VERSION, email: r.email, consent_version: r.consent_version, test_email: isTestEmail(r.email)
  });
}

// Only the form normalizeEmail in records.js leaves: no control characters, no outer spaces, lower case.
function isEmail(v) {
  return typeof v === 'string' && v.length <= 254 && EMAIL_RE.test(v) && v === v.replace(CONTROL_RE, '').trim().toLowerCase();
}

function isTestEmail(email) {
  var domain = email.split('@').pop();
  for (var i = 0; i < TEST_DOMAINS.length; i++) {
    if (domain === TEST_DOMAINS[i] || domain.endsWith('.' + TEST_DOMAINS[i])) return true;
  }
  return false;
}

function feedbackRow(r) {
  if (!exactKeys(r, FEEDBACK_KEYS) || !isUuid(r.feedback_id)) return null;
  if (typeof r.text !== 'string' || typeof r.is_test !== 'boolean') return null;
  var text = r.text.replace(CONTROL_RE, '').trim();
  if (text.length > TEXT_MAX || (!has(FEEDBACK_CHOICES, r.choice) && (r.choice !== 'general' || !text))) return null;
  return { feedback_id: r.feedback_id, schema_version: SCHEMA_VERSION, choice: r.choice, text: text, is_test: r.is_test };
}

/* ---------- writes ---------- */

function writeEvents(rows) {
  return locked(function () {
    var sheet = openTab('events');
    var seen = columnSet(sheet, 'events', 'event_id');
    var receivedAt = new Date().toISOString();
    var fresh = [];
    for (var i = 0; i < rows.length; i++) {
      if (seen[rows[i].event_id] === true) continue;
      seen[rows[i].event_id] = true;
      rows[i].received_at = receivedAt;
      fresh.push(rows[i]);
    }
    if (!fresh.length) return true;
    if (!withinCaps('events', sheet, fresh.length)) return false;
    append(sheet, 'events', fresh);
    countToday('events', fresh.length);
    return true;
  });
}

// A new application writes its private row, then its public beta_apply event. A resend of a stored
// application_id writes the public event when an earlier run stopped before it. The same browser applying with
// the same consent version is acknowledged with no new rows. The analysis still merges browsers by email.
function writeApplication(app) {
  return locked(function () {
    var priv = openTab('beta_applications');
    var pub = openTab('events');
    var id = app.application_id;
    var storedRow = rowOf(priv, 'beta_applications', 'application_id', id);
    if (storedRow) {
      if (!rowOf(pub, 'events', 'event_id', id)) {
        if (!roomFor('events', pub, 1)) return false;
        var stored = readRow(priv, 'beta_applications', storedRow);
        append(pub, 'events', [applyEvent(app, stored.received_at, stored.test_email)]);
      }
    } else if (!hasApplicationConsent(priv, app)) {
      if (!withinCaps('beta_applications', priv, 1) || !roomFor('events', pub, 1)) return false;
      app.received_at = new Date().toISOString();
      append(priv, 'beta_applications', [app]);
      countToday('beta_applications', 1);
      append(pub, 'events', [applyEvent(app, app.received_at, app.test_email)]);
    }
    rememberAck('application', id);
    return true;
  });
}

function hasApplicationConsent(sheet, app) {
  var rowCount = sheet.getLastRow() - 1;
  if (rowCount <= 0) return false;
  var browserCol = TABS.beta_applications.headers.indexOf('browser_id') + 1;
  return sheet.getRange(2, browserCol, rowCount, 2).getValues().some(function (row) {
    return row[0] === app.browser_id && row[1] === app.consent_version;
  });
}

// The public row of a stored application: its event_id is the application_id, and it carries no email.
function applyEvent(app, receivedAt, testEmail) {
  return {
    received_at: receivedAt, event_id: app.application_id, schema_version: SCHEMA_VERSION, name: 'beta_apply', at: receivedAt,
    browser_id: app.browser_id, session_id: app.session_id, src: app.src, is_internal: app.is_internal, is_test: app.is_test,
    webdriver: app.webdriver, device: app.device, test_email: testEmail
  };
}

function writeFeedback(row) {
  return locked(function () {
    var sheet = openTab('feedback');
    if (!rowOf(sheet, 'feedback', 'feedback_id', row.feedback_id)) {
      if (!withinCaps('feedback', sheet, 1)) return false;
      row.created_date = Utilities.formatDate(new Date(), TZ, 'yyyy-MM-dd');
      append(sheet, 'feedback', [row]);
      countToday('feedback', 1);
    }
    rememberAck('feedback', row.feedback_id);
    return true;
  });
}

function locked(fn) {
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(LOCK_WAIT_MS)) return false;
  try { return fn(); } finally { lock.releaseLock(); }
}

// Every cell is written as text. The apostrophe keeps a leading = + - @ tab or CR from starting a formula.
function cell(v) {
  if (v === null || v === undefined) return '';
  var s = String(v).replace(CONTROL_RE, '');
  return FORMULA_START_RE.test(s) ? "'" + s : s;
}

function append(sheet, tab, rows) {
  var headers = TABS[tab].headers;
  var hashed = TABS[tab].hashed;
  var values = [];
  for (var i = 0; i < rows.length; i++) {
    var line = [];
    for (var j = 0; j < headers.length; j++) {
      var v = rows[i][headers[j]];
      line.push(cell(headers[j] === hashed ? hashId(v) : v));
    }
    values.push(line);
  }
  var start = sheet.getLastRow() + 1;
  var need = start + values.length - 1;
  if (sheet.getMaxRows() < need) sheet.insertRowsAfter(sheet.getMaxRows(), need - sheet.getMaxRows());
  var range = sheet.getRange(start, 1, values.length, headers.length);
  range.setNumberFormat('@');
  range.setValues(values);
  SpreadsheetApp.flush();
}

// The first 32 lowercase hex characters of SHA-256 over the UTF-8 id. The private row keeps the raw id,
// so the analysis hashes it the same way to merge browsers by email.
function hashId(raw) {
  var bytes = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, String(raw), Utilities.Charset.UTF_8);
  var hex = '';
  for (var i = 0; i < 16; i++) hex += ('0' + ((bytes[i] + 256) % 256).toString(16)).slice(-2);
  return hex;
}

/* ---------- caps: per Seoul day in Script Properties, and per tab by its row count ---------- */

function capKey(tab) {
  return 'cap_' + tab + '_' + Utilities.formatDate(new Date(), TZ, 'yyyyMMdd');
}

function roomFor(tab, sheet, n) {
  return sheet.getLastRow() - 1 + n <= TABS[tab].total;
}

function withinCaps(tab, sheet, n) {
  var today = Number(PropertiesService.getScriptProperties().getProperty(capKey(tab)) || 0);
  return roomFor(tab, sheet, n) && today + n <= TABS[tab].perDay;
}

// Adds n to today's counter and drops this tab's counters from earlier days.
function countToday(tab, n) {
  var props = PropertiesService.getScriptProperties();
  var key = capKey(tab);
  var keys = props.getKeys();
  for (var i = 0; i < keys.length; i++) {
    if (keys[i].indexOf('cap_' + tab + '_') === 0 && keys[i] !== key) props.deleteProperty(keys[i]);
  }
  props.setProperty(key, String(Number(props.getProperty(key) || 0) + n));
}

/* ---------- receipt ---------- */

function receipt(kind, id) {
  if (typeof kind !== 'string' || !own(RECORDS, kind) || !isUuid(id)) return false;
  if (CacheService.getScriptCache().get(ackKey(kind, id)) === '1') return true;
  var tab = RECORDS[kind].tab;
  if (!rowOf(openTab(tab), tab, TABS[tab].id, id)) return false;
  // An application counts once its public beta_apply event exists too, so a run that stopped between the two is resent.
  if (kind === 'application' && !rowOf(openTab('events'), 'events', 'event_id', id)) return false;
  rememberAck(kind, id);
  return true;
}

function ackKey(kind, id) {
  return 'ack:' + kind + ':' + id;
}

function rememberAck(kind, id) {
  CacheService.getScriptCache().put(ackKey(kind, id), '1', CACHE_TTL);
}

/* ---------- configuration and sheets ---------- */

// Opens a destination tab only when the whole setup holds: both workbook ids set and different, the destination
// workbook holds no tab that belongs to the other one, and the tab's header row is exactly TABS[tab].headers.
function openTab(tab) {
  var home = TABS[tab].book;
  var book = SpreadsheetApp.openById(bookIds()[home]);
  for (var other in TABS) {
    if (own(TABS, other) && TABS[other].book !== home && book.getSheetByName(other)) throw new Error('crossover');
  }
  var sheet = book.getSheetByName(tab);
  if (!sheet || !exactHeaders(sheet, TABS[tab].headers)) throw new Error('tab missing or headers differ');
  return sheet;
}

// Both workbook ids, checked the same way for every write and for setupWorkbooks.
function bookIds() {
  var ids = { EVENTS_SHEET_ID: bookId('EVENTS_SHEET_ID'), PRIVATE_SHEET_ID: bookId('PRIVATE_SHEET_ID') };
  if (ids.EVENTS_SHEET_ID === ids.PRIVATE_SHEET_ID) throw new Error('EVENTS_SHEET_ID and PRIVATE_SHEET_ID must name different workbooks');
  return ids;
}

function bookId(prop) {
  var id = PropertiesService.getScriptProperties().getProperty(prop);
  if (typeof id !== 'string' || !BOOK_ID_RE.test(id)) throw new Error(prop + ' is not set to a workbook id');
  return id;
}

function exactHeaders(sheet, headers) {
  if (sheet.getLastColumn() !== headers.length) return false;
  var row = sheet.getRange(1, 1, 1, headers.length).getValues()[0];
  for (var i = 0; i < headers.length; i++) if (String(row[i]) !== headers[i]) return false;
  return true;
}

function health() {
  for (var tab in TABS) if (own(TABS, tab)) openTab(tab);
  return true;
}

/* ---------- one-time setup, run by hand from the Apps Script editor ---------- */

// Creates each missing tab in its own workbook and writes the header row into a tab that is completely
// empty, so the health route reports configured: true. It checks every tab before writing anything, and
// throws naming the tab when a tab has content with a different header row or sits in the other workbook.
// Nothing is deleted. Returns each tab's outcome: 'created', 'header written', or 'already fine'.
function setupWorkbooks() {
  var ids = bookIds();
  var books = {};
  var outcome = {};
  var tab;
  for (tab in TABS) {
    if (!own(TABS, tab)) continue;
    var home = TABS[tab].book;
    var book = books[home] || (books[home] = SpreadsheetApp.openById(ids[home]));
    for (var other in TABS) {
      if (own(TABS, other) && TABS[other].book !== home && book.getSheetByName(other)) {
        throw new Error(other + ': this tab belongs in the ' + TABS[other].book + ' workbook, not the ' + home + ' one');
      }
    }
    var sheet = book.getSheetByName(tab);
    if (!sheet) outcome[tab] = 'created';
    else if (sheet.getLastRow() === 0) outcome[tab] = 'header written';
    else if (exactHeaders(sheet, TABS[tab].headers)) outcome[tab] = 'already fine';
    else throw new Error(tab + ': the tab has content and its header row differs');
  }
  for (tab in outcome) {
    if (outcome[tab] === 'already fine') continue;
    var target = books[TABS[tab].book];
    var headers = TABS[tab].headers;
    var sheetToFill = outcome[tab] === 'created' ? target.insertSheet(tab) : target.getSheetByName(tab);
    sheetToFill.getRange(1, 1, 1, headers.length).setValues([headers]);
  }
  SpreadsheetApp.flush();
  console.log('setupWorkbooks ' + JSON.stringify(outcome));
  return outcome;
}

function columnSet(sheet, tab, header) {
  var set = {};
  var last = sheet.getLastRow();
  if (last < 2) return set;
  var values = sheet.getRange(2, TABS[tab].headers.indexOf(header) + 1, last - 1, 1).getValues();
  for (var i = 0; i < values.length; i++) set[String(values[i][0])] = true;
  return set;
}

// Row number of an exact, case-sensitive match in one column, or 0. Every value looked up is a uuid.
function rowOf(sheet, tab, header, value) {
  var last = sheet.getLastRow();
  if (last < 2) return 0;
  var hit = sheet.getRange(2, TABS[tab].headers.indexOf(header) + 1, last - 1, 1)
    .createTextFinder(value).matchEntireCell(true).matchCase(true).findNext();
  return hit ? hit.getRow() : 0;
}

function readRow(sheet, tab, row) {
  var headers = TABS[tab].headers;
  var values = sheet.getRange(row, 1, 1, headers.length).getValues()[0];
  var out = {};
  for (var i = 0; i < headers.length; i++) out[headers[i]] = values[i];
  return out;
}

/* ---------- small helpers ---------- */

function isObject(v) { return Object.prototype.toString.call(v) === '[object Object]'; }
function isArray(v) { return Object.prototype.toString.call(v) === '[object Array]'; }
function own(obj, k) { return Object.prototype.hasOwnProperty.call(obj, k); }
function has(list, v) { return list.indexOf(v) >= 0; }
function isUuid(v) { return typeof v === 'string' && UUID_RE.test(v); }

// What Date.prototype.toISOString gives: UTC, milliseconds, and a real calendar instant.
function isIsoMillis(v) {
  if (typeof v !== 'string' || !ISO_MS_RE.test(v)) return false;
  var t = Date.parse(v);
  return !isNaN(t) && new Date(t).toISOString() === v;
}

function keysWithin(obj, allowed) {
  for (var k in obj) if (own(obj, k) && !has(allowed, k)) return false;
  return true;
}

function exactKeys(obj, keys) {
  if (!isObject(obj) || !keysWithin(obj, keys)) return false;
  for (var i = 0; i < keys.length; i++) if (!own(obj, keys[i])) return false;
  return true;
}
