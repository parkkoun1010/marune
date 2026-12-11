// The stored model of the web app: what each collection holds, the example and empty data, and the checks a backup
// must pass before it replaces anything. web/app/CONTRACT.md is the readable copy of this schema for other screens.
//
// Times: a block's `start` and `end` are minutes from its day's 00:00 on the app's 15-minute grid, `days` are 0..6
// from Monday, an absolute time is a local stamp 'YYYY-MM-DDTHH:MM', a date is 'YYYY-MM-DD' (core/time.js).
//
// categories  { key, name, color '#RRGGBB'|null, icon? (category symbol), parent key|null, sub? true, archived, order,
//               createdAt }; `sub` marks a 세부 카테고리 with no 카테고리 (parent null), as iOS allows (C18)
// routines    { key, title, notes, category, project key|null, level 'focus'|'maintain'|'rest' (집중·유지·쉼),
//               strength? 'required' (반드시, with 집중)|'optional' (여유, with 유지)|null,
//               minutes (한 회 시간, the length new slots start from)|null, weeklyTarget 0..7, minimumCount|null,
//               availability, archived, order, createdAt }
// projects    { key, title, notes, category, status 'focus'|'maintain'|'hold'|'done' (집중·유지·보류·완료),
//               level? 'required' (반드시, with 집중)|'optional' (여유, with 유지)|null, due 'YYYY-MM-DD'|null,
//               availability, archived, order, createdAt }   Planning reads `status` alone.
// tasks       { id, title, notes, project key|null, category key|null (only without a project),
//               status 'todo'|'doing'|'hold'|'done' (시작 전·진행 중·보류·완료), critical, estimate minutes|null,
//               due 'YYYY-MM-DD' (end of that day)|'YYYY-MM-DDTHH:MM'|null, doneAt ISO|null, order, createdAt }
// life        보호 일정 { id, title ('수면' is sleep), days, start, end (may pass 1440: it goes on into the next day),
//               need minutes|null (유동: that much of [start, end) is kept), from|null, to|null (dates in force),
//               travelBefore, travelAfter, category|null, project|null }
// slots       the usual week (보통 주), as web/demo/preset.js holds it, each with an id:
//               { id, item, days, start, end, shortenable, travelBefore?, travelAfter? } | { id, free: true, days, start, end, rest }
//               | { id, buffer: true, days, start, end }   `item` is a routine's or project's key or a task's id.
//               Each may hold from?, to? (dates in force, core/usual.js); absent is no bound, so old rows stay in force.
// events      일정 { id, title, start stamp, end stamp, category|null, project|null, location, notes }
// memos       메모 { id, title, start date, end date, category|null }
// records     실행 기록, one per block or 일정: { id 'rec:<kind>:<ref id>', ref { kind 'block'|'event', id }, date,
//               status 'done'|'partial'|'missed' (완료·일부·못 함), minutes (일부's, or 완료's when entered)|null, task id|null,
//               title, category|null, item|null, start stamp, end stamp, at ISO }
// weeks       { week (its Monday), usual { slots } (the 보통 주 in force that week, days cut, without from/to), plans, stampedAt,
//               values? (this week's Plan list: { routines { key: { level?, count?, minimum? } }, projects { key: { level? } },
//               tasks { id: { level?, remaining?, setAt? } } }; a document without it reads as {}) }
//             plan: { id, item, day, start, end, source 'usual'|'deadline'|'balance'|'user', slot|null, task|null,
//                     state 'planned'|'pushed'|'removed'|'cancelled', by (the 일정 that pushed it)|null, pinned }
// changelog   변경 기록 { id, seq, at ISO, kind, summary }
// history     되돌리기 { id, at ISO, label, before, after }: the inverse of one change (app/store.js)
// settings    one object: { onboarded, alerts { event, plan, memo }, todayStyle, homeHintDismissed }

import { DAY, mondayOf, stamp } from './time.js';

export const SCHEMA = 1;
export const MAX_BACKUP_BYTES = 20 * 1024 * 1024;

/** The editor's first colors, in their order (MaruneCategoryPalette). */
export const PALETTE = ['#1B76E7', '#C74007', '#067D4D', '#AD51A7', '#194F5D', '#9B852B', '#581E83', '#6B1D2A'];

export const ROUTINE_LEVELS = { focus: '집중', maintain: '유지', rest: '쉼' };
export const PROJECT_STATUSES = { focus: '집중', maintain: '유지', hold: '보류', done: '완료' };
/** A project's 분류 as iOS's ProjectLevel shows it, in its order: a status, or 반드시 and 여유 stored by `level`. */
export const PROJECT_LEVELS = { required: '반드시', focus: '집중', maintain: '유지', optional: '여유', hold: '보류', done: '완료' };
export const TASK_STATUSES = { todo: '시작 전', doing: '진행 중', hold: '보류', done: '완료' };
export const RECORD_STATUSES = { done: '완료', partial: '일부', missed: '못 함' };

