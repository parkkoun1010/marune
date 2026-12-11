// The one place the app's data lives: IndexedDB in this browser, read whole at open and kept in memory. Screens read
// `store.data` and write patches (core/patch.js); a write is one IndexedDB transaction, so it lands whole or not at
// all. Other open tabs of the app reload when one tab writes. web/app/CONTRACT.md describes the API.

import { COLLECTIONS, DEFAULT_SETTINGS, ID_FIELD, SCHEMA, diagnose, emptyData, idOf, makeBackup, migrate, newId, parseBackup } from '../core/model.js';
import { applyPatch, undoEntry, undoProblem } from '../core/patch.js';

const GUEST_DB = 'marune';
const DB_VERSION = 1;
const HISTORY_LIMIT = 50;
const DATA_STORES = [...COLLECTIONS, 'history'];
const STORES = [...DATA_STORES, 'meta'];
const RESET_BACKUP = 'resetBackup';
const ACCOUNT_SYNC = 'accountSync';
// 백업 as iOS: a restore is prepared and applied at the next open, the data before it is kept, and the result is told.
const PENDING_RESTORE = 'pendingRestore';
const PRE_RESTORE = 'preRestore';
const RESTORE_NOTICE = 'restoreNotice';
const APP_BACKUP = 'appBackup';
const RECOVERY_CAPTURE = 'recoveryCapture';
const BLOCKED = '지금은 데이터를 바꿀 수 없어요.';

let db = null;
let dbName = GUEST_DB;
let channel = null;
let data = emptyData();
let settings = structuredClone(DEFAULT_SETTINGS);
let history = []; // undo entries, oldest first
let hasResetBackup = false;
let restorePending = false;
let restoreNotice = null;
let safeMode = false; // for this session, once a diagnosis finds data that needs recovery (iOS's 안전 모드)
const listeners = new Set();

const blocked = () => restorePending || safeMode;
// A refused change rejects, and the app says why once the caller has shown its own message.
function refuse(value = null) {
  setTimeout(() => dispatchEvent(new CustomEvent('marune-blocked', { detail: BLOCKED })), 0);
  return value ?? Promise.reject(new Error(BLOCKED));
}
const recoveryError = () => Object.assign(new Error('stored data needs recovery'), { recovery: true });

const request = (r) => new Promise((resolve, reject) => {
  r.onsuccess = () => resolve(r.result);
  r.onerror = () => reject(r.error);
});
const finished = (tx) => new Promise((resolve, reject) => {
  tx.oncomplete = () => resolve();
  tx.onerror = () => reject(tx.error);
  tx.onabort = () => reject(tx.error ?? new Error('aborted'));
});

function openDb(name) {
  return new Promise((resolve, reject) => {
    const r = indexedDB.open(name, DB_VERSION);
    // Version 1 makes every store. A later version adds or reshapes stores here, step by step from oldVersion.
    r.onupgradeneeded = () => {
      const d = r.result;
      for (const c of COLLECTIONS) if (!d.objectStoreNames.contains(c)) d.createObjectStore(c, { keyPath: ID_FIELD[c] ?? 'id' });
      if (!d.objectStoreNames.contains('history')) d.createObjectStore('history', { keyPath: 'id' });
      if (!d.objectStoreNames.contains('meta')) d.createObjectStore('meta', { keyPath: 'key' });
    };
    r.onsuccess = () => resolve(r.result);
    r.onerror = () => reject(r.error);
    r.onblocked = () => reject(new Error('blocked'));
  });
}

// Collections keep a stable order across reloads: by `order` where they have one, then when made, then id.
function sorted(c, list) {
  return list.sort((a, b) => (a.order ?? 0) - (b.order ?? 0) || String(a.createdAt ?? '').localeCompare(String(b.createdAt ?? ''))
    || String(idOf(c, a)).localeCompare(String(idOf(c, b))));
}

