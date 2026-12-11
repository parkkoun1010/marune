// Iru에게 말하기 (P29): iOS u1's DeterministicIruIntentInterpreter, the rule-based reader that runs because RootView gives
// PlanningCommandView no other interpreter, over the catalog of PlanningCommandPresentationMapper.intentCatalog. Pure: it
// reads `data` and writes nothing. The Plan list takes the result as PlanningCommandCoordinator.fillList does.
//
// iruCatalog(data, now: Date, values?) → [{ source: { kind 'routine'|'project'|'task', key }, title, policy }]
//   values  this week's values of the Plan list, as context.js takes them; the caller keeps them
//   policy  { strength 'required'|'intended'|'optional', role 'focus'|'maintain',
//             target: null | { unit 'occurrences'|'minutes', desired, minimum (null for a plain desired) } }
// interpretIru(text, catalog) → { kind: 'weeklyDirection', items: [{ source, policy }], originalText }
//   | { kind: 'planningRequest' } | { kind: 'clarification', question, originalText }
//
// The interpreter never returns iOS's .proposalAdjustment. iOS's .workItem and .projectStep sources are both a 'task'.
// Web differences: a web 카테고리 has no goal and no explicit goal is stored, so no .lifeArea or .explicit item exists. The
// text is read in NFC, so a number in decomposed Hangul counts, where iOS's regex misses it.

import { buildContext, axisOf } from '../../../core/planning/context.js';
import { DAY, dateKey } from '../../../core/time.js';

// ---- the catalog

const SOURCE_KIND = { routine: 'routine', project: 'project', workItem: 'task' };
/** IruIntentCatalogItem.id, which iOS sorts by: project, routine, task sort as its project, routine, workItem do. */
const idOf = (source) => `${source.kind}:${source.key}`;
const byId = (a, b) => { const x = idOf(a.source), y = idOf(b.source); return x < y ? -1 : x > y ? 1 : 0; };

const targetOf = (t) => t && { unit: t.unit === 'duration' ? 'minutes' : 'occurrences', desired: t.desired, minimum: t.minimum ?? null };

export function iruCatalog(data, now, values = {}) {
  // The Plan screen's context: the rest of this week from the start of today (PlanningWeek.horizon).
  const ctx = buildContext({ data, now, horizon: { start: axisOf(now).ofKey(dateKey(now)), end: 7 * DAY }, values });
  const items = new Map();
  const put = (item) => items.set(idOf(item.source), item);
  // Every project the week reads can be named before it has a goal; a commitment's own policy replaces this one.
  for (const key of ctx.levels.projects.keys()) {
    const p = ctx.projects.get(key);
    put({ source: { kind: 'project', key }, title: p.title,
      policy: { strength: 'intended', role: p.status === 'focus' ? 'focus' : 'maintain', target: null } });
  }
  for (const c of ctx.commitments.values()) {
    put({ source: { kind: SOURCE_KIND[c.kind], key: c.ref }, title: c.title,
      policy: { strength: c.strength, role: c.role, target: targetOf(c.target) } });
  }
  return [...items.values()].sort(byId);
}

// ---- the interpreter

const ASK = {
  empty: '이번 주에 어떤 목표를 조정할지 알려 주세요.',
  which: '어떤 프로젝트나 루틴인지 하나만 골라 주세요.',
  same: '같은 이름의 항목이 여러 개예요. 어느 항목인지 하나만 골라 주세요.',
  amount: '이번 주에는 어느 정도를 원하세요?',
  desired: '최소량과 함께 목표량도 알려 주세요.',
  vague: '목표를 조금 더 구체적으로 알려 주세요.',
};

const REQUIRED = ['반드시', '무조건', '꼭 지켜'];
const OPTIONAL = ['여유', '남으면', '시간 되면'];
const FOCUS = ['집중', '제일 많이', '우선'];
const VAGUE = ['몇 번', '어느 정도', '좀 '];
/** Korean quantity words, read only right before a unit: a general number reader would guess. */
const NUMBER_WORDS = [['하나', 1], ['둘', 2], ['셋', 3], ['넷', 4], ['다섯', 5], ['여섯', 6], ['일곱', 7], ['여덟', 8], ['아홉', 9],
  ['열', 10], ['한', 1], ['두', 2], ['세', 3], ['네', 4]];

// Unicode White_Space, which both Swift's whitespacesAndNewlines and ICU's \s are. JS's \s adds U+FEFF and drops U+0085.
const SPACE = '[\\t-\\r \\u0085\\u00a0\\u1680\\u2000-\\u200a\\u2028\\u2029\\u202f\\u205f\\u3000]';
const TRIM = new RegExp(`^${SPACE}+|${SPACE}+$`, 'g');
const COUNT = new RegExp(`([0-9]+)${SPACE}*(?:회|번)`, 'g');
const COUNT_MINIMUM = new RegExp(`최소${SPACE}*([0-9]+)${SPACE}*(?:회|번)`, 'g');
const HOURS = new RegExp(`([0-9]+)${SPACE}*시간`, 'g');
const HOURS_MINIMUM = new RegExp(`최소${SPACE}*([0-9]+)${SPACE}*시간`, 'g');
const INT_MAX = 2n ** 63n - 1n;