export const COLLECTIONS = ['categories', 'routines', 'projects', 'tasks', 'life', 'slots', 'events', 'memos',
  'records', 'weeks', 'changelog'];
const NAMES = { categories: '카테고리', routines: '루틴', projects: '프로젝트', tasks: '할 일', life: '보호 일정', slots: '평소 시간표 칸',
  events: '일정', memos: '메모', records: '실행 기록', weeks: '주', changelog: '변경 기록' };
/** The field each collection is keyed by. */
export const ID_FIELD = { categories: 'key', routines: 'key', projects: 'key', weeks: 'week' };
export const idOf = (collection, obj) => obj[ID_FIELD[collection] ?? 'id'];

export const DEFAULT_SETTINGS = {
  onboarded: false,
  alerts: { event: null, plan: null, memo: null },
  todayStyle: 'timeline',
  homeHintDismissed: false,
};

export function newId(prefix) {
  return `${prefix}${Date.now().toString(36)}${Math.random().toString(36).slice(2, 7)}`;
}

/** Every collection empty. */
export function emptyData() {
  return Object.fromEntries(COLLECTIONS.map((c) => [c, []]));
}

export const recordId = (ref) => `rec:${ref.kind}:${ref.id}`;

export function slotKind(slot) {
  return slot.item != null ? 'item' : slot.free ? 'free' : 'buffer';
}

/** The routine, project, or task a slot's `item` names, with its kind; null when none has it. */
export function itemOf(data, key) {
  const r = data.routines.find((x) => x.key === key);
  if (r) return { kind: 'routine', item: r };
  const p = data.projects.find((x) => x.key === key);
  if (p) return { kind: 'project', item: p };
  const t = data.tasks.find((x) => x.id === key);
  return t ? { kind: 'task', item: t } : null;
}

/** Whether a category is a 세부 카테고리: one under a 카테고리, or one marked `sub` that has none. */
export const isSubCategory = (c) => c.parent != null || c.sub === true;

/** The top category of a category key (itself, or its parent for a 세부 카테고리; none for one without a parent). */
export function topCategory(data, key) {
  const c = data.categories.find((x) => x.key === key);
  return c?.parent ?? (c?.sub ? null : c?.key) ?? null;
}

/**
 * The example week as stored data: web/demo/preset.js (a made-up student's 보통 주 and this week's deadlines), its
 * deadlines dated in the week of `monday`.
 */
export function fromPreset(preset, monday, at = new Date().toISOString()) {
  const data = emptyData();
  data.categories = preset.CATEGORIES.map((c, order) => ({
    key: c.key, name: c.name, color: c.color, parent: null, archived: false, order, createdAt: at,
  }));
  preset.ITEMS.forEach((it, order) => {
    const own = preset.SLOTS.filter((s) => s.item === it.key);
    const base = { key: it.key, title: it.title, notes: '', category: it.category, availability: it.availability, archived: false, order, createdAt: at };
    if (it.target === 'routine') {
      data.routines.push({
        ...base, project: null, level: 'maintain', minutes: own.length ? own[0].end - own[0].start : null,
        weeklyTarget: new Set(own.flatMap((s) => s.days)).size, minimumCount: null,
      });
    } else {
      data.projects.push({ ...base, status: 'maintain', due: null });
    }
  });
  data.slots = preset.SLOTS.map((s, i) => {
    const id = `s${i + 1}`;
    if (s.item != null) return { id, item: s.item, days: [...s.days], start: s.start, end: s.end, shortenable: !!s.shortenable };
    if (s.free) return { id, free: true, days: [...s.days], start: s.start, end: s.end, rest: s.rest ?? 0 };
    return { id, buffer: true, days: [...s.days], start: s.start, end: s.end };
  });
  data.life = preset.LIFE.map((f, i) => ({
    id: `l${i + 1}`, title: f.title, days: [...f.days], start: f.start, end: f.end, need: null, from: null, to: null,
    travelBefore: 0, travelAfter: 0, category: null, project: null,
  }));
  data.tasks = preset.TASKS.map((t, order) => ({
    id: t.id, title: t.title, notes: '', project: t.pool, category: null, status: 'todo', critical: false,
    estimate: t.estimate, due: stamp(monday, t.due), doneAt: null, order, createdAt: at,
  }));
  return data;
}

/** The week the example's deadlines fall in: this week, or next week on a Sunday, when this one is ending. */
export function exampleWeek(date) {
  const monday = mondayOf(date);
  if (date.getDay() !== 0) return monday;
  const next = new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1);
  return mondayOf(next);
}

