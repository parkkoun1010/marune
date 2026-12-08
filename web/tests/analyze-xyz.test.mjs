// Tests for tools/analyze-xyz.mjs, the XyZ analysis of docs/xyz-preregistration.md, on synthetic public tabs.
// Run from web/: node --test tests/analyze-xyz.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const TOOL_URL = new URL('../../tools/analyze-xyz.mjs', import.meta.url);
const X = await import(TOOL_URL);
const execFileAsync = promisify(execFile);

// The public events header as the backend writes it (backend/beta/README.md).
const HEADER = 'received_at,event_id,schema_version,name,at,browser_id,session_id,src,is_internal,is_test,webdriver,device,preset,changes,choice,test_email';
const T0 = '2026-12-06T10:00:00+09:00';
const END = '2026-12-07T23:59:59+09:00';

// A Seoul wall time such as '2026-12-06 12:00' or '2026-12-07 23:59:59.999', as the UTC ISO text the sheet holds.
const kst = (t) => new Date(`${t.replace(' ', 'T')}+09:00`).toISOString();
const IN = kst('2026-12-06 12:00');
const LATER = kst('2026-12-07 09:30');
// A stand-in for the hashed browser id of a named browser.
const browser = (who) => crypto.createHash('sha256').update(who).digest('hex').slice(0, 32);

// One row of the public events tab.
function row(name, who, at, { team = false, test = false, webdriver = false, testEmail = false } = {}) {
  const cells = {
    received_at: at, event_id: crypto.randomUUID(), schema_version: '1', name, at, browser_id: browser(who), session_id: crypto.randomUUID(),
    src: '', is_internal: String(team), is_test: String(test), webdriver: String(webdriver), device: 'mobile', preset: '', changes: '', choice: '',
    test_email: name === 'beta_apply' ? String(testEmail) : '',
  };
  return HEADER.split(',').map((h) => cells[h]).join(',');
}
const withCell = (line, column, value) => line.split(',').map((c, i) => (HEADER.split(',')[i] === column ? value : c)).join(',');
const eventsCsv = (rows) => `${[HEADER, ...rows].join('\n')}\n`;
const mergesCsv = (groups) => `${['group_id,browser_id', ...Object.entries(groups).flatMap(([g, whos]) => whos.map((who) => `${g},${browser(who)}`))].join('\n')}\n`;
const run = (rows, groups = {}) => X.analyze({ events: eventsCsv(rows), merges: mergesCsv(groups), t0: T0, end: END });
// y browsers that completed the demo, the first z of which applied.
const sample = (y, z) => Array.from({ length: y }, (_, i) => [row('demo_complete', `b${i}`, IN), ...(i < z ? [row('beta_apply', `b${i}`, LATER)] : [])]).flat();

test('Y counts the valid browsers that completed the demo, and Z those of Y that applied, in either order and once each', () => {
  const r = run([
    row('visit', 'full', IN), row('demo_start', 'full', IN), row('proposal_view', 'full', IN), row('demo_complete', 'full', IN), row('beta_apply', 'full', LATER),
    row('beta_apply', 'applied-first', IN), row('demo_complete', 'applied-first', LATER),
    row('visit', 'no-apply', IN), row('demo_complete', 'no-apply', IN), row('demo_complete', 'no-apply', LATER),
    row('visit', 'apply-only', IN), row('beta_apply', 'apply-only', IN),
    row('visit', 'feedback', IN), row('feedback_submit', 'feedback', LATER),
  ]);
  assert.equal(r.valid_browsers, 5);
  assert.deepEqual([r.test.y, r.test.z, r.test.rate], [3, 2, 2 / 3], 'apply-only applied without completing the demo, so Z leaves it out');
  assert.deepEqual(r.funnel, { visit: 4, demo_start: 1, proposal_view: 1, demo_complete: 3, beta_apply: 3, feedback_submit: 1 });
});