async function load() {
  const tx = db.transaction(STORES);
  const meta = tx.objectStore('meta');
  const [lists, entries, storedSchema, storedSettings, recoveryKey, pendingKey, notice] = await Promise.all([
    Promise.all(COLLECTIONS.map((c) => request(tx.objectStore(c).getAll()))),
    request(tx.objectStore('history').getAll()),
    request(meta.get('schema')),
    request(meta.get('settings')),
    request(meta.getKey(RESET_BACKUP)),
    request(meta.getKey(PENDING_RESTORE)),
    request(meta.get(RESTORE_NOTICE)),
  ]);
  let next = emptyData();
  COLLECTIONS.forEach((c, i) => { next[c] = sorted(c, lists[i]); });
  const schema = storedSchema?.value ?? SCHEMA;
  // Data from a newer app, or one that does not come through its migration whole, is left untouched (iOS S49).
  if (!Number.isInteger(schema) || schema > SCHEMA) throw recoveryError();
  if (schema < SCHEMA) {
    try { next = migrate({ schema, data: next }).data; } catch (_) { throw recoveryError(); }
    if (diagnose(next).level === 'blocking') throw recoveryError();
    await replaceAll(next, storedSettings?.value ?? {});
  }
  data = next;
  history = entries.sort((a, b) => a.at.localeCompare(b.at));
  settings = { ...structuredClone(DEFAULT_SETTINGS), ...storedSettings?.value };
  hasResetBackup = recoveryKey !== undefined;
  restorePending = pendingKey !== undefined;
  restoreNotice = notice?.value ?? null;
}

/**
 * Applies a prepared restore while the app opens, in one transaction: the data before it is kept, the backup replaces
 * everything, and 최근 복원 records how it went. A backup that no longer reads leaves the data as it was.
 */
async function applyPendingRestore() {
  // Most opens have nothing prepared; only then is everything read a second time.
  if (await request(db.transaction('meta').objectStore('meta').getKey(PENDING_RESTORE)) === undefined) return;
  const tx = db.transaction(STORES, 'readwrite');
  const completion = finished(tx);
  const meta = tx.objectStore('meta');
  const pending = meta.get(PENDING_RESTORE);
  const storedSettings = meta.get('settings');
  const reads = COLLECTIONS.map((name) => tx.objectStore(name).getAll());
  reads.at(-1).onsuccess = () => {
    if (!pending.result) return;
    meta.delete(PENDING_RESTORE);
    const parsed = parseBackup(pending.result.value);
    if (!parsed.ok) {
      meta.put({ key: RESTORE_NOTICE, value: { ok: false } });
      return;
    }
    const before = Object.fromEntries(COLLECTIONS.map((name, i) => [name, sorted(name, reads[i].result)]));
    meta.put({ key: PRE_RESTORE, value: { text: JSON.stringify(makeBackup(before)), at: new Date().toISOString() } });
    const next = parsed.data;
    const count = COLLECTIONS.reduce((n, c) => n + next[c].length, 0);
    next.changelog = next.changelog.concat([{ id: newId('c'), seq: nextSeq(next.changelog), at: new Date().toISOString(), kind: 'restore', summary: `기록 ${count}개 복원` }]);
    writeReplacement(tx, next, { ...structuredClone(DEFAULT_SETTINGS), ...storedSettings.result?.value, onboarded: true });
    if (dbName !== GUEST_DB) markAccountChange(tx);
    let made = null;
    try { made = JSON.parse(pending.result.value).exportedAt ?? null; } catch (_) { made = null; }
    meta.put({ key: RESTORE_NOTICE, value: { ok: true, made, count, healthy: diagnose(next).level === 'healthy' } });
  };
  await completion;
}

function notify(collections, remote = false) {
  for (const fn of listeners) fn({ collections });
  if (!remote) channel?.postMessage({ collections });
}

// Writes run one at a time, each on the data the one before it left, so a quick second tap cannot undo the first.
let queue = Promise.resolve();
function serial(fn) {
  const run = queue.then(fn);
  queue = run.catch(() => {});
  return run;
}

