// The demo's example week: a made-up undergraduate's usual week, entered as the app stores it (slots that point to
// a routine or a project, 자유 with its 꼭 쉬는 시간 at the end, 완충, and 보호 일정), with this week's deadlines.
// Times are on the app's 15-minute grid. Change the week here; nothing else holds its data.

const t = (hhmm) => {
  const [h, m] = hhmm.split(':').map(Number);
  return h * 60 + m;
};
const WEEKDAYS = [0, 1, 2, 3, 4];

export const DAY_NAMES = ['월요일', '화요일', '수요일', '목요일', '금요일', '토요일', '일요일'];

/** When the demo week is read: Monday 07:00, before anything of the week has started. */
export const NOW = t('07:00');

// In the app's order (관리 › 카테고리), with its preset colors.
export const CATEGORIES = [
  { key: 'study', name: '학업', color: '#1B76E7' },
  { key: 'health', name: '건강', color: '#067D4D' },
  { key: 'hobby', name: '취미', color: '#AD51A7' },
  { key: 'growth', name: '성장', color: '#C74007' },
];

const weekday = (start, end) => Object.fromEntries(WEEKDAYS.map((d) => [d, [[t(start), t(end)]]]));
const weekend = (start, end) => ({ 5: [[t(start), t(end)]], 6: [[t(start), t(end)]] });

// In the order the app gives the engine: by 카테고리, then routines before projects. availability is when the item
// can be done (관리's 평소 칸 시간대만, 깨어 있는 시간 언제든, or 직접 정하기).
export const ITEMS = [
  { key: 'team', title: '팀 프로젝트', short: '팀플', category: 'study', target: 'project',
    availability: { kind: 'windows', byDay: { ...weekday('13:00', '22:00'), ...weekend('10:00', '20:00') } } },
  { key: 'assignment', title: '과제', short: '과제', category: 'study', target: 'project', availability: { kind: 'anytime' } },
  { key: 'exercise', title: '운동', short: '운동', category: 'health', target: 'routine',
    availability: { kind: 'windows', byDay: { ...weekday('17:00', '22:00'), ...weekend('09:00', '20:00') } } },
  { key: 'guitar', title: '기타', short: '기타', category: 'hobby', target: 'routine', availability: { kind: 'anytime' } },
  { key: 'reading', title: '독서', short: '독서', category: 'hobby', target: 'routine', availability: { kind: 'anytime' } },
  { key: 'english', title: '영어', short: '영어', category: 'growth', target: 'routine', availability: { kind: 'anytime' } },
  { key: 'portfolio', title: '포트폴리오', short: '포폴', category: 'growth', target: 'project', availability: { kind: 'anytime' } },
];

const slot = (item, days, start, end, extra = {}) => ({ item, days, start: t(start), end: t(end), ...extra });
const free = (days, start, end, rest = 0) => ({ free: true, days, start: t(start), end: t(end), rest });
const buffer = (days, start, end) => ({ buffer: true, days, start: t(start), end: t(end) });

/** The usual week's slots. `rest` is a 자유 slot's 꼭 쉬는 시간, its last minutes; `shortenable` lets a proposal shorten it. */
export const SLOTS = [
  slot('english', WEEKDAYS, '08:00', '08:30'),
  slot('assignment', [0, 2], '15:00', '17:00'),
  slot('team', [1, 3], '15:00', '17:00'),
  slot('exercise', [0, 2, 4], '19:00', '20:00'),
  slot('guitar', [1, 3], '21:00', '22:00'),
  slot('reading', [2], '21:00', '22:00'),
  slot('team', [5], '10:00', '12:00'),
  slot('portfolio', [5], '14:00', '16:00', { shortenable: true }),
  slot('guitar', [5], '16:00', '17:00'),
  slot('assignment', [6], '11:00', '13:00'),
  slot('reading', [6], '20:00', '21:00'),
  free([0, 4], '20:00', '23:00', 60),
  free([1, 3], '19:00', '21:00'),
  free([1, 2, 3], '22:00', '23:00', 60),
  free([2], '20:00', '21:00'),
  free([4], '15:00', '17:00'),
  free([5], '07:30', '09:00'),
  free([5], '13:00', '14:00'),
  free([5], '19:00', '23:00', 120),
  free([6], '07:30', '10:00'),
  free([6], '14:00', '17:00', 120),
  free([6], '19:00', '20:00'),
  free([6], '21:00', '23:00', 60),
  buffer(WEEKDAYS, '17:00', '17:30'),
  buffer([5, 6], '17:00', '18:00'),
];

/** 보호 일정: sleep, meals, classes, the commute. Planning never moves them. */
export const LIFE = [
  { title: '잠', days: [0, 1, 2, 3, 4, 5, 6], start: 0, end: t('07:30') },
  { title: '잠', days: [0, 1, 2, 3, 4, 5, 6], start: t('23:00'), end: 1440 },
  { title: '아침', days: WEEKDAYS, start: t('07:30'), end: t('08:00') },
  { title: '통학', days: WEEKDAYS, start: t('08:30'), end: t('09:00') },
  { title: '수업', days: WEEKDAYS, start: t('09:00'), end: t('12:00') },
  { title: '점심', days: [0, 1, 2, 3, 4, 5], start: t('12:00'), end: t('13:00') },
  { title: '수업', days: WEEKDAYS, start: t('13:00'), end: t('15:00') },
  { title: '통학', days: WEEKDAYS, start: t('17:30'), end: t('18:00') },
  { title: '저녁', days: [0, 1, 2, 3, 4, 5, 6], start: t('18:00'), end: t('19:00') },
  { title: '아침', days: [5], start: t('09:00'), end: t('10:00') },
  { title: '아침', days: [6], start: t('10:00'), end: t('11:00') },
  { title: '점심', days: [6], start: t('13:00'), end: t('14:00') },
];

/** This week's tasks: each is done in its project's slots, the one due first first. */
export const TASKS = [
  { id: 'slides', title: '발표 자료', pool: 'team', estimate: 240, due: 3 * 1440 + t('18:00') },
  { id: 'report', title: '보고서 정리', pool: 'team', estimate: 120, due: 6 * 1440 + t('23:59') },
  { id: 'homework', title: '대학 과제', pool: 'assignment', estimate: 180, due: 2 * 1440 + t('23:59') },
];

/** Quick picks for the new 일정; `id` is what the funnel records. */
export const QUICK_EVENTS = [
  { id: 'weekday', title: '친구 약속', day: 2, start: t('18:00'), end: t('22:00') },
  { id: 'weekend', title: '가족 행사', day: 5, start: t('09:00'), end: t('20:00') },
  { id: 'deadline', title: '병원 예약', day: 1, start: t('14:00'), end: t('17:00') },
];
