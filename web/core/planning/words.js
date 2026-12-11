// The words of 계획 세우기 as iOS shows them (PlanningCommandPresentation.swift, PlanningCommandView.swift) and the
// time texts they use. Pure: Dates and numbers in, strings out, read in the device's time zone as iOS reads its calendar.
//
// REASONS      PlanningReason → 제안한 이유 line          TRADEOFFS  ProposalTradeoffKind → 아직 남는 점 line
// OVERLAY      a row kind's own words (VoiceOver)       MISSING_DEMAND  why a task without demand is left out
// WORDS        the card titles, captions, and buttons the outcomes of weekly.js do not carry
// durationText(minutes) '2시간', '1시간 30분', '45분', '부족 2시간' (iOS's own; 0 reads '0시간')
// amountText({ unit, value }) a duration, or '3회'
// dateText(date) '(토) 오전 12:00'; rowTimeText(start, end) '(수) 20:00–20:20'
// moveTimeTexts(from, to) { from: '(월) 09:00', to: '10:00' }, the new day only when it changes
// resolutionRows(options, missingDetail) [{ id, title, detail, action }] (ResolutionViewData)

export const REASONS = {
  protectsRequiredCommitment: '반드시 지킬 항목을 먼저 챙겨요.',
  restoresMinimum: '정한 최소 목표를 채워요.',
  reducesTemporalPressure: '시간 압박을 줄여요.',
  protectsRecovery: '회복 시간을 지켜요.',
  preservesProtectedTime: '보호 일정에는 계획을 넣지 않아요.',
  usesScarceExecutionWindow: '선택지가 적은 시간대를 먼저 채워요.',
  reducesScheduleDisruption: '기존 계획은 되도록 덜 바꿔요.',
  compensatesForLowEstimateConfidence: '예상 시간이 불확실한 작업에는 여유를 둬요.',
  advancesFocusDesired: '이번 주에 집중하기로 한 목표를 넣어요.',
  advancesMaintainDesired: '꾸준히 유지하기로 한 목표를 넣어요.',
  usesRemainingOptionalCapacity: '남는 시간에 여유가 되면 할 목표를 넣어요.',
  respectsSustainabilityGuard: '컨디션을 고려해 무리하지 않게 짜요.',
  preservesHigherTier: '더 중요한 약속을 먼저 지켜요.',
  preservesCriticalWindow: '꼭 필요한 시간대를 비워 둬요.',
  preservesExistingApprovedBlock: '이미 적용한 계획은 그대로 둬요.',
  satisfiesDependencyOrder: '작업 순서를 지켜요.',
  preservesManeuverability: '나중에 조정할 여지를 남겨 둬요.',
};

export const TRADEOFFS = {
  leavesDesiredUnmet: '일부 희망 목표가 아직 남아 있어요.',
  usesSystemMovableBlock: '기존 계획 일부를 옮겨요.',
  lowManeuverability: '나중에 조정할 수 있는 시간이 적어요.',
  tightReserve: '일정 사이 여유가 크지 않아요.',
  requiresEarlyCriticalWork: '시간 선택지가 적은 작업을 일찍 시작해요.',
  replanRecommendedAfterUnblock: '앞선 작업을 끝낸 뒤 다시 계획하는 편이 좋아요.',
  lowEstimateConfidence: '예상 시간이 불확실한 작업이 있어요.',
};

export const OVERLAY = {
  actual: '현재 일정', draftAdded: '새 계획 제안', draftMovedFrom: '기존 위치, 이동 예정', draftMovedTo: '제안 위치',
  draftCancelled: '이번 주 쉼',
};

/** A task already begun is planned for the 남은 시간 written in the Plan list. */
export const MISSING_DEMAND = { inProgress: '남은 시간을 적지 않았어요', partlyDone: '남은 시간을 적지 않았어요', noEstimate: '예상 시간이 없어요' };

export const WORDS = {
  plan: '계획 세우기', planning: '계획을 세우는 중…', attention: '주의가 필요한 것',
  // 계획 제안 that changes the schedule: its rows, then what it leaves out, then these.
  modify: '수정 요청', approve: '이대로 적용',
  // 바꿀 일정 없음: the summary, this button, then the reasons and the rest under their headings.
  close: '닫기', reasons: '제안한 이유', remaining: '아직 남는 점',
  // Shown with a stale outcome when the Plan list's changes could not be stored.
  listStale: '바꾼 내용은 아직 저장되지 않았어요.',
};