function writeReplacement(tx, next, nextSettings) {
  for (const s of DATA_STORES) tx.objectStore(s).clear();
  for (const c of COLLECTIONS) for (const d of next[c]) tx.objectStore(c).put(d);
  tx.objectStore('meta').put({ key: 'schema', value: SCHEMA });
  tx.objectStore('meta').put({ key: 'settings', value: nextSettings });
}

function updateAccountSync(meta, update, originalRevision = settings.accountRevision ?? null) {
  const read = meta.get(ACCOUNT_SYNC);
  read.onsuccess = () => {
    const current = read.result?.value ?? { revision: originalRevision, pending: null, attempted: null };
    meta.put({ key: ACCOUNT_SYNC, value: update(current) });
  };
}

function markAccountChange(tx) {
  if (dbName === GUEST_DB) return;
  const pending = crypto.randomUUID();
  updateAccountSync(tx.objectStore('meta'), (state) => ({ ...state, pending }));
}

async function replaceAll(next, nextSettings, emptyOnly = false, accountRevision) {
  const tx = db.transaction(STORES, 'readwrite');
  const completion = finished(tx);
  const replace = () => {
    writeReplacement(tx, next, nextSettings);
    if (dbName === GUEST_DB) return;
    if (accountRevision == null) markAccountChange(tx); // File restore and guest import have no new cloud revision.
    else updateAccountSync(tx.objectStore('meta'), () => ({ revision: accountRevision, pending: null, attempted: null }));
  };
  let alreadyStarted = false;
  if (emptyOnly) {
    const meta = tx.objectStore('meta');
    const recovery = meta.getKey(RESET_BACKUP);
    const check = meta.get('settings');
    check.onsuccess = () => {
      alreadyStarted = check.result?.value?.onboarded === true || recovery.result !== undefined;
      if (!alreadyStarted) replace();
    };
  } else replace();
  await completion;
  return !alreadyStarted;
}

