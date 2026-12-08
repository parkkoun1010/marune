// The XyZ test of docs/xyz-preregistration.md, computed from the public workbook alone: its events tab and the
// merges tab that web/backend/beta/Merge.gs writes. Each input is a CSV file or the sheet's CSV export URL.
// Node 18 or later, no dependencies. Prints the result as Markdown, then the same result as JSON.
//
//   node tools/analyze-xyz.mjs --events <csv> --merges <csv> --t0 <ISO time with offset> --end <ISO time with offset>
//
// How the rules are read, in the pre-registration's order:
//   unit  The browsers of one merges group are one unit from the start, since 관측 단위 comes before the exclusions.
//         Y, Z, and the rules below count that unit as one 브라우저.
//   1     A unit with an is_internal record at any time, outside the period too, loses all its records.
//   2     Records with is_test or webdriver are dropped one by one: the rule names records, not browsers.
//   3     Records are dropped when `at` is before --t0 or after the second --end names, so 23:59:59.999 still counts.
//         `at` is when the event happened. For beta_apply it is when the server stored the application.
//   4     beta_apply records with test_email are dropped, so they never reach Z. The unit keeps its other records.
//   5     Only a unit's earliest beta_apply stays.
// A unit with a record left is a valid browser. Y holds those with demo_complete, and Z those in Y with beta_apply,
// in either order. Each app metric counts the browsers that have it among all valid browsers and among Y.

import { realpathSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';

// The header rows web/backend/beta writes, column for column.
export const EVENTS_HEADER = ['received_at', 'event_id', 'schema_version', 'name', 'at', 'browser_id', 'session_id', 'src', 'is_internal', 'is_test', 'webdriver', 'device', 'preset', 'changes', 'choice', 'test_email'];
export const MERGES_HEADER = ['group_id', 'browser_id'];

const P0 = '0.10';
const ALPHA = '0.05';
const Z_975 = 1.959963984540054; // the standard normal 0.975 quantile, for a two-sided 95% interval
const Y_TARGET = 50;
const Y_MINIMUM = 30;
export const SUPPORTED = '가설을 지지합니다';
export const NOT_SUPPORTED = '통계적으로 지지되지 않음';

const FUNNEL = ['visit', 'demo_start', 'proposal_view', 'demo_complete', 'beta_apply', 'feedback_submit'];

// Each rule keeps a unit's records, given the period. The table order is the pre-registration's.
const RULES = [
  { rule: 1, label: '팀 브라우저', keep: (evs) => (evs.some((e) => e.internal) ? [] : evs) },
  { rule: 2, label: '테스트 기록', keep: (evs) => evs.filter((e) => !e.test && !e.webdriver) },
  { rule: 3, label: '기간 밖 기록', keep: (evs, period) => evs.filter((e) => e.at >= period.from && e.at < period.until) },
  { rule: 4, label: '시험용 이메일', keep: (evs) => evs.filter((e) => !e.testEmail) },
  {
    rule: 5,
    label: '중복 신청',
    keep: (evs) => {
      const applies = evs.filter((e) => e.name === 'beta_apply');
      const first = applies.reduce((a, b) => (b.at < a.at ? b : a), applies[0]);
      return evs.filter((e) => e.name !== 'beta_apply' || e === first);
    },
  },
];

const APP_METRICS = [
  { key: 'web_app_click', label: '웹에서 사용하기 클릭', has: (u) => u.names.has('web_app_click') },
  { key: 'app_open', label: '앱 시작', has: (u) => u.names.has('app_open') },
  { key: 'app_week_saved', label: '내 시간표 저장', has: (u) => u.names.has('app_week_saved') },
  { key: 'app_replan_applied', label: '앱에서 재계획 적용', has: (u) => u.names.has('app_replan_applied') },
  { key: 'app_record_saved', label: '실행 기록', has: (u) => u.names.has('app_record_saved') },
  { key: 'app_open_later_day', label: '다음 날 이후 재방문', has: (u) => u.appOpenDays.size > 1 },
];

/* ---------- input ---------- */

const fail = (message) => { throw new Error(message); };

/** RFC 4180 rows: quoted fields may hold commas, quotes, and line breaks. */
export function parseCsv(text) {
  const s = text.replace(/^﻿/, '');
  const rows = [];
  let row = [];
  let field = '';
  let quoted = false;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (quoted) {
      if (c !== '"') field += c;
      else if (s[i + 1] === '"') { field += '"'; i++; } else quoted = false;
    } else if (c === '"') quoted = true;
    else if (c === ',') { row.push(field); field = ''; } else if (c === '\n' || c === '\r') {
      if (c === '\r' && s[i + 1] === '\n') i++;
      row.push(field);
      rows.push(row);
      row = [];
      field = '';
    } else field += c;
  }
  if (field !== '' || row.length) rows.push([...row, field]);
  return rows;
}