test('each exclusion rule removes what the pre-registration names, in its order, and the table counts each step', () => {
  const r = run([
    row('visit', 'team-later', IN), row('demo_complete', 'team-later', IN), row('visit', 'team-later', LATER, { team: true }),
    row('demo_complete', 'team-after-end', IN), row('visit', 'team-after-end', kst('2026-12-09 12:00'), { team: true }),
    row('visit', 'preview', IN, { test: true }), row('demo_complete', 'preview', IN, { test: true }), row('beta_apply', 'preview', IN, { test: true }),
    row('visit', 'robot', IN, { webdriver: true }), row('demo_complete', 'robot', IN, { webdriver: true }),
    row('visit', 'half-robot', IN), row('demo_complete', 'half-robot', IN, { webdriver: true }),
    row('demo_complete', 'before', kst('2026-12-06 09:59:59.999')),
    row('demo_complete', 'at-t0', kst('2026-12-06 10:00')),
    row('demo_complete', 'last-ms', kst('2026-12-07 23:59:59.999')),
    row('demo_complete', 'after', kst('2026-12-08 00:00')),
    row('demo_complete', 'late-apply', IN), row('beta_apply', 'late-apply', kst('2026-12-08 00:00')),
    row('demo_complete', 'test-mail', IN), row('beta_apply', 'test-mail', IN, { testEmail: true }),
    row('beta_apply', 'test-mail-only', IN, { testEmail: true }),
    row('demo_complete', 'pair-1', IN), row('beta_apply', 'pair-1', IN), row('beta_apply', 'pair-2', LATER),
    row('visit', 'ok', IN), row('demo_complete', 'ok', IN), row('beta_apply', 'ok', IN),
  ], { 1: ['pair-1', 'pair-2'] });
  assert.deepEqual(r.exclusions, [
    { step: 'merge', label: '같은 이메일 브라우저 합침', browsers_removed: 1, records_removed: 0, browsers_left: 14 },
    { rule: 1, label: '팀 브라우저', browsers_removed: 2, records_removed: 5, browsers_left: 12 },
    { rule: 2, label: '테스트 기록', browsers_removed: 2, records_removed: 6, browsers_left: 10 },
    { rule: 3, label: '기간 밖 기록', browsers_removed: 2, records_removed: 3, browsers_left: 8 },
    { rule: 4, label: '시험용 이메일', browsers_removed: 1, records_removed: 2, browsers_left: 7 },
    { rule: 5, label: '중복 신청', browsers_removed: 0, records_removed: 1, browsers_left: 7 },
  ]);
  assert.equal(r.valid_browsers, 7, 'half-robot, at-t0, last-ms, late-apply, test-mail, the pair, ok');
  assert.deepEqual([r.test.y, r.test.z], [6, 2], 'the webdriver record was half-robot\'s only demo_complete; only the pair and ok applied in time with a real address');
  assert.equal(r.funnel.beta_apply, 2);
});

test('the browsers of one merges group are one browser in Y and in Z', () => {
  const rows = [
    row('demo_complete', 'phone', IN), row('beta_apply', 'laptop', LATER),
    row('demo_complete', 'tab-1', IN), row('beta_apply', 'tab-1', IN), row('demo_complete', 'tab-2', IN), row('beta_apply', 'tab-2', LATER),
    row('demo_complete', 'desk', IN), row('beta_apply', 'desk', IN), row('beta_apply', 'pocket', LATER), // pocket only applied again
    row('demo_complete', 'solo', IN),
  ];
  const merged = run(rows, { 1: ['phone', 'laptop'], 2: ['tab-1', 'tab-2'], 3: ['desk', 'pocket'] });
  assert.deepEqual([merged.valid_browsers, merged.test.y, merged.test.z], [4, 4, 3], 'completed on one browser and applied on the other counts in both');
  assert.deepEqual(merged.merged_units, { units: 3, browsers: 6 }, 'pocket counts as merged though its repeat application is dropped');
  const apart = run(rows);
  assert.deepEqual([apart.valid_browsers, apart.test.y, apart.test.z], [7, 5, 3], 'without the merges tab each browser counts alone');
});

test('a merged unit is one browser for the team rule too, and browsers that share a test address still merge', () => {
  const r = run([
    row('visit', 'team-phone', IN, { team: true }), row('beta_apply', 'team-phone', IN, { team: true }),
    row('demo_complete', 'team-laptop', IN), row('beta_apply', 'team-laptop', LATER), // opened without ?team=1
    row('demo_complete', 'tester-a', IN), row('beta_apply', 'tester-a', IN, { testEmail: true }),
    row('demo_complete', 'tester-b', IN), row('beta_apply', 'tester-b', LATER, { testEmail: true }),
  ], { 1: ['team-phone', 'team-laptop'], 2: ['tester-a', 'tester-b'] });
  assert.deepEqual([r.valid_browsers, r.test.y, r.test.z], [1, 1, 0]);
  assert.deepEqual([r.exclusions[1].browsers_removed, r.exclusions[1].records_removed], [1, 4], 'the team rule removes the whole unit');
});