export const store = {
  /** Opens the database and reads everything. Call once before anything else; it throws when IndexedDB is unavailable. */
  async open(scope = null) {
    dbName = scope ? `${GUEST_DB}:account:${scope}` : GUEST_DB;
    db = await openDb(dbName);
    try {
      await applyPendingRestore();
    } catch (err) {
      // The data stays as it was; the restore is dropped so the next open does not fail the same way.
      console.error(err);
      const tx = db.transaction('meta', 'readwrite');
      tx.objectStore('meta').delete(PENDING_RESTORE);
      tx.objectStore('meta').put({ key: RESTORE_NOTICE, value: { ok: false } });
      await finished(tx);
    }
    await load();
    if (typeof BroadcastChannel === 'function') {
      channel = new BroadcastChannel(`${dbName}-store`);
      channel.addEventListener('message', (event) => {
        serial(async () => {
          await load();
          notify(event.data.collections, true);
        });
      });
    }
  },

  get scope() { return dbName === GUEST_DB ? null : dbName; },

  /** Every collection as arrays. Read-only: never change what it holds; write a patch instead. */
  get data() { return data; },

  /** The settings object. Read-only; change it with setSettings. */
  get settings() { return settings; },

  /** One doc of a collection by its id (key for categories, routines, projects; week for weeks). */
  find(collection, id) {
    return data[collection].find((d) => idOf(collection, d) === id);
  },

  /**
   * Writes `patch` in one transaction. `undo: '일정 추가'` keeps an undo entry under that label; `log: { kind,
   * summary }` adds one 변경 기록 entry in the same transaction; `settings: { … }` saves settings with it. Returns the
   * undo id when one is kept.
   * With `expectedData`, skip the write if the calendar changed since the proposal was calculated.
   */
  write(patch, { expectedData, ...options } = {}) {
    return serial(() => blocked() ? refuse() : expectedData && expectedData !== data ? undefined : writeNow(patch, { ...options, expectedData }));
  },

  /** Save first-run data and its completion flag together, so a retry cannot duplicate setup. */
  completeSetup(patch, log) {
    return serial(() => blocked() ? refuse() : settings.onboarded ? undefined : writeNow(patch, { log, onboarded: true }));
  },

  /** The latest change 되돌리기 can take back, including its id for actions tied to one particular write. */
  lastUndo() {
    const entry = history.at(-1);
    return entry ? { id: entry.id, label: entry.label, at: entry.at, problem: undoProblem(data, entry) } : null;
  },

  /** Takes back the latest undoable change. Resolves { ok: true, label } or { ok: false, reason }. */
  undo(expectedId = null) {
    return serial(() => blocked() ? refuse(Promise.resolve({ ok: false, reason: BLOCKED })) : undoNow(expectedId));
  },

  setSettings(partial) {
    return serial(async () => {
      const next = { ...settings, ...partial };
      const tx = db.transaction('meta', 'readwrite');
      tx.objectStore('meta').put({ key: 'settings', value: next });
      await finished(tx);
      settings = next;
      notify(['settings']);
    });
  },

  /** Calls fn({ collections }) after every write, undo, import, or reset, here or in another tab. Returns an unsubscribe. */
  subscribe(fn) {
    listeners.add(fn);
    return () => listeners.delete(fn);
  },

  /** The backup file of everything but the settings: { text, filename }, named as iOS names its backups. */
  backup() {
    return { text: JSON.stringify(makeBackup(data)), filename: `Marune Backup ${crypto.randomUUID()}.json` };
  },

  /** Reads a consistent snapshot from IndexedDB, including edits committed by another tab. */
  async accountBackup() {
    const tx = db.transaction([...COLLECTIONS, 'meta'], 'readwrite');
    const completion = finished(tx);
    const meta = tx.objectStore('meta');
    const storedSettings = meta.get('settings');
    const storedSync = meta.get(ACCOUNT_SYNC);
    const reads = COLLECTIONS.map((name) => tx.objectStore(name).getAll());
    let snapshot = null;
    reads.at(-1).onsuccess = () => {
      if (!storedSettings.result?.value?.onboarded) return;
      const previous = storedSync.result?.value;
      if (previous && !previous.pending) return;
      const next = Object.fromEntries(COLLECTIONS.map((name, i) => [name, sorted(name, reads[i].result)]));
      if (!previous && !COLLECTIONS.some((name) => name !== 'changelog' && next[name].length)) return;
      const state = previous ?? { revision: storedSettings.result.value.accountRevision ?? null, pending: crypto.randomUUID(), attempted: null };
      if (!previous) meta.put({ key: ACCOUNT_SYNC, value: state });
      snapshot = { text: JSON.stringify(makeBackup(next)), ...state };
    };
    await completion;
    return snapshot;
  },

  async markAccountAttempt(pending, revision) {
    const tx = db.transaction('meta', 'readwrite');
    let active = false;
    updateAccountSync(tx.objectStore('meta'), (state) => {
      active = state.pending !== null;
      return active ? { ...state, revision, attempted: pending } : state;
    });
    await finished(tx);
    return active;
  },

  async finishAccountSave(revision) {
    const tx = db.transaction('meta', 'readwrite');
    updateAccountSync(tx.objectStore('meta'), (state) => ({
      revision, pending: state.pending === revision ? null : state.pending, attempted: null,
    }));
    await finished(tx);
  },

  get hasResetBackup() { return hasResetBackup; },

  async readResetBackup() {
    const entry = await request(db.transaction('meta').objectStore('meta').get(RESET_BACKUP));
    return entry?.value ?? null;
  },

  /**
   * Replaces everything with a backup file's text after checking it whole. Resolves { ok: true } or { ok: false,
   * error } and then nothing changed. Undo history is cleared; the settings stay.
   */
  restore(text) {
    return serial(() => blocked() ? refuse(Promise.resolve({ ok: false, error: BLOCKED })) : restoreNow(text));
  },

  /** Replace the signed-in browser copy and record the matching server revision in the same transaction. */
  restoreAccount(text, accountRevision, { emptyOnly = false } = {}) {
    return serial(async () => {
      if (blocked()) return refuse(Promise.resolve({ ok: false, error: BLOCKED }));
      if (!this.scope || (emptyOnly && settings.onboarded)) return { ok: false, error: '계정 시간표가 이미 열려 있어요.' };
      return restoreNow(text, accountRevision, emptyOnly);
    });
  },

  /** Clears this calendar and keeps one local recovery copy. Both writes commit together. */
  reset() {
    return serial(() => blocked() ? refuse() : resetNow());
  },

  /** A restore is prepared: it applies when the app next opens, and until then nothing can change. */
  get restorePending() { return restorePending; },

  /** How the last prepared restore went: { ok: true, made, count, healthy } or { ok: false }, or null. */
  get restoreNotice() { return restoreNotice; },

  /** True once a diagnosis this session found data that needs recovery; changes are refused until the app reopens. */
  get safeMode() { return safeMode; },

  /** 데이터 상태 of what is open now. Data that needs recovery turns on 안전 모드 for this session. */
  diagnose() {
    const report = diagnose(data);
    if (report.level === 'blocking' && !safeMode) {
      safeMode = true;
      notify(['settings'], true);
    }
    return report;
  },

  /**
   * Keeps a backup to apply at the next open. Refused when the data changed since `expectedData` was reviewed or the
   * file does not read. Resolves { ok: true } or { ok: false, error }.
   */
  prepareRestore(text, expectedData) {
    return serial(async () => {
      // A restore is the way out of 안전 모드, so only one already prepared refuses it.
      if (restorePending) return { ok: false, error: BLOCKED };
      if (expectedData !== data) return { ok: false, error: '백업을 검토한 뒤 데이터가 바뀌었어요. 다시 검토해 주세요.' };
      const parsed = parseBackup(text);
      if (!parsed.ok) return parsed;
      const tx = db.transaction('meta', 'readwrite');
      tx.objectStore('meta').put({ key: PENDING_RESTORE, value: text });
      tx.objectStore('meta').delete(RESTORE_NOTICE);
      await finished(tx);
      restorePending = true;
      restoreNotice = null;
      notify(['settings']);
      return { ok: true };
    });
  },

  /** 복원 준비 취소: the prepared backup is dropped and the data stays as it is. */
  cancelRestore() {
    return serial(async () => {
      const tx = db.transaction('meta', 'readwrite');
      tx.objectStore('meta').delete(PENDING_RESTORE);
      await finished(tx);
      restorePending = false;
      notify(['settings']);
    });
  },

  /** 백업 만들기: one copy of everything kept in this browser, the latest only. Refused for data that needs recovery. */
  keepAppBackup() {
    return serial(async () => {
      if (blocked() || this.diagnose().level === 'blocking') return { ok: false, error: BLOCKED };
      const tx = db.transaction('meta', 'readwrite');
      tx.objectStore('meta').put({ key: APP_BACKUP, value: { text: JSON.stringify(makeBackup(data)), at: new Date().toISOString() } });
      await finished(tx);
      return { ok: true };
    });
  },

  /** 복구 보관본 만들기: what is stored, as it is, for recovery. It is not a backup a restore can use. */
  keepRecoveryCapture() {
    return serial(async () => {
      const tx = db.transaction('meta', 'readwrite');
      tx.objectStore('meta').put({ key: RECOVERY_CAPTURE, value: { data: structuredClone(data), at: new Date().toISOString() } });
      await finished(tx);
      return { ok: true };
    });
  },
};