// Rows as objects keyed by the header, each with n, its row number in the sheet. Blank rows and empty trailing
// columns, which an export may add, are skipped.
function readTable(text, header, tab) {
  const [head = [], ...body] = parseCsv(text);
  const named = head.slice(0, head.findLastIndex((c) => c !== '') + 1);
  if (named.length !== header.length || named.some((c, i) => c !== header[i])) {
    fail(`${tab}: the first row is not the ${tab} header ${header.join(',')}. It starts ${JSON.stringify(head.join(',').slice(0, 100))}`);
  }
  const rows = [];
  body.forEach((cells, i) => {
    if (cells.every((c) => c === '')) return;
    const n = i + 2;
    if (cells.length < header.length || cells.slice(header.length).some((c) => c !== '')) fail(`${tab} row ${n}: expected ${header.length} columns`);
    rows.push({ n, ...Object.fromEntries(header.map((h, j) => [h, cells[j]])) });
  });
  return rows;
}

const HASHED_ID = /^[0-9a-f]{32}$/;
const ISO_MS = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/;

function parseEvents(text) {
  return readTable(text, EVENTS_HEADER, 'events').map((r) => {
    const bad = (column) => fail(`events row ${r.n}: ${column} is ${JSON.stringify(r[column])}`);
    const flag = (column) => {
      const v = r[column].toLowerCase();
      return v === 'true' || (v !== 'false' && bad(column));
    };
    const at = Date.parse(r.at);
    if (!ISO_MS.test(r.at) || Number.isNaN(at) || new Date(at).toISOString() !== r.at) bad('at');
    if (!r.name) bad('name');
    if (!HASHED_ID.test(r.browser_id)) bad('browser_id');
    return {
      name: r.name, at, browser: r.browser_id, internal: flag('is_internal'), test: flag('is_test'), webdriver: flag('webdriver'),
      testEmail: r.name === 'beta_apply' && flag('test_email'),
    };
  });
}

/** browser_id -> group_id. A browser in two groups means the tab is not what Merge.gs writes. */
function parseMerges(text) {
  const groupOf = new Map();
  for (const r of readTable(text, MERGES_HEADER, 'merges')) {
    if (!r.group_id) fail(`merges row ${r.n}: group_id is empty`);
    if (!HASHED_ID.test(r.browser_id)) fail(`merges row ${r.n}: browser_id is ${JSON.stringify(r.browser_id)}`);
    const seen = groupOf.get(r.browser_id);
    if (seen !== undefined && seen !== r.group_id) fail(`merges row ${r.n}: browser ${r.browser_id} is in groups ${seen} and ${r.group_id}`);
    groupOf.set(r.browser_id, r.group_id);
  }
  return groupOf;
}

const OFFSET_TIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{3})?)?(Z|[+-]\d{2}:\d{2})$/;

// from is inclusive. until is exclusive and one second after the second --end names.
function parsePeriod(t0, end) {
  const ms = (option, v) => {
    const t = OFFSET_TIME.test(v ?? '') ? Date.parse(v) : NaN;
    return Number.isNaN(t) ? fail(`--${option} must be an ISO time with an offset, such as 2026-12-07T23:59:59+09:00. Got ${JSON.stringify(v)}`) : t;
  };
  const from = ms('t0', t0);
  const until = Math.floor(ms('end', end) / 1000) * 1000 + 1000;
  if (from >= until) fail('--t0 must come before --end');
  return { from, until };
}

/* ---------- statistics ---------- */

// '0.10' -> [10n, 100n]
function fraction(decimalText) {
  const [whole, part = ''] = decimalText.split('.');
  return [BigInt(whole + part), 10n ** BigInt(part.length)];
}

/** P(X >= k) for X ~ Binomial(n, p0), as an exact fraction { num, den }. p0 is a decimal string. */
export function upperTail(n, k, p0 = P0) {
  const [a, b] = fraction(p0);
  let num = 0n;
  let choose = 1n; // C(n, i)
  for (let i = 0; i <= n; i++) {
    if (i >= k) num += choose * a ** BigInt(i) * (b - a) ** BigInt(n - i);
    choose = (choose * BigInt(n - i)) / BigInt(i + 1);
  }
  return { num, den: b ** BigInt(n) };
}

