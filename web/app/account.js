import { FIREBASE_CONFIG } from './account-config.js';
import { CloudConflict, cloudBackups } from './cloud-backup.js';
import { store } from './store.js';
import { ask, button, h, openSheet, toast } from './ui.js';

const SDK_URL = 'https://www.gstatic.com/firebasejs/13.4.0';
let client = null;
let user = null;
let cloud = null;
let guestBackup = null;
let busy = false;
let upload = null;
let needsUpload = false;
let retryTimer = null;
let saveState = 'ready';
const accountViews = new Set();
const STATUS = {
  ready: '변경한 내용은 Google 계정에 바로 저장돼요.',
  saving: 'Google 계정에 저장 중',
  saved: 'Google 계정에 저장 완료',
  offline: '인터넷에 다시 연결되면 계정에 저장돼요.',
  retry: '이 브라우저에 저장했어요. 계정에 다시 연결 중이에요.',
  conflict: '다른 기기에 더 최근 저장본이 있어요. 이 브라우저의 변경 내용은 관리의 백업에서 파일로 저장할 수 있어요.',
};

const ownsCalendar = () => user && client?.auth.currentUser?.uid === user.uid && store.scope;
const withAccountLock = (work) => navigator.locks?.request(`${store.scope}:account-save`, work) ?? work();

function setSaveState(state) {
  saveState = state;
  for (const refresh of accountViews) refresh();
}

function retryAccountSave() {
  clearTimeout(retryTimer);
  retryTimer = null;
  return queueAccountSave();
}

function queueAccountSave() {
  if (!ownsCalendar() || !store.settings.onboarded) return;
  needsUpload = true;
  if (upload || busy || retryTimer) return upload;
  if (!navigator.onLine) { setSaveState('offline'); return; }
  upload = withAccountLock(async () => {
    while (needsUpload && ownsCalendar() && !busy) {
      needsUpload = false;
      const snapshot = await store.accountBackup();
      if (!ownsCalendar()) break;
      if (!snapshot) {
        if (saveState !== 'saved' && saveState !== 'ready') setSaveState('ready');
        break;
      }
      setSaveState('saving');
      const revision = await cloud.save(snapshot, (pending, current) => ownsCalendar() && store.markAccountAttempt(pending, current));
      if (!revision) break;
      await store.finishAccountSave(revision);
      setSaveState('saved');
    }
  }).catch((error) => {
    if (error instanceof CloudConflict) setSaveState('conflict');
    else {
      setSaveState(navigator.onLine ? 'retry' : 'offline');
      if (navigator.onLine) retryTimer = setTimeout(retryAccountSave, 20000);
    }
  }).finally(() => {
    upload = null;
    if (needsUpload && !busy && !retryTimer && navigator.onLine) queueAccountSave();
  });
  return upload;
}

export function startAccountAutosave() {
  if (!ownsCalendar()) return;
  store.subscribe(({ collections }) => {
    if (collections.some((name) => name !== 'settings')) queueAccountSave();
  });
  window.addEventListener('online', retryAccountSave);
  window.addEventListener('pageshow', retryAccountSave);
  queueAccountSave();
}

/** Resolve the authenticated identity before opening a local calendar. */
export async function prepareAccount() {
  if (!FIREBASE_CONFIG) return null;
  try {
    const [appSDK, authSDK, firestore] = await Promise.all([
      import(`${SDK_URL}/firebase-app.js`), import(`${SDK_URL}/firebase-auth.js`), import(`${SDK_URL}/firebase-firestore-lite.js`),
    ]);
    const app = appSDK.initializeApp(FIREBASE_CONFIG);
    const auth = authSDK.getAuth(app);
    await auth.authStateReady();
    const currentUser = auth.currentUser;
    const uid = currentUser?.uid ?? null;
    cloud = uid === null ? null : cloudBackups(firestore.getFirestore(app), firestore, uid);
    user = currentUser;
    client = { auth, authSDK };
    authSDK.onAuthStateChanged(auth, (next) => {
      if ((next?.uid ?? null) === uid) return;
      document.body.hidden = true;
      location.reload();
    });
    return uid === null ? null : `${FIREBASE_CONFIG.projectId}:${uid}`;
  } catch {
    client = null;
    return null;
  }
}

export async function openAccountCalendar() {
  if (!store.scope || !cloud || store.settings.onboarded || store.hasResetBackup) return;
  try {
    const snapshot = await cloud.read();
    if (snapshot && client.auth.currentUser?.uid === user.uid) {
      await store.restoreAccount(snapshot.text, snapshot.revision, { emptyOnly: true });
      return;
    }
  } catch {
    // A missing connection leaves the account's local calendar available.
  }
  guestBackup = await store.guestBackup().catch(() => null);
}

