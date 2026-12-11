// Scheduling routes in the shell: Today's calendar, Plan's week, and calendar editors.

import { go, registerAdd, registerManage, registerOpen, registerTab } from '../shell.js';
import { openEvent, openMemo, openPlanBlock } from './event.js';
import { followToday, openCalendarDate, renderTodayCalendar } from './plan.js';
import { renderPlan } from './week.js';
import { openPlanAdjustment, planReturned } from './weekly.js';
import { openBalance } from './replan.js';
import { openUsualWeek } from './usual.js';

document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL('./plan.css?v=20261210-ios-parity', import.meta.url).href }));
document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL('./usual.css', import.meta.url).href }));
document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL('./weekly-list.css', import.meta.url).href }));
document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL('./weekly.css', import.meta.url).href }));

registerTab('plan', { render: renderPlan, onReturn: planReturned });
registerTab('today', { render: renderTodayCalendar, onReturn: followToday });
registerManage({ id: 'usualWeek', title: '평소 시간표', order: 10, open: openUsualWeek });
registerAdd({ id: 'event', title: '일정', detail: '날짜와 시간이 정해진 일', icon: 'calendarPlus', order: 10, open: (onBack) => openEvent(null, { onBack }) });
registerAdd({ id: 'memo', title: '메모', detail: '생일이나 여행처럼 날짜만 있는 것', icon: 'memo', order: 20, open: (onBack) => openMemo(null, { onBack }) });
registerOpen('usualWeek', () => openUsualWeek());
registerOpen('event', (id, options) => openEvent(id, options));
registerOpen('memo', (id, options) => openMemo(id, options));
registerOpen('plan', (id) => openPlanBlock(id));
// As iOS, 이번 주 맞추기 opens over Plan, and only for this week (P30, P31).
registerOpen('balance', () => { go('plan'); openBalance(); });
// 옮길 계획 보기 from Today and from an 일정's 저장 (T12, A40): 이번 주 맞추기 with a 보통 주, else the review of plans that
// overlap.
registerOpen('planAdjustment', () => openPlanAdjustment());
registerOpen('calendarDate', openCalendarDate);
