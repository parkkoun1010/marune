import { MAX_BACKUP_BYTES, parseBackup } from '../core/model.js';

const PAGE_BYTES = 700 * 1024;
const MAX_PAGES = Math.ceil(MAX_BACKUP_BYTES / PAGE_BYTES);
const REVISION = /^[0-9a-f-]{36}$/;

export class CloudConflict extends Error {}

/** Account backups use the same validated data as file backups. The active pointer is published last. */
export function cloudBackups(db, firestore, uid) {
  const { Bytes, doc, getDoc, runTransaction, serverTimestamp, writeBatch } = firestore;
  const account = doc(db, 'maruneAccounts', uid);
  const page = (revision, i) => doc(db, 'maruneAccounts', uid, 'revisions', revision, 'pages', String(i));

  async function metadata() {
    const snapshot = await getDoc(account);
    if (!snapshot.exists()) return null;
    const value = snapshot.data();
    if (!REVISION.test(value.revision) || !Number.isInteger(value.pages) || value.pages < 1 || value.pages > MAX_PAGES) {
      throw new Error('계정 저장본을 읽을 수 없어요.');
    }
    return value;
  }

  async function read() {
    for (let attempt = 0; attempt < 2; attempt++) {
      const state = await metadata();
      if (!state) return null;
      const snapshots = await Promise.all(Array.from({ length: state.pages }, (_, i) => getDoc(page(state.revision, i))));
      const pages = snapshots.map((snapshot) => snapshot.data()?.payload?.toUint8Array());
      if (pages.every((part) => part?.length > 0 && part.length <= PAGE_BYTES)) {
        const blob = new Blob(pages);
        if (blob.size <= MAX_BACKUP_BYTES) {
          const text = await blob.text();
          if (parseBackup(text).ok) return { revision: state.revision, text };
        }
      }
      if ((await metadata())?.revision === state.revision) break;
    }
    throw new Error('계정 저장본을 읽을 수 없어요.');
  }

  async function removePages(revision, count) {
    const batch = writeBatch(db);
    for (let i = 0; i < count; i++) batch.delete(page(revision, i));
    await batch.commit();
  }

  async function save({ text, revision: expectedRevision, pending: revision, attempted }, markAttempt) {
    const blob = new Blob([text]);
    if (blob.size > MAX_BACKUP_BYTES || !parseBackup(text).ok) throw new Error('계정에 저장할 수 없는 시간표예요.');
    const current = await metadata();
    const currentRevision = current?.revision ?? null;
    if (currentRevision === revision) return revision;
    if (currentRevision !== expectedRevision && (!attempted || currentRevision !== attempted)) throw new CloudConflict();
    if (!(await markAttempt(revision, currentRevision))) return null;
    const pages = Math.ceil(blob.size / PAGE_BYTES);
    try {
      // Keep each batch below Firestore's request size limit, including large file backups.
      for (let first = 0; first < pages; first += 6) {
        const batch = writeBatch(db);
        for (let i = first; i < Math.min(first + 6, pages); i++) {
          const bytes = new Uint8Array(await blob.slice(i * PAGE_BYTES, (i + 1) * PAGE_BYTES).arrayBuffer());
          batch.set(page(revision, i), { payload: Bytes.fromUint8Array(bytes) });
        }
        await batch.commit();
      }
      await runTransaction(db, async (tx) => {
        const active = await tx.get(account);
        if ((active.data()?.revision ?? null) !== currentRevision) throw new CloudConflict();
        tx.set(account, { revision, pages, updatedAt: serverTimestamp() });
      });
    } catch (error) {
      // A failed response can still follow a committed write. Keep an active revision intact.
      const active = await metadata().catch(() => undefined);
      if (active?.revision === revision) return revision;
      if (active !== undefined) await removePages(revision, pages).catch(() => {});
      throw error;
    }
    if (current) await removePages(current.revision, current.pages).catch(() => {});
    return revision;
  }

  return { read, save };
}
