// 관리 › 백업 (DS-03, DS-04), 변경 기록 (DS-06), and 초기화. Restore checks the whole backup.

import { MAX_BACKUP_BYTES, parseBackup } from '../../core/model.js';
import { store } from '../store.js';
import { track } from '../track.js';
import { button, download, emptyState, h, openSheet, row, section, toast } from '../ui.js';
import { group, liveSheet, today } from './common.js';
import * as L from './logic.js';

const COUNTED = [['projects', '프로젝트'], ['tasks', '할 일'], ['routines', '루틴'], ['life', '보호 일정'], ['slots', '보통 주 칸'], ['events', '일정'], ['memos', '메모'], ['records', '실행 기록']];

const countsText = (data) => {
  const parts = [[data.categories.length, '카테고리'], ...COUNTED.map(([k, word]) => [data[k].length, word])].filter(([n]) => n > 0);
  return parts.length ? parts.map(([n, word]) => `${word} ${n}개`).join(', ') : '백업할 데이터 없음';
};

function exportFile() {
  const { text, filename } = store.backup();
  download(text, filename);
  track('app_backup_exported');
  toast('백업 파일을 저장했어요.');
}

/** Picks a file and hands its text to `onText`; the input lives in `host` so every browser lets it open. */
function pickFile(host, onText) {
  const input = h('input', {
    type: 'file', accept: 'application/json,.json', hidden: true,
    onchange: async (e) => {
      const file = e.target.files?.[0];
      input.remove();
      if (!file) return;
      if (file.size > MAX_BACKUP_BYTES) return toast('20MB 이하의 마룬 백업 파일을 골라 주세요.');
      onText(await file.text());
    },
  });
  host.append(input);
  input.click();
}

export function openBackup() {
  liveSheet({
    title: '백업',
    render(body) {
      body.append(h('div', { class: 'form' },
        h('p', { class: 'm-lead' }, '시간표를 파일로 저장하고 다른 브라우저에서 불러올 수 있어요.'),
        group('지금 있는 것', h('span', { class: 'm-value m-value--wrap' }, countsText(store.data))),
        h('div', { class: 'actions' },
          button('파일로 내보내기', exportFile, { kind: 'primary', wide: true }),
          button('백업에서 복원', () => pickFile(body, openRestoreReview), { kind: 'quiet', wide: true }),
          store.hasResetBackup ? button('초기화 전 시간표 복구', () => openResetBackup(), { kind: 'quiet', wide: true }) : null)));
    },
  });
}

/** 백업 확인: what the file holds and when it was made, then the whole-data replacement on one more tap. */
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

export function openChangelog() {
  let count = 50;
  liveSheet({
    title: '변경 기록',
    render(body, close, api) {
      const all = store.data.changelog;
      if (!all.length) {
        body.append(emptyState('변경 기록 없음'));
        return;
      }
      const t = today();
      body.append(section(null, L.logPage(all, count).map((e) => row({ title: e.summary, detail: L.momentText(e.at, t) }))));
      if (all.length > count) body.append(h('div', { class: 'actions' }, button('이전 기록 더 보기', () => { count += 50; api.refresh(); }, { kind: 'quiet', wide: true })));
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