async function resetNow() {
  const tx = db.transaction(STORES, 'readwrite');
  const completion = finished(tx);
  const meta = tx.objectStore('meta');
  const previousSettings = meta.get('settings');
  const previousBackup = meta.getKey(RESET_BACKUP);
  const reads = COLLECTIONS.map((name) => tx.objectStore(name).getAll());
  const next = emptyData();
  const nextSettings = structuredClone(DEFAULT_SETTINGS);
  let keptBackup = false;
  reads.at(-1).onsuccess = () => {
    try {
      const snapshot = Object.fromEntries(COLLECTIONS.map((name, i) => [name, sorted(name, reads[i].result)]));
      keptBackup = previousBackup.result !== undefined;
      // A second reset of an empty calendar should not replace an earlier recovery copy with just its change log.
      if (COLLECTIONS.some((name) => name !== 'changelog' && snapshot[name].length) || (!keptBackup && snapshot.changelog.length)) {
        const text = JSON.stringify(makeBackup(snapshot));
        if (!parseBackup(text).ok) throw new Error('Invalid reset backup');
        meta.put({ key: RESET_BACKUP, value: text });
        keptBackup = true;
      }
      const previousRevision = previousSettings.result?.value?.accountRevision;
      if (previousRevision !== undefined) nextSettings.accountRevision = previousRevision;
      writeReplacement(tx, next, nextSettings);
      if (dbName !== GUEST_DB) updateAccountSync(meta, (state) => ({ ...state, pending: null }), previousRevision ?? null);
    } catch {
      tx.abort();
    }
  };
  await completion;
  data = next;
  history = [];
  settings = nextSettings;
  hasResetBackup = keptBackup;
  notify([...COLLECTIONS, 'settings']);
}

