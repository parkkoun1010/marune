// 관리 › 백업 and 변경 기록 in iOS's words, without DOM: the kind titles of 변경 기록, the exact moment, what a backup
// holds, and the status of the data.

const TITLES = {
  baseline: '계획 기준 변경', target: '목표 변경', schedule: '일정 직접 변경', record: '실행 결과 기록',
  estimate: '예상 시간 조정', apply: '계획 적용', restore: '백업 복원 완료', undo: '되돌리기',
};

/** A 변경 기록 entry's title: its kind's, or for a kind iOS has no title for, its own summary. */
export const ledgerTitle = (entry) => TITLES[entry.kind] ?? entry.summary;

/** A moment with its year, month, day, hour and minute, as iOS's ko_KR format: "2026년 12월 9일 오후 3:05". */
export function exactMoment(iso) {
  const d = new Date(iso);
  const hour = d.getHours();
  return `${d.getFullYear()}년 ${d.getMonth() + 1}월 ${d.getDate()}일 ${hour < 12 ? '오전' : '오후'} ${hour % 12 || 12}:${String(d.getMinutes()).padStart(2, '0')}`;
}

/**
 * 포함된 항목 in iOS's order, 0 too. iOS's 일정 is every block of the calendar, so it counts 일정, 메모 and the weeks'
 * plans. iOS's 실행 세션 and 목표 have nothing like them on the web and are left out.
 */
export function includedCounts(data) {
  const plans = data.weeks.reduce((n, w) => n + w.plans.length, 0);
  return [['프로젝트', data.projects.length], ['할 일', data.tasks.length], ['루틴', data.routines.length],
    ['일정', data.events.length + data.memos.length + plans], ['실행 기록', data.records.length], ['변경 기록', data.changelog.length]];
}

/** 상태's title and line for each level. */
export const STATUS = {
  healthy: ['정상', '데이터에 문제가 없어요.'],
  warning: ['확인 필요', '데이터는 쓸 수 있지만 확인할 항목이 있어요.'],
  blocking: ['복구 필요', '일부 데이터가 맞지 않아서 지금은 데이터를 바꿀 수 없어요.'],
  pending: ['복원 준비됨', '앱을 다시 열면 이 백업으로 복원돼요.'],
};

/** The level 상태 shows: a prepared restore first, then the last diagnosis. */
export const statusLevel = ({ pending, report }) => (pending ? 'pending' : report?.level ?? 'healthy');

const UNSUPPORTED = '이 앱 버전에서 지원하지 않는 백업이에요.';

/** What 백업 says about a file it cannot restore: a newer one is not supported, any other cannot be read. */
export const restoreError = (error) => (error === UNSUPPORTED ? UNSUPPORTED : '백업 파일을 읽을 수 없어요. 다른 파일을 선택해 주세요.');