export function durationText(minutes) {
  const sign = minutes < 0 ? '부족 ' : '';
  const value = Math.abs(minutes);
  if (value % 60 === 0) return `${sign}${value / 60}시간`;
  if (value >= 60) return `${sign}${Math.floor(value / 60)}시간 ${value % 60}분`;
  return `${sign}${value}분`;
}

export const amountText = (amount) => (amount.unit === 'duration' ? durationText(amount.value) : `${amount.value}회`);

// iOS formats these in ko_KR whatever the device's language, as the app ships no other localization.
const DATE = new Intl.DateTimeFormat('ko-KR', { weekday: 'short', hour: 'numeric', minute: '2-digit' });
const WEEKDAYS = '일월화수목금토';
const pad = (n) => String(n).padStart(2, '0');

export const dateText = (date) => DATE.format(date);
export const timeText = (date) => `${pad(date.getHours())}:${pad(date.getMinutes())}`;
const weekday = (date) => `(${WEEKDAYS[date.getDay()]})`;

/** The end carries no weekday, so a block past midnight reads '(수) 23:30–00:30'. */
export const rowTimeText = (start, end) => `${weekday(start)} ${timeText(start)}–${timeText(end)}`;

export function moveTimeTexts(from, to) {
  const sameDay = from.getFullYear() === to.getFullYear() && from.getMonth() === to.getMonth() && from.getDate() === to.getDate();
  return { from: `${weekday(from)} ${timeText(from)}`, to: sameDay ? timeText(to) : `${weekday(to)} ${timeText(to)}` };
}

// ---- 할 수 있는 일 (PlanningCommandPresentationMapper.resolutions)

// Whatever kept a plan from fitting, asking for less can change the outcome.
const REDUCE = { id: 'reduce-goals', title: '이번 주 목표 줄이기', detail: '일정을 모두 넣을 수 없어요. 목표를 줄이면 계획을 다시 세워요.',
  action: 'weeklyDirection' };
const ROWS = {
  resolvePlacementConflict: [], searchLimitReached: [], changeScope: [],
  // Protected time is a hard constraint that no screen can lift for a plan.
  allowProtectedTime: [['보호 일정 유지', '시간이 모자라도 보호 일정에는 계획을 넣지 않아요.', 'explanationOnly']],
  moveUserAdjustableConstraint: [['내 일정 직접 조정', '캘린더에서 일정을 취소한 뒤 계획을 다시 세울 수 있어요.', 'calendar']],
  provideRoutineDuration: [['루틴 시간 입력', '기준 시간이 없는 루틴에 시간을 정하면 계획을 다시 세워요.', 'routineList']],
  provideLifeArea: [['카테고리 정리', '카테고리가 없는 프로젝트나 루틴에 카테고리를 정하면 계획을 다시 세워요.', 'lifeArea']],
  changeDeadline: [['마감 다시 확인', '프로젝트 마감을 바꾸면 계획을 다시 세울 수 있어요.', 'projectList']],
  chooseTradeoff: [['우선할 목표 선택', '함께 지킬 수 없는 목표 중 하나를 골라야 해요.', 'weeklyDirection']],
  chooseWorkItemRequestTradeoff: [['우선할 목표 선택', '함께 지킬 수 없는 목표 중 하나를 골라야 해요.', 'explanationOnly']],
  preserveExistingDesired: [['기존 목표 유지', '이번 요청은 넣지 않고 기존 희망 목표를 지켜요.', 'explanationOnly']],
};
const REDUCES = new Set(['resolvePlacementConflict', 'searchLimitReached', 'changeScope', 'allowProtectedTime', 'moveUserAdjustableConstraint']);

/**
 * One row per answer, by option id, a row once; rows that open a screen before rows that only explain.
 * missingDetail(option) names the tasks a 필요한 정보 입력 is about, or is null.
 */
export function resolutionRows(options, missingDetail = () => null) {
  const rows = [...options].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)).flatMap((o) => {
    if (o.kind === 'provideMissingInformation') {
      return [{ id: o.id, title: '필요한 정보 입력', action: 'projectList',
        detail: missingDetail(o) ?? '프로젝트 할 일에 예상 시간을 넣으면 계획을 다시 세울 수 있어요.' }];
    }
    const own = ROWS[o.kind].map(([title, detail, action]) => ({ id: o.id, title, detail, action }));
    return REDUCES.has(o.kind) ? [...own, REDUCE] : own;
  });
  const seen = new Set();
  const unique = rows.filter((r) => !seen.has(r.id) && seen.add(r.id));
  return [...unique.filter((r) => r.action !== 'explanationOnly'), ...unique.filter((r) => r.action === 'explanationOnly')];
}