/** localizedCaseInsensitiveContains: case and Unicode form aside, and an empty part is in nothing. */
const fold = (s) => s.normalize('NFC').toLowerCase();
const has = (text, part) => part !== '' && fold(text).includes(fold(part));
const hasAny = (text, words) => words.some((w) => has(text, w));

/** The numbers a pattern captures. Swift's Int() is nil past Int64, so such a number is none. */
const numbers = (text, pattern) => [...text.matchAll(pattern)].filter((m) => BigInt(m[1]) <= INT_MAX).map((m) => Number(m[1]));

function numericUnits(text) {
  let out = text;
  for (const [word, n] of NUMBER_WORDS) {
    for (const unit of ['회', '번', '시간']) out = out.replaceAll(`${word} ${unit}`, `${n} ${unit}`).replaceAll(`${word}${unit}`, `${n}${unit}`);
  }
  return out;
}

/** The part of the text about one title: its sentence, from its comma piece up to a piece naming another title. */
function clause(text, title, titles) {
  const sentence = text.split(/[\n.。]/).find((s) => has(s, title));
  if (sentence == null) return text;
  const pieces = sentence.split(',');
  const start = pieces.findIndex((p) => has(p, title));
  if (start < 0) return sentence;
  const own = title.normalize('NFC');
  const end = pieces.findIndex((p, i) => i > start && titles.some((t) => t !== own && has(p, t)));
  return pieces.slice(start, end < 0 ? undefined : end).join(',');
}

/** makeTarget: the largest amount, or with 최소 a band up to the largest other amount, else up to the item's own. */
function targetFrom(values, minimum, unit, current) {
  const amount = (n) => (unit === 'minutes' ? n * 60 : n);
  if (minimum == null) return { unit, desired: amount(Math.max(...values)), minimum: null };
  const others = values.filter((v) => v !== minimum);
  // integerValue takes the item's number whatever its unit, so 3 occurrences make 3 hours in a text of hours.
  const own = current == null ? null : current.unit === 'occurrences' ? current.desired
    : current.desired % 60 === 0 ? current.desired / 60 : null;
  const desired = others.length ? Math.max(...others) : own;
  if (desired == null) return { question: ASK.desired };
  // AllocationTargetBand throws on a desired amount below its minimum, which the interpreter asks about generically.
  if (desired < minimum) return { question: ASK.vague };
  return { unit, desired: amount(desired), minimum: amount(minimum) };
}

/** The policy one clause gives an item, or { question }. Only words set strength and role, never the item's own. */
function policyOf(text, current) {
  const strength = hasAny(text, REQUIRED) ? 'required' : hasAny(text, OPTIONAL) ? 'optional' : 'intended';
  const role = hasAny(text, FOCUS) ? 'focus' : 'maintain';
  const numeric = numericUnits(text);
  const counts = numbers(numeric, COUNT);
  const hours = numbers(numeric, HOURS);
  let target = current.target;
  if (counts.length) target = targetFrom(counts, numbers(numeric, COUNT_MINIMUM)[0], 'occurrences', current.target);
  else if (hours.length) target = targetFrom(hours, numbers(numeric, HOURS_MINIMUM)[0], 'minutes', current.target);
  else if (hasAny(text, VAGUE)) return { question: ASK.amount };
  return target?.question ? target : { strength, role, target };
}

export function interpretIru(text, catalog) {
  const ask = (question) => ({ kind: 'clarification', question, originalText: text });
  const trimmed = text.replace(TRIM, '');
  if (!trimmed) return ask(ASK.empty);
  const t = trimmed.normalize('NFC');
  if (t === '계획' || t.includes('계획 맞춰') || t.includes('계획해')) return { kind: 'planningRequest' };
  const matched = catalog.filter((item) => has(t, item.title)).sort(byId);
  if (!matched.length) return ask(ASK.which);
  const titles = matched.map((item) => item.title.normalize('NFC'));
  if (new Set(titles).size < titles.length) return ask(ASK.same);
  const items = [];
  // Items go in id order, so the first item that asks decides the question.
  for (const item of matched) {
    const policy = policyOf(clause(t, item.title, titles), item.policy);
    if (policy.question) return ask(policy.question);
    items.push({ source: item.source, policy });
  }
  return { kind: 'weeklyDirection', items, originalText: trimmed };
}