const nextSeq = (changelog) => changelog.reduce((m, c) => Math.max(m, c.seq), 0) + 1;

// Check other tabs' committed edits inside the same transaction as the change.
function matchCalendar(tx, expected, checked) {
  let remaining = COLLECTIONS.length;
  let match = true;
  for (const collection of COLLECTIONS) {
    const read = tx.objectStore(collection).getAll();
    read.onsuccess = () => {
      if (match) {
        const actual = sorted(collection, read.result);
        const prior = sorted(collection, [...expected[collection]]);
        match = JSON.stringify(actual) === JSON.stringify(prior);
      }
      if (--remaining === 0) checked(match);
    };
  }
}

async function writeNow(patch, { undo = null, log = null, onboarded = false, expectedData = null, settings: settingsPatch = null }) {
  let next = applyPatch(data, patch);
  const entry = undo ? undoEntry(data, patch, undo) : null;
  const logDoc = log ? { id: newId('c'), seq: nextSeq(data.changelog), at: new Date().toISOString(), kind: log.kind, summary: log.summary } : null;
  if (logDoc) next = applyPatch(next, { put: { changelog: [logDoc] } });
  const touched = new Set([...Object.keys(patch.put ?? {}), ...Object.keys(patch.remove ?? {}), ...(logDoc ? ['changelog'] : [])]);
  const accountWrite = dbName !== GUEST_DB && touched.size > 0;
  const stores = [...new Set([...touched, ...(entry ? ['history'] : []), ...(onboarded || accountWrite || settingsPatch ? ['meta'] : []), ...(expectedData ? COLLECTIONS : [])])];
  if (!stores.length) return;
  const tx = db.transaction(stores, 'readwrite');
  const completion = finished(tx);
  const nextSettings = onboarded || settingsPatch ? { ...settings, ...settingsPatch, ...(onboarded ? { onboarded: true } : {}) } : settings;
  const pruned = entry ? history.slice(0, Math.max(0, history.length + 1 - HISTORY_LIMIT)) : [];
  const save = () => {
    for (const [c, docs] of Object.entries(patch.put ?? {})) for (const d of docs) tx.objectStore(c).put(d);
    for (const [c, ids] of Object.entries(patch.remove ?? {})) for (const id of ids) tx.objectStore(c).delete(id);
    if (logDoc) tx.objectStore('changelog').put(logDoc);
    if (onboarded || settingsPatch) tx.objectStore('meta').put({ key: 'settings', value: nextSettings });
    if (accountWrite) markAccountChange(tx);
    if (entry) {
      tx.objectStore('history').put(entry);
      for (const old of pruned) tx.objectStore('history').delete(old.id);
    }
  };
  let setupAlreadySaved = false;
  let stale = false;
  if (onboarded) {
    const check = tx.objectStore('meta').get('settings');
    check.onsuccess = () => {
      setupAlreadySaved = check.result?.value?.onboarded === true;
      if (!setupAlreadySaved) save();
    };
  } else if (expectedData) {
    matchCalendar(tx, expectedData, (match) => {
      stale = !match;
      if (match) save();
    });
  } else {
    save();
  }
  await completion;
  if (setupAlreadySaved) {
    await load();
    notify(['settings'], true);
    return;
  }
  if (stale) {
    await load();
    notify(COLLECTIONS, true);
    return;
  }
  data = next;
  settings = nextSettings;
  if (onboarded || settingsPatch) touched.add('settings');
  if (entry) history = history.slice(pruned.length).concat([entry]);
  notify([...touched]);
  return entry?.id;
}

