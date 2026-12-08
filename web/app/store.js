// The one place the app's data lives: IndexedDB in this browser, read whole at open and kept in memory. Screens read
// `store.data` and write patches (core/patch.js); a write is one IndexedDB transaction, so it lands whole or not at
// all. Other open tabs of the app reload when one tab writes. web/app/CONTRACT.md describes the API.

import { COLLECTIONS, DEFAULT_SETTINGS, ID_FIELD, SCHEMA, emptyData, idOf, makeBackup, migrate, newId, parseBackup } from '../core/model.js';
import { applyPatch, undoEntry, undoProblem } from '../core/patch.js';
import { dateKey } from '../core/time.js';

const GUEST_DB = 'marune';
const DB_VERSION = 1;
const HISTORY_LIMIT = 50;
const DATA_STORES = [...COLLECTIONS, 'history'];
const STORES = [...DATA_STORES, 'meta'];
const RESET_BACKUP = 'resetBackup';
const ACCOUNT_SYNC = 'accountSync';

let db = null;
let dbName = GUEST_DB;
let channel = null;
let data = emptyData();
let settings = structuredClone(DEFAULT_SETTINGS);
let history = []; // undo entries, oldest first
let hasResetBackup = false;
const listeners = new Set();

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
  const [lists, entries, storedSchema, storedSettings, recoveryKey] = await Promise.all([
    Promise.all(COLLECTIONS.map((c) => request(tx.objectStore(c).getAll()))),
    request(tx.objectStore('history').getAll()),
    request(meta.get('schema')),
    request(meta.get('settings')),
    request(meta.getKey(RESET_BACKUP)),
  ]);
  let next = emptyData();
  COLLECTIONS.forEach((c, i) => { next[c] = sorted(c, lists[i]); });
  const schema = storedSchema?.value ?? SCHEMA;
  if (schema < SCHEMA) {
    next = migrate({ schema, data: next }).data;
    await replaceAll(next, storedSettings?.value ?? {});
  }
  data = next;
  history = entries.sort((a, b) => a.at.localeCompare(b.at));
  settings = { ...structuredClone(DEFAULT_SETTINGS), ...storedSettings?.value };
  hasResetBackup = recoveryKey !== undefined;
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

  /** Inspect the separate guest calendar when the signed-in user chooses to bring it along. */
  async guestBackup() {
    if (!this.scope) return null;
    const guest = await openDb(GUEST_DB);
    try {
      const tx = guest.transaction(COLLECTIONS);
      const lists = await Promise.all(COLLECTIONS.map((name) => request(tx.objectStore(name).getAll())));
      if (!lists.some((list) => list.length)) return null;
      const guestData = Object.fromEntries(COLLECTIONS.map((name, i) => [name, sorted(name, lists[i])]));
      return JSON.stringify(makeBackup(guestData));
    } finally {
      guest.close();
    }
  },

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
   * summary }` adds one 변경 기록 entry in the same transaction. Returns the undo id when one is kept.
   * With `expectedData`, skip the write if the calendar changed since the proposal was calculated.
   */
  write(patch, { expectedData, ...options } = {}) {
    return serial(() => expectedData && expectedData !== data ? undefined : writeNow(patch, { ...options, expectedData }));
  },

  /** Save first-run data and its completion flag together, so a retry cannot duplicate setup. */
  completeSetup(patch, log) {
    return serial(() => settings.onboarded ? undefined : writeNow(patch, { log, onboarded: true }));
  },

  /** The latest change 되돌리기 can take back, including its id for actions tied to one particular write. */
  lastUndo() {
    const entry = history.at(-1);
    return entry ? { id: entry.id, label: entry.label, at: entry.at, problem: undoProblem(data, entry) } : null;
  },

  /** Takes back the latest undoable change. Resolves { ok: true, label } or { ok: false, reason }. */
  undo(expectedId = null) {
    return serial(() => undoNow(expectedId));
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

  /** The backup file of everything but the settings: { text, filename }. */
  backup() {
    return { text: JSON.stringify(makeBackup(data)), filename: `marune-backup-${dateKey(new Date())}.json` };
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
    return serial(() => restoreNow(text));
  },

  /** Replace the signed-in browser copy and record the matching server revision in the same transaction. */
  restoreAccount(text, accountRevision, { emptyOnly = false } = {}) {
    return serial(async () => {
      if (!this.scope || (emptyOnly && settings.onboarded)) return { ok: false, error: '계정 시간표가 이미 열려 있어요.' };
      return restoreNow(text, accountRevision, emptyOnly);
    });
  },

  /** Clears this calendar and keeps one local recovery copy. Both writes commit together. */
  reset() {
    return serial(resetNow);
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

async function writeNow(patch, { undo = null, log = null, onboarded = false, expectedData = null }) {
  let next = applyPatch(data, patch);
  const entry = undo ? undoEntry(data, patch, undo) : null;
  const logDoc = log ? { id: newId('c'), seq: nextSeq(data.changelog), at: new Date().toISOString(), kind: log.kind, summary: log.summary } : null;
  if (logDoc) next = applyPatch(next, { put: { changelog: [logDoc] } });
  const touched = new Set([...Object.keys(patch.put ?? {}), ...Object.keys(patch.remove ?? {}), ...(logDoc ? ['changelog'] : [])]);
  const accountWrite = dbName !== GUEST_DB && touched.size > 0;
  const stores = [...new Set([...touched, ...(entry ? ['history'] : []), ...(onboarded || accountWrite ? ['meta'] : []), ...(expectedData ? COLLECTIONS : [])])];
  if (!stores.length) return;
  const tx = db.transaction(stores, 'readwrite');
  const completion = finished(tx);
  const nextSettings = onboarded ? { ...settings, onboarded: true } : settings;
  const pruned = entry ? history.slice(0, Math.max(0, history.length + 1 - HISTORY_LIMIT)) : [];
  const save = () => {
    for (const [c, docs] of Object.entries(patch.put ?? {})) for (const d of docs) tx.objectStore(c).put(d);
    for (const [c, ids] of Object.entries(patch.remove ?? {})) for (const id of ids) tx.objectStore(c).delete(id);
    if (logDoc) tx.objectStore('changelog').put(logDoc);
    if (onboarded) tx.objectStore('meta').put({ key: 'settings', value: nextSettings });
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
  if (onboarded) touched.add('settings');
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
    const logDoc = { id: newId('c'), seq: nextSeq(next.changelog), at: new Date().toISOString(), kind: 'restore', summary: `백업 복원 완료, 기록 ${next.records.length}개 복원` };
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