test('app metrics count browsers among all valid browsers and among Y, and a return needs a later date in Seoul', () => {
  const r = run([
    row('demo_complete', 'night-owl', IN),
    row('web_app_click', 'night-owl', IN), row('web_app_click', 'night-owl', LATER),
    row('app_open', 'night-owl', kst('2026-12-06 23:30')), row('app_open', 'night-owl', kst('2026-12-07 00:10')), // a day apart in Seoul, the same day in UTC
    row('app_open', 'morning', kst('2026-12-07 08:30')), row('app_open', 'morning', kst('2026-12-07 10:00')), // the same day in Seoul, a day apart in UTC
    row('app_open', 'early', kst('2026-12-06 09:00')), row('app_open', 'early', kst('2026-12-07 12:00')), // the first open is before T0
    row('demo_complete', 'planner', IN), row('app_open', 'planner', IN), row('app_week_saved', 'planner', IN),
    row('app_replan_applied', 'planner', LATER), row('app_record_saved', 'planner', LATER), row('app_event_added', 'planner', LATER),
    row('demo_complete', 'demo-only', IN),
    row('web_app_click', 'demo-only', LATER),
  ]);
  assert.deepEqual([r.app.valid_browsers, r.app.y], [5, 3]);
  assert.deepEqual(r.app.metrics, {
    web_app_click: { all: 2, y: 2 },
    app_open: { all: 4, y: 2 },
    app_week_saved: { all: 1, y: 1 },
    app_replan_applied: { all: 1, y: 1 },
    app_record_saved: { all: 1, y: 1 },
    app_open_later_day: { all: 1, y: 1 },
  });
});

test('the p-value is the exact upper binomial tail', () => {
  // Expected digits come from Python's fractions module, rounded half up.
  const cases = [
    [50, 10, '0.10', '0.0245379357045915'], // Y = 50 needs 10, as the pre-registration computed
    [50, 9, '0.10', '0.0578672057180943'],
    [30, 7, '0.10', '0.0258267886619099'], // Y = 30 needs 7
    [30, 6, '0.10', '0.0731901083998798'],
    [26, 21, '0.30', '0.000000127796276315352'], // the midterm's test
    [3, 1, '0.10', '0.271000000000000'],
    [0, 0, '0.10', '1.00000000000000'],
    [50, 50, '0.10', `0.${'0'.repeat(49)}100000000000000`],
  ];
  for (const [n, k, p0, expected] of cases) assert.equal(X.decimal(X.upperTail(n, k, p0), 15), expected, `${k} of ${n}`);
  assert.equal(X.decimal(X.upperTail(26, 21, '0.30'), 3), '0.000000128', 'as the midterm reported it');
});

test('the decision uses the pre-registration\'s words, and the Wilson interval matches the midterm', () => {
  const yes = run(sample(50, 10)).test;
  assert.deepEqual([yes.y, yes.z, yes.p_value_text, yes.decision], [50, 10, '0.0245379', '가설을 지지합니다']);
  const no = run(sample(50, 9)).test;
  assert.deepEqual([no.p_value_text, no.decision], ['0.0578672', '통계적으로 지지되지 않음'], '18% is above 10% and still not supported');

  const midterm = X.wilson(21, 26);
  assert.deepEqual([(midterm.low * 100).toFixed(1), (midterm.high * 100).toFixed(1)], ['62.1', '91.5']);
  for (const [k, n, low, high] of [[10, 50, 0.11243750015776112, 0.3303710593222542], [0, 30, 0, 0.11351339317396876]]) { // from Python
    const w = X.wilson(k, n);
    assert.ok(Math.abs(w.low - low) < 1e-12 && Math.abs(w.high - high) < 1e-12, `${k} of ${n}`);
  }
  assert.deepEqual(yes.wilson95, X.wilson(10, 50));

  const empty = run([row('visit', 'x', IN)]).test;
  assert.deepEqual([empty.y, empty.z, empty.rate, empty.p_value, empty.wilson95, empty.decision], [0, 0, null, 1, null, '통계적으로 지지되지 않음']);
});