// ---- the boundary: a backup file

const KEY_RE = /^[A-Za-z0-9_.:-]{1,80}$/;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const STAMP_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/;
const COLOR_RE = /^#[0-9A-Fa-f]{6}$/;

class Invalid extends Error {}

function check(ok, what) {
  if (!ok) throw new Invalid(what);
}

const isKey = (v) => typeof v === 'string' && KEY_RE.test(v);
const isText = (v, max = 500) => typeof v === 'string' && v.length <= max;
const isMinute = (v, max = DAY) => Number.isInteger(v) && v >= 0 && v <= max;
const isBool = (v) => typeof v === 'boolean';
const isDays = (v) => Array.isArray(v) && v.length > 0 && v.every((d) => Number.isInteger(d) && d >= 0 && d <= 6);
const isRef = (v) => v === null || isKey(v);
const isAvailability = (v) => v && (v.kind === 'usualSlots' || v.kind === 'anytime'
  || (v.kind === 'windows' && v.byDay && typeof v.byDay === 'object'
    && Object.entries(v.byDay).every(([d, spans]) => /^[0-6]$/.test(d) && Array.isArray(spans)
      && spans.every((s) => Array.isArray(s) && s.length === 2 && isMinute(s[0]) && isMinute(s[1]) && s[0] < s[1]))));
const isDue = (v) => v === null || (typeof v === 'string' && (DATE_RE.test(v) || STAMP_RE.test(v)));
const isSpan = (o, max = DAY) => isMinute(o.start, DAY) && isMinute(o.end, max) && o.start < o.end;

const RULES = {
  categories: (c) => isKey(c.key) && isText(c.name, 40) && (c.color === null || COLOR_RE.test(c.color)) && isRef(c.parent)
    && (c.sub === undefined || c.sub === true) && (c.icon == null || (typeof c.icon === 'string' && /^[a-z0-9.]{1,80}$/.test(c.icon)))
    && isBool(c.archived) && Number.isFinite(c.order),
  routines: (r) => isKey(r.key) && isText(r.title, 100) && isText(r.notes, 2000) && isRef(r.category) && isRef(r.project)
    && r.level in ROUTINE_LEVELS && (r.strength == null || r.strength === 'required' || r.strength === 'optional')
    && (r.minutes === null || isMinute(r.minutes)) && Number.isInteger(r.weeklyTarget)
    && r.weeklyTarget >= 0 && r.weeklyTarget <= 7 && (r.minimumCount === null || Number.isInteger(r.minimumCount))
    && isAvailability(r.availability) && isBool(r.archived) && Number.isFinite(r.order),
  projects: (p) => isKey(p.key) && isText(p.title, 100) && isText(p.notes, 2000) && isRef(p.category)
    && p.status in PROJECT_STATUSES && (p.level == null || p.level === 'required' || p.level === 'optional')
    && (p.due === null || DATE_RE.test(p.due)) && isAvailability(p.availability)
    && isBool(p.archived) && Number.isFinite(p.order),
  tasks: (t) => isKey(t.id) && isText(t.title, 100) && isText(t.notes, 2000) && isRef(t.project) && isRef(t.category)
    && t.status in TASK_STATUSES && isBool(t.critical) && (t.estimate === null || isMinute(t.estimate, 100 * 60))
    && isDue(t.due) && Number.isFinite(t.order),
  life: (f) => isKey(f.id) && isText(f.title, 40) && isDays(f.days) && isSpan(f, 2 * DAY) && f.end - f.start <= DAY
    && (f.need === null || isMinute(f.need)) && (f.from === null || DATE_RE.test(f.from)) && (f.to === null || DATE_RE.test(f.to))
    && isMinute(f.travelBefore) && isMinute(f.travelAfter) && isRef(f.category) && isRef(f.project),
  slots: (s) => isKey(s.id) && isDays(s.days) && isSpan(s)
    && (s.from == null || DATE_RE.test(s.from)) && (s.to == null || DATE_RE.test(s.to))
    && (s.travelBefore == null || isMinute(s.travelBefore)) && (s.travelAfter == null || isMinute(s.travelAfter)) && (
    (s.item != null && isKey(s.item) && isBool(s.shortenable))
    || (s.free === true && isMinute(s.rest) && s.rest <= s.end - s.start)
    || s.buffer === true),
  events: (e) => isKey(e.id) && isText(e.title, 100) && STAMP_RE.test(e.start) && STAMP_RE.test(e.end) && e.start < e.end
    && isRef(e.category) && isRef(e.project) && isText(e.location, 200) && isText(e.notes, 2000),
  memos: (m) => isKey(m.id) && isText(m.title, 100) && DATE_RE.test(m.start) && DATE_RE.test(m.end) && m.start <= m.end
    && isRef(m.category),
  records: (r) => isText(r.id, 200) && r.ref && (r.ref.kind === 'block' || r.ref.kind === 'event') && isText(r.ref.id, 160)
    && r.id === recordId(r.ref) && DATE_RE.test(r.date) && r.status in RECORD_STATUSES
    && (r.minutes === null || isMinute(r.minutes)) && isRef(r.task) && isText(r.title, 100) && isRef(r.category)
    && isRef(r.item) && STAMP_RE.test(r.start) && STAMP_RE.test(r.end),
  weeks: (w) => DATE_RE.test(w.week) && w.usual && Array.isArray(w.usual.slots) && w.usual.slots.every((s) => RULES.slots(s))
    && Array.isArray(w.plans) && w.plans.every((p) => isText(p.id, 160) && isKey(p.item) && Number.isInteger(p.day)
      && p.day >= 0 && p.day <= 6 && isSpan(p) && ['usual', 'deadline', 'balance', 'user'].includes(p.source)
      && ['planned', 'pushed', 'removed', 'cancelled'].includes(p.state) && isRef(p.by ?? null) && isRef(p.slot ?? null)),
  changelog: (c) => isKey(c.id) && Number.isInteger(c.seq) && typeof c.at === 'string' && isKey(c.kind) && isText(c.summary, 500),
};