/** An exact fraction in plain decimal notation, rounded half up to sig significant digits. */
export function decimal({ num, den }, sig) {
  if (num === 0n) return '0';
  let e = num.toString().length - den.toString().length; // num/den is in [10^e, 10^(e+1)) after the check below
  if (e >= 0 ? num < den * 10n ** BigInt(e) : num * 10n ** BigInt(-e) < den) e--;
  let shift = sig - 1 - e;
  const [a, b] = shift >= 0 ? [num * 10n ** BigInt(shift), den] : [num, den * 10n ** BigInt(-shift)];
  let digits = a / b + ((a % b) * 2n >= b ? 1n : 0n);
  if (digits === 10n ** BigInt(sig)) {
    digits /= 10n;
    shift--;
  }
  const s = digits.toString();
  if (shift <= 0) return s + '0'.repeat(-shift);
  if (shift >= s.length) return `0.${'0'.repeat(shift - s.length)}${s}`;
  return `${s.slice(0, s.length - shift)}.${s.slice(s.length - shift)}`;
}

/** The two-sided 95% Wilson score interval for k of n, or null when n is 0. */
export function wilson(k, n, z = Z_975) {
  if (n === 0) return null;
  const p = k / n;
  const z2 = z * z;
  const d = 1 + z2 / n;
  const center = (p + z2 / (2 * n)) / d;
  const half = (z / d) * Math.sqrt((p * (1 - p)) / n + z2 / (4 * n * n));
  return { low: Math.max(0, center - half), high: Math.min(1, center + half) };
}

/* ---------- analysis ---------- */

const iso = (ms) => new Date(ms).toISOString();
const kstDate = (ms) => iso(ms + 9 * 3600e3).slice(0, 10);

/** events and merges are CSV text. t0 and end are ISO times with an offset. */
export function analyze({ events: eventsCsv, merges: mergesCsv, t0, end }) {
  const period = parsePeriod(t0, end);
  const events = parseEvents(eventsCsv);
  const groupOf = parseMerges(mergesCsv);

  let units = new Map();
  for (const e of events) {
    const key = groupOf.has(e.browser) ? `group ${groupOf.get(e.browser)}` : e.browser;
    if (!units.has(key)) units.set(key, []);
    units.get(key).push(e);
  }
  const browsers = new Set(events.map((e) => e.browser)).size;
  const exclusions = [{ step: 'merge', label: '같은 이메일 브라우저 합침', browsers_removed: browsers - units.size, records_removed: 0, browsers_left: units.size }];
  let members; // per unit, the browsers that keep a record through rule 4, so each would count as a browser alone
  for (const { rule, label, keep } of RULES) {
    if (rule === 5) members = new Map([...units].map(([key, evs]) => [key, new Set(evs.map((e) => e.browser)).size]));
    const next = new Map();
    let records = 0;
    for (const [key, evs] of units) {
      const kept = keep(evs, period);
      records += evs.length - kept.length;
      if (kept.length) next.set(key, kept);
    }
    exclusions.push({ rule, label, browsers_removed: units.size - next.size, records_removed: records, browsers_left: next.size });
    units = next;
  }

  const valid = [...units].map(([key, evs]) => ({
    names: new Set(evs.map((e) => e.name)),
    appOpenDays: new Set(evs.filter((e) => e.name === 'app_open').map((e) => kstDate(e.at))),
    browsers: members.get(key),
  }));
  const inY = valid.filter((u) => u.names.has('demo_complete'));
  const n = inY.length;
  const k = inY.filter((u) => u.names.has('beta_apply')).length;
  const tail = upperTail(n, k);
  const [alphaNum, alphaDen] = fraction(ALPHA);
  const merged = valid.filter((u) => u.browsers > 1);

  return {
    period: { from: iso(period.from), through: iso(period.until - 1) },
    input: { event_rows: events.length, browsers, merge_groups: new Set(groupOf.values()).size, merge_browsers: groupOf.size },
    exclusions,
    valid_browsers: valid.length,
    merged_units: { units: merged.length, browsers: merged.reduce((sum, u) => sum + u.browsers, 0) },
    funnel: Object.fromEntries(FUNNEL.map((name) => [name, valid.filter((u) => u.names.has(name)).length])),
    test: {
      y: n,
      z: k,
      rate: n ? k / n : null,
      p0: Number(P0),
      alpha: Number(ALPHA),
      p_value: Number(decimal(tail, 17)),
      p_value_text: decimal(tail, 6),
      wilson95: wilson(k, n),
      decision: tail.num * alphaDen < alphaNum * tail.den ? SUPPORTED : NOT_SUPPORTED,
      y_target: Y_TARGET,
      y_minimum: Y_MINIMUM,
    },
    app: {
      valid_browsers: valid.length,
      y: n,
      metrics: Object.fromEntries(APP_METRICS.map((m) => [m.key, { all: valid.filter(m.has).length, y: inY.filter(m.has).length }])),
    },
  };
}