test('input that is not the two public tabs is refused, naming the sheet row', () => {
  const ok = { events: eventsCsv([row('visit', 'a', IN)]), merges: mergesCsv({}), t0: T0, end: END };
  const cases = [
    ['the merges tab given as events', { events: mergesCsv({}) }, /events: the first row/],
    ['a sign-in page instead of a CSV', { merges: '<!DOCTYPE html><html>' }, /merges: the first row/],
    ['at without milliseconds', { events: eventsCsv([withCell(row('visit', 'a', IN), 'at', IN.replace('.000Z', 'Z'))]) }, /events row 2: at/],
    ['is_test not a boolean', { events: eventsCsv([withCell(row('visit', 'a', IN), 'is_test', '0')]) }, /events row 2: is_test/],
    ['a short row', { events: `${HEADER}\nx,y\n` }, /events row 2: expected 16 columns/],
    ['a raw browser id in merges', { merges: `group_id,browser_id\n1,${crypto.randomUUID()}\n` }, /merges row 2: browser_id/],
    ['a browser in two groups', { merges: `group_id,browser_id\n1,${browser('a')}\n2,${browser('a')}\n` }, /merges row 3: .* is in groups 1 and 2/],
    ['t0 without an offset', { t0: '2026-12-06T10:00:00' }, /--t0 must be an ISO time with an offset/],
    ['end before t0', { end: '2026-12-05T23:59:59+09:00' }, /--t0 must come before --end/],
  ];
  for (const [name, change, error] of cases) assert.throws(() => X.analyze({ ...ok, ...change }), error, name);

  // What an export may add: quoted fields, an empty trailing column, CRLF line ends, and blank lines.
  const rows = [row('demo_complete', 'a', IN), row('beta_apply', 'a', LATER)];
  const exported = `${eventsCsv(rows).trim().split('\n').map((line) => `${line.split(',').map((c) => `"${c}"`).join(',')},`).join('\r\n')}\r\n\r\n`;
  assert.deepEqual(X.analyze({ ...ok, events: exported }), X.analyze({ ...ok, events: eventsCsv(rows) }));
});

test('the command prints the Markdown report and the same result as JSON, from files and from redirecting URLs', async () => {
  const events = eventsCsv(sample(30, 7));
  const merges = mergesCsv({});
  const expected = X.analyze({ events, merges, t0: T0, end: END });
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'analyze-xyz-'));
  fs.writeFileSync(path.join(dir, 'events.csv'), events);
  fs.writeFileSync(path.join(dir, 'merges.csv'), merges);
  const tool = (...args) => execFileAsync(process.execPath, [fileURLToPath(TOOL_URL), ...args]);
  const jsonOf = (stdout) => JSON.parse(stdout.match(/```json\n([\s\S]*)\n```\n$/)[1]);

  const fromFiles = await tool('--events', path.join(dir, 'events.csv'), '--merges', path.join(dir, 'merges.csv'), '--t0', T0, '--end', END);
  assert.deepEqual(jsonOf(fromFiles.stdout), expected);
  assert.match(fromFiles.stdout, /^판정: 가설을 지지합니다$/m);
  assert.match(fromFiles.stdout, /^\| p-value = P\(X ≥ 7 \\\| n = 30, p = 0\.10\) \| 0\.0258268 \|$/m);

  // The sheet's export URL answers with a redirect to the CSV.
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://localhost');
    if (url.pathname === '/export') {
      res.writeHead(307, { location: `/csv/${url.searchParams.get('gid')}` }).end();
      return;
    }
    const body = { '/csv/1': events, '/csv/2': merges }[url.pathname];
    res.writeHead(body === undefined ? 404 : 200, { 'content-type': 'text/csv' }).end(body ?? '');
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const sheet = `http://127.0.0.1:${server.address().port}/export?format=csv`;
  try {
    const fromUrls = await tool('--events', `${sheet}&gid=1`, '--merges', `${sheet}&gid=2`, '--t0', T0, '--end', END);
    assert.deepEqual(jsonOf(fromUrls.stdout), expected);
    await assert.rejects(tool('--events', `${sheet}&gid=1`, '--merges', `${sheet}&gid=9`, '--t0', T0, '--end', END), (err) => err.code === 1 && /HTTP 404/.test(err.stderr));
  } finally {
    server.closeAllConnections();
    server.close();
  }
  await assert.rejects(tool('--events', path.join(dir, 'events.csv')), (err) => err.code === 2 && /^usage:/.test(err.stderr));
  await assert.rejects(tool('--events', path.join(dir, 'merges.csv'), '--merges', path.join(dir, 'merges.csv'), '--t0', T0, '--end', END), (err) => err.code === 1 && /events: the first row/.test(err.stderr));
  fs.rmSync(dir, { recursive: true });
});