/** The collections of `doc` at the current schema. Older schemas are brought forward here, one version at a time. */
export function migrate(doc) {
  check(Number.isInteger(doc.schema) && doc.schema >= 1, '백업 버전 정보가 올바르지 않아요.');
  check(doc.schema <= SCHEMA, '이 앱 버전에서 지원하지 않는 백업이에요.');
  return doc;
}

/**
 * 데이터 상태 (iOS's integrity report): a record that breaks its rule or repeats an id needs recovery; a repeated
 * 변경 기록 number only needs a look, since two tabs can number one entry alike. { level, kinds, issues }.
 */
export function diagnose(data) {
  const issues = [];
  for (const c of COLLECTIONS) {
    const ids = new Set();
    for (const doc of data[c] ?? []) {
      let ok = false;
      try { ok = Boolean(doc) && typeof doc === 'object' && RULES[c](doc) && !ids.has(idOf(c, doc)); } catch (_) { ok = false; }
      if (!ok) issues.push({ severity: 'blocking', collection: c });
      else ids.add(idOf(c, doc));
    }
  }
  const seqs = (data.changelog ?? []).map((e) => e?.seq);
  if (new Set(seqs).size < seqs.length) issues.push({ severity: 'warning', collection: 'changelog' });
  const level = issues.some((i) => i.severity === 'blocking') ? 'blocking' : issues.length ? 'warning' : 'healthy';
  return { level, kinds: COLLECTIONS.length, issues };
}

/** A backup of everything but the settings, which stay with the browser. */
export function makeBackup(data, at = new Date().toISOString()) {
  return { app: 'marune-web', schema: SCHEMA, exportedAt: at, data: Object.fromEntries(COLLECTIONS.map((c) => [c, data[c]])) };
}

/**
 * Reads a backup file's text. { ok: true, data } holds every collection, checked field by field; { ok: false, error }
 * says what is wrong, and nothing should be replaced. A reference to an item the file lacks is kept and reads as none.
 */
export function parseBackup(text) {
  try {
    let doc;
    try { doc = JSON.parse(text); } catch (_) { throw new Invalid('백업 파일 형식이 올바르지 않아요.'); }
    check(doc && typeof doc === 'object' && doc.app === 'marune-web', '마룬 웹에서 내보낸 백업 파일을 선택해 주세요.');
    doc = migrate(doc);
    check(doc.data && typeof doc.data === 'object', '백업에 저장된 데이터가 없어요.');
    const data = {};
    for (const c of COLLECTIONS) {
      const list = doc.data[c] ?? [];
      check(Array.isArray(list), `${NAMES[c]} 목록의 형식이 올바르지 않아요.`);
      list.forEach((obj, i) => check(obj && typeof obj === 'object' && RULES[c](obj), `${NAMES[c]} 목록의 ${i + 1}번째 항목을 읽을 수 없어요.`));
      const ids = list.map((o) => idOf(c, o));
      check(new Set(ids).size === ids.length, `${NAMES[c]} 목록에 중복 항목이 있어요.`);
      data[c] = list;
    }
    return { ok: true, data };
  } catch (err) {
    if (err instanceof Invalid) return { ok: false, error: err.message };
    throw err;
  }
}
