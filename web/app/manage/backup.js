// 관리 › 백업 (DS-03, DS-04) as iOS's: 최근 복원, 상태, 보관, 복원, and 최근 만든 파일. A restore is reviewed, then
// prepared, and applies when the app next opens (store.js keeps the data from before it). Also 변경 기록 (DS-06) and
// 초기화.

import { MAX_BACKUP_BYTES, diagnose, parseBackup } from '../../core/model.js';
import { store } from '../store.js';
import { track } from '../track.js';
import { ask, button, download, emptyState, h, openSheet, row, section, toast } from '../ui.js';
import * as B from './backup-logic.js';
import { group, liveSheet, today } from './common.js';
import * as L from './logic.js';

const COUNTED = [['projects', '프로젝트'], ['tasks', '할 일'], ['routines', '루틴'], ['life', '보호 일정'], ['slots', '평소 시간표 칸'], ['events', '일정'], ['memos', '메모'], ['records', '실행 기록']];

// A change refused while a restore is prepared or in 안전 모드 says so (store.js rejects it).
addEventListener('marune-blocked', (e) => toast(e.detail));

const countsText = (data) => {
  const parts = [[data.categories.length, '카테고리'], ...COUNTED.map(([k, word]) => [data[k].length, word])].filter(([n]) => n > 0);
  return parts.length ? parts.map(([n, word]) => `${word} ${n}개`).join(', ') : '백업할 데이터 없음';
};

let lastExport = null; // 최근 만든 파일, for this session
let busy = false;

function exportFile() {
  const { text, filename } = store.backup();
  download(text, filename);
  track('app_backup_exported');
  lastExport = { text, filename };
}

/** iOS's alert titled 백업 with its one 확인. */
const tell = (text) => ask({ title: '백업', text, confirm: '확인', cancel: null });

/** Picks a file and hands its text to `onText`; the input lives in `host` so every browser lets it open. */
function pickFile(host, onText) {
  const input = h('input', {
    type: 'file', accept: 'application/json,.json', hidden: true,
    onchange: async (e) => {
      const file = e.target.files?.[0];
      input.remove();
      if (!file) return;
      if (file.size > MAX_BACKUP_BYTES) return toast('20MB 이하의 마룬 백업 파일을 골라 주세요.');
      let text;
      try { text = await file.text(); } catch (_) { return tell('백업 파일을 열지 못했어요.'); }
      onText(text);
    },
  });
  host.append(input);
  input.click();
}

async function share() {
  const { text, filename } = lastExport;
  const file = new File([text], filename, { type: 'application/json' });
  if (navigator.canShare?.({ files: [file] })) {
    try { await navigator.share({ files: [file] }); } catch (_) { /* The share sheet was closed. */ }
  } else download(text, filename);
}

/** Runs one 백업 action while 처리하는 중… shows. */
async function work(api, fn) {
  if (busy) return;
  busy = true;
  api.refresh();
  try {
    await fn();
  } finally {
    busy = false;
    api.refresh();
  }
}

const valueRow = (title, value) => row({ title, trailing: value });