async function undoNow(expectedId = null) {
  const entry = history.at(-1);
  if (!entry) return { ok: false, reason: 'empty' };
  if (expectedId !== null && entry.id !== expectedId) return { ok: false, reason: 'changed' };
  const problem = undoProblem(data, entry);
  if (problem) return { ok: false, reason: problem, label: entry.label };
  const patch = entry.before;
  const logDoc = { id: newId('c'), seq: nextSeq(data.changelog), at: new Date().toISOString(), kind: 'undo', summary: `${entry.label} 되돌리기` };
  const next = applyPatch(applyPatch(data, patch), { put: { changelog: [logDoc] } });
  const touched = [...new Set([...Object.keys(patch.put ?? {}), ...Object.keys(patch.remove ?? {}), 'changelog'])];
  const stores = [...new Set([...touched, 'history', ...(dbName !== GUEST_DB ? ['meta'] : []), ...(expectedId ? COLLECTIONS : [])])];
  const tx = db.transaction(stores, 'readwrite');
  const completion = finished(tx);
  const save = () => {
    for (const [c, docs] of Object.entries(patch.put ?? {})) for (const d of docs) tx.objectStore(c).put(d);
    for (const [c, ids] of Object.entries(patch.remove ?? {})) for (const id of ids) tx.objectStore(c).delete(id);
    tx.objectStore('changelog').put(logDoc);
    tx.objectStore('history').delete(entry.id);
    markAccountChange(tx);
  };
  let stale = false;
  if (expectedId) {
    matchCalendar(tx, data, (match) => {
      stale = !match;
      if (match) save();
    });
  } else save();
  await completion;
  if (stale) {
    await load();
    notify(COLLECTIONS, true);
    return { ok: false, reason: 'changed' };
  }
  data = next;
  history = history.slice(0, -1);
  notify(touched);
  return { ok: true, label: entry.label };
}

async function restoreNow(text, accountRevision, emptyOnly = false) {
  const parsed = parseBackup(text);
  if (!parsed.ok) return parsed;
  const next = parsed.data;
  const nextSettings = { ...settings, onboarded: true };
  if (accountRevision === undefined) {
    const count = COLLECTIONS.reduce((n, c) => n + next[c].length, 0);
    const logDoc = { id: newId('c'), seq: nextSeq(next.changelog), at: new Date().toISOString(), kind: 'restore', summary: `기록 ${count}개 복원` };
    next.changelog = next.changelog.concat([logDoc]);
  } else {
    nextSettings.accountRevision = accountRevision;
  }
  if (!(await replaceAll(next, nextSettings, emptyOnly, accountRevision))) return { ok: false, error: '계정 시간표가 이미 열려 있어요.' };
  data = next;
  history = [];
  settings = nextSettings;
  notify([...COLLECTIONS, 'settings']);
  return { ok: true };
}