/* ---------- report ---------- */

const kst = (isoText) => iso(Date.parse(isoText) + 9 * 3600e3).slice(0, 23).replace('T', ' ');
const pct = (x) => `${(x * 100).toFixed(1)}%`;
const share = (k, n) => (n ? `${k} / ${n} (${pct(k / n)})` : `${k} / 0`);

export function markdown(r) {
  const t = r.test;
  const sample = t.y < t.y_minimum ? `최소 ${t.y_minimum}에 못 미칩니다.` : t.y < t.y_target ? `목표 ${t.y_target}에 못 미칩니다.` : `목표 ${t.y_target}을 채웠습니다.`;
  const lines = [
    '## XyZ 검정 결과',
    '',
    `기간: ${kst(r.period.from)}부터 ${kst(r.period.through)}까지(KST). 공개 events ${r.input.event_rows}행, 브라우저 ${r.input.browsers}개. merges ${r.input.merge_groups}개 그룹, 브라우저 ${r.input.merge_browsers}개.`,
    '',
    '| 항목 | 값 |',
    '| --- | --- |',
    `| 유효 브라우저 | ${r.valid_browsers} |`,
    `| Y: 데모를 완료한 유효 브라우저 | ${t.y} |`,
    `| Z: Y 중 베타를 신청한 브라우저 | ${t.z} |`,
    `| 신청 비율 Z/Y | ${t.rate === null ? '없음 (Y = 0)' : pct(t.rate)} |`,
    `| p-value = P(X ≥ ${t.z} \\| n = ${t.y}, p = ${P0}) | ${t.p_value_text} |`,
    `| 95% Wilson 신뢰구간 | ${t.wilson95 ? `${pct(t.wilson95.low)} ~ ${pct(t.wilson95.high)}` : '없음 (Y = 0)'} |`,
    '',
    `판정: ${t.decision}`,
    '',
    `표본: Y = ${t.y}. ${sample} 단측 정확 이항검정, H0: p = ${P0}, 유의수준 ${ALPHA}.`,
    '',
    '### 퍼널 (유효 브라우저 수)',
    '',
    '| 사건 | 브라우저 |',
    '| --- | --- |',
    ...Object.entries(r.funnel).map(([name, count]) => `| ${name} | ${count} |`),
    '',
    '### 제외 기준',
    '',
    '| 단계 | 빠진 브라우저 | 빠진 기록 | 남은 브라우저 |',
    '| --- | --- | --- | --- |',
    `| events의 브라우저 | | | ${r.input.browsers} |`,
    ...r.exclusions.map((x) => `| ${x.rule ? `${x.rule}. ` : ''}${x.label} | ${x.browsers_removed} | ${x.records_removed} | ${x.browsers_left} |`),
    '',
    `같은 이메일로 합친 단위: 유효 브라우저 중 ${r.merged_units.units}개, 합쳐진 브라우저 ${r.merged_units.browsers}개.`,
    '',
    '### 부속 지표 (탐색, 검정 없음)',
    '',
    '| 지표 | 전체 유효 브라우저 중 | Y 중 |',
    '| --- | --- | --- |',
    ...APP_METRICS.map((m) => `| ${m.label} | ${share(r.app.metrics[m.key].all, r.app.valid_browsers)} | ${share(r.app.metrics[m.key].y, r.app.y)} |`),
  ];
  return lines.join('\n');
}

/* ---------- command line ---------- */

const USAGE = 'usage: node tools/analyze-xyz.mjs --events <csv file or URL> --merges <csv file or URL> --t0 <ISO time with offset> --end <ISO time with offset>';

async function load(source) {
  if (!/^https?:\/\//.test(source)) return readFile(source, 'utf8');
  const res = await fetch(source); // follows the export URL's redirect to the CSV
  if (!res.ok) fail(`${source}: HTTP ${res.status}`);
  return res.text();
}

async function main() {
  let values;
  try {
    ({ values } = parseArgs({ options: { events: { type: 'string' }, merges: { type: 'string' }, t0: { type: 'string' }, end: { type: 'string' } } }));
  } catch {
    values = {};
  }
  if (!values.events || !values.merges || !values.t0 || !values.end) {
    console.error(USAGE);
    process.exit(2);
  }
  try {
    const [events, merges] = await Promise.all([load(values.events), load(values.merges)]);
    const result = analyze({ events, merges, t0: values.t0, end: values.end });
    process.stdout.write(`${markdown(result)}\n\n\`\`\`json\n${JSON.stringify(result, null, 2)}\n\`\`\`\n`);
  } catch (err) {
    console.error(`analyze-xyz: ${err.message}`);
    process.exit(1);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href) await main();