export function openBackup() {
  let report = store.diagnose();
  const api = liveSheet({
    title: '백업',
    render(body) {
      const pending = store.restorePending;
      const blocking = store.safeMode;
      const off = busy || blocking || pending;
      const [statusTitle, statusText] = B.STATUS[B.statusLevel({ pending, report })];
      const notice = store.restoreNotice;
      // append() would write a skipped section as the text "null".
      body.append(...[
        busy ? h('p', { class: 'note', role: 'status' }, '처리하는 중…') : null,
        notice?.ok ? section('최근 복원',
          h('p', { class: 'm-lead' }, '백업 복원이 완료됐어요'),
          valueRow('백업 생성 시각', notice.made && !Number.isNaN(Date.parse(notice.made)) ? B.exactMoment(notice.made) : '확인할 수 없음'),
          valueRow('복원된 항목', `${notice.count}개`),
          valueRow('데이터 상태', notice.healthy ? '정상' : '확인 필요'),
          h('p', { class: 'note' }, '복원 전 데이터는 따로 보관돼 있어요.')) : null,
        notice && !notice.ok ? section('최근 복원',
          h('p', { class: 'm-lead' }, '백업을 적용하지 못했어요'),
          h('p', { class: 'note' }, '기존 데이터는 그대로예요. 다른 백업을 선택하거나 데이터 상태를 확인해 주세요.'),
          button('다른 백업 선택', () => pickFile(body, (text) => openRestorePrepare(text)), { kind: 'quiet', wide: true, disabled: busy || pending })) : null,
        section('상태',
          h('p', { class: 'm-lead', 'data-status': B.statusLevel({ pending, report }) }, statusTitle),
          h('p', { class: 'note' }, statusText),
          button('데이터 상태 보기', () => openDataStatus(report), { kind: 'quiet', wide: true })),
        section('보관',
          button('백업 만들기', () => work(api, async () => {
            const out = await store.keepAppBackup();
            report = store.diagnose();
            await tell(out.ok ? '백업을 만들었어요.' : out.error);
          }), { kind: 'quiet', wide: true, disabled: off }),
          button('파일로 내보내기', () => { exportFile(); api.refresh(); }, { kind: 'quiet', wide: true, disabled: off }),
          blocking ? button('복구 보관본 만들기', () => work(api, async () => {
            await store.keepRecoveryCapture();
            await tell('복구 보관본을 만들었어요. 일반 복원에는 쓸 수 없어요.');
          }), { kind: 'quiet', wide: true, disabled: busy }) : null),
        pending
          ? section('복원',
            h('p', { class: 'm-lead' }, '복원 준비가 완료됐어요'),
            h('p', { class: 'note' }, '앱을 완전히 닫았다가 다시 열면 복원돼요. 그때까지는 데이터를 바꿀 수 없어요.'),
            button('복원 준비 취소', () => work(api, () => store.cancelRestore()), { kind: 'danger', wide: true, disabled: busy }))
          : section('복원',
            button('백업에서 복원', () => pickFile(body, (text) => openRestorePrepare(text)), { kind: 'quiet', wide: true, disabled: busy }),
            h('p', { class: 'note' }, '복원을 승인하기 전에는 지금 데이터가 바뀌지 않아요.'),
            store.hasResetBackup ? button('초기화 전 시간표 복구', () => openResetBackup(), { kind: 'quiet', wide: true, disabled: busy }) : null),
        lastExport ? section('최근 만든 파일', button('백업 파일 공유', share, { kind: 'quiet', wide: true })) : null].filter(Boolean));
    },
  });
}

/** 데이터 상태: the last diagnosis, as iOS shows it. */
function openDataStatus(report) {
  const level = { healthy: '정상', warning: '확인 필요', blocking: '복구 필요' };
  openSheet({
    title: '데이터 상태',
    render(body) {
      body.classList.add('m-body');
      body.append(section('진단 결과', ...(report
        ? [valueRow('상태', level[report.level]), valueRow('데이터 종류', String(report.kinds)), valueRow('확인할 항목', String(report.issues.length))]
        : [h('p', { class: 'note' }, '아직 진단 결과가 없어요.')])));
      if (report?.issues.length) {
        body.append(section('항목', report.issues.map((issue) => row({
          title: issue.severity === 'blocking' ? '복구가 필요한 데이터' : '확인이 필요한 데이터',
        }))));
      }
    },
  });
}

/** 백업 검토: what the file holds and how a restore goes, then 이 백업으로 복원 준비. */
function openRestorePrepare(text) {
  const parsed = parseBackup(text);
  if (!parsed.ok) return tell(B.restoreError(parsed.error));
  const doc = JSON.parse(text);
  const reviewed = store.data;
  const issues = diagnose(parsed.data).issues;
  openSheet({
    title: '백업 검토', full: true,
    render(body, close) {
      body.classList.add('m-body');
      body.append(...[
        section('백업',
          valueRow('생성 시각', typeof doc.exportedAt === 'string' && !Number.isNaN(Date.parse(doc.exportedAt)) ? B.exactMoment(doc.exportedAt) : '확인할 수 없음'),
          valueRow('형식', String(doc.app)),
          valueRow('데이터 버전', String(doc.schema)),
          valueRow('복원 가능', '가능')),
        section('포함된 항목', B.includedCounts(parsed.data).map(([name, n]) => valueRow(name, `${n}개`))),
        issues.length ? section('확인할 항목', issues.map(() => h('p', { class: 'warn' }, '백업에 확인할 항목이 있어요.'))) : null,
        section('복원 방식',
          h('p', { class: 'note' }, '지금 데이터 전체가 이 백업으로 바뀌어요. 바꾸기 전에 지금 데이터를 따로 보관해요.'),
          h('p', { class: 'note' }, '복원 준비를 마친 뒤 앱을 다시 열어야 적용돼요.')),
        h('div', { class: 'actions' },
          button('이 백업으로 복원 준비', async () => {
            const out = await store.prepareRestore(text, reviewed);
            if (!out.ok) return tell(out.error);
            close();
          }, { kind: 'primary', wide: true }),
          button('취소', close, { kind: 'quiet', wide: true }))].filter(Boolean));
    },
  });
}