async function signIn() {
  if (!client) return toast('로그인 화면을 열지 못했어요. 인터넷 연결을 확인해 주세요.');
  try {
    await client.authSDK.signInWithPopup(client.auth, new client.authSDK.GoogleAuthProvider());
  } catch (error) {
    if (error.code !== 'auth/popup-closed-by-user') toast('Google에 로그인하지 못했어요. 다시 시도해 주세요.');
  }
}

async function signOut() {
  try { await client.authSDK.signOut(client.auth); }
  catch { toast('로그아웃하지 못했어요. 다시 시도해 주세요.'); }
}

function googleSignInButton() {
  return h('button', { type: 'button', class: 'google-sign-in', onclick: signIn },
    h('img', { src: '../assets/google-signin-g.png', width: 20, height: 20, alt: '' }),
    h('span', null, 'Google로 로그인'));
}

export function renderAccountSignIn(root) {
  root.classList.add('start-host--account', 'landing-background');
  root.append(h('main', { class: 'start account-sign-in landing-panel', 'aria-labelledby': 'sign-in-title' },
    h('img', { class: 'account-sign-in__icon', src: 'icons/icon-180.png', width: 52, height: 52, alt: 'Marune' }),
    h('header', { class: 'account-sign-in__intro' },
      h('h1', { class: 'start__title', id: 'sign-in-title' }, 'Google 계정으로 ', h('span', { class: 'account-sign-in__accent' }, '시작')),
      h('p', { class: 'start__text' }, client
        ? '로그인하면 시간표를 만들거나 저장한 시간표를 불러올 수 있어요.'
        : 'Google 로그인에 연결하지 못했어요. 인터넷 연결을 확인한 뒤 다시 시도해 주세요.')),
    h('div', { class: 'start__actions' },
      client ? googleSignInButton() : button('다시 시도', () => location.reload(), { kind: 'primary', wide: true }),
      h('a', { class: 'btn btn--plain btn--wide', href: '../' }, '돌아가기'))));
}

export function firstRunAccountActions() {
  if (!user || !store.scope) return null;
  return h('div', { class: 'form' },
    guestBackup ? button('이 브라우저의 시간표 가져오기', async () => {
      const ok = await ask({ title: '이 브라우저의 시간표 가져오기',
        text: '이 브라우저의 시간표를 Google 계정으로 복사해요.', confirm: '가져오기' });
      if (ok && client.auth.currentUser?.uid === user.uid) {
        const result = await store.restoreAccount(guestBackup, null, { emptyOnly: true });
        if (result.ok) guestBackup = null;
        else toast(result.error);
      }
    }, { kind: 'quiet', wide: true }) : null,
    button('로그아웃', signOut, { kind: 'plain', wide: true }));
}

export function openAccount() {
  const refresh = () => sheet.refresh();
  const sheet = openSheet({ title: '계정', onClose: () => accountViews.delete(refresh), render(body, close, api) {
    if (!user || !store.scope) return;
    const change = async (action) => {
      if (busy) return;
      busy = true;
      api.refresh();
      try { await action(); }
      catch (error) {
        toast('계정 저장에 연결할 수 없어요. 다시 시도해 보세요.');
      } finally {
        busy = false;
        api.refresh();
        if (needsUpload) queueAccountSave();
      }
    };
    body.append(h('div', { class: 'form' },
      h('div', { class: 'm-block' }, h('p', { class: 'm-block__name' }, user.email ?? 'Google 계정'),
        h('p', { class: saveState === 'conflict' ? 'warn' : 'note', role: 'status' }, STATUS[saveState])),
      saveState === 'retry' || saveState === 'offline'
        ? button('계정 저장 다시 시도', retryAccountSave, { kind: 'primary', wide: true, disabled: busy }) : null,
      button('계정에서 불러오기', () => change(async () => {
        if (!(await ask({ title: '계정 저장본으로 교체',
          text: '이 기기의 시간표를 계정 저장본으로 바꿔요. 편집 중인 내용은 먼저 파일로 백업할 수 있어요.', confirm: '가져오기' }))) return;
        await withAccountLock(async () => {
          if (!ownsCalendar()) return;
          const snapshot = await cloud.read();
          if (!snapshot) return toast('계정에 저장된 시간표가 없어요.');
          const result = await store.restoreAccount(snapshot.text, snapshot.revision);
          if (!result.ok) return toast(result.error);
          setSaveState('saved');
          close();
          toast('계정의 시간표를 불러왔어요.');
        });
      }), { kind: 'quiet', wide: true, disabled: busy }),
      button('로그아웃', signOut, { kind: 'plain', wide: true, disabled: busy })));
  } });
  accountViews.add(refresh);
}