/** 백업 확인 (백업, 초기화 전 시간표 복구): what the file holds, then the whole-data replacement on one more tap. */
export function openRestoreReview(text, onRestored = null) {
  const parsed = parseBackup(text);
  openSheet({
    title: '백업 확인', full: true,
    render(body, close) {
      body.classList.add('m-body');
      if (!parsed.ok) {
        body.append(h('p', { class: 'm-lead' }, '사용할 수 없는 백업 파일'), h('p', { class: 'note' }, parsed.error),
          h('div', { class: 'actions' }, button('닫기', close, { kind: 'quiet', wide: true })));
        return;
      }
      const made = JSON.parse(text).exportedAt;
      body.append(h('div', { class: 'form' },
        typeof made === 'string' && !Number.isNaN(Date.parse(made)) ? group('만든 때', h('span', { class: 'm-value' }, L.momentText(made, today()))) : null,
        group('담긴 것', h('span', { class: 'm-value m-value--wrap' }, countsText(parsed.data))),
        h('p', { class: 'warn' }, '복원하면 이 브라우저에서 쓰는 시간표와 기록이 백업 내용으로 바뀌어요.'),
        h('div', { class: 'actions' },
          button('지금 데이터 먼저 내보내기', exportFile, { kind: 'quiet', wide: true }),
          button('이 백업으로 바꾸기', async () => {
            const out = await store.restore(text);
            if (!out.ok) return toast(`백업을 복원하지 못했어요. ${out.error}`);
            close();
            toast('백업을 복원했어요.');
            onRestored?.();
          }, { kind: 'danger', wide: true }))));
    },
  });
}

export { pickFile };

export async function openResetBackup(onRestored = null) {
  try {
    const text = await store.readResetBackup();
    if (text) openRestoreReview(text, onRestored);
    else toast('초기화 전 시간표를 찾을 수 없어요.');
  } catch {
    toast('복구본을 열지 못했어요.');
  }
}

/** 변경 기록 as iOS's: each entry's kind, its summary, and its moment; a tap opens 변경 상세. */
export function openChangelog() {
  let count = 50;
  liveSheet({
    title: '변경 기록',
    render(body, close, api) {
      const all = store.data.changelog;
      if (!all.length) {
        body.append(emptyState('아직 변경 기록이 없어요', h('p', { class: 'note' }, '적용한 계획 변경이 이 기기에 기록돼요.')));
        return;
      }
      body.append(section(null, L.logPage(all, count).map((e) => h('button', {
        type: 'button', class: 'row row--tap', 'aria-label': `${B.ledgerTitle(e)}, ${e.summary}`, onclick: () => openChange(e),
      }, h('span', { class: 'row__body' }, h('span', { class: 'row__title' }, B.ledgerTitle(e)),
        h('span', { class: 'row__detail' }, e.summary), h('span', { class: 'row__detail' }, B.exactMoment(e.at)))))));
      if (all.length > count) body.append(h('div', { class: 'actions' }, button('이전 기록 더 보기', () => { count += 50; api.refresh(); }, { kind: 'quiet', wide: true })));
    },
  });
}

/** 변경 상세: the kind, the moment and the summary. The web keeps no further 내용 for an entry. */
function openChange(entry) {
  openSheet({
    title: '변경 상세',
    render(body) {
      body.classList.add('m-body');
      body.append(section('변경', valueRow('종류', B.ledgerTitle(entry)), valueRow('시각', B.exactMoment(entry.at)), h('p', { class: 'note' }, entry.summary)));
    },
  });
}

/** Reopen first run after the local recovery copy and reset commit together. */
export function openStartOver() {
  openSheet({
    title: '초기화',
    render(body, close) {
      const error = h('p', { class: 'error', role: 'alert', hidden: true });
      const reset = button('초기화', async () => {
        reset.disabled = true;
        error.hidden = true;
        try {
          await store.reset();
          location.reload();
        } catch {
          error.textContent = '복구본을 만들지 못했어요. 시간표는 그대로예요.';
          error.hidden = false;
          reset.disabled = false;
        }
      }, { kind: 'danger', wide: true });
      body.append(h('p', { class: 'sheet__text' }, '이 브라우저의 시간표와 실행 기록을 지우고 처음 설정으로 돌아가요. 나중에 이 브라우저에서 같은 계정으로 복구본을 열 수 있어요.'), error,
        h('div', { class: 'actions' },
          button('백업 파일 먼저 내보내기', exportFile, { kind: 'quiet', wide: true }),
          reset,
          button('취소', close, { kind: 'plain', wide: true })));
    },
  });
}
