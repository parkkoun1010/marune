// Scheduling routes in the shell: Today's calendar, Plan's week, and calendar editors.

import { registerAdd, registerManage, registerOpen, registerTab } from '../shell.js';
import { openEvent, openMemo, openPlanBlock } from './event.js';
import { openPlacedPlan } from './manual.js';
import { openCalendarDate, renderPlan, renderTodayCalendar } from './plan.js';
import { openBalance } from './replan.js';
import { openUsualWeek } from './usual.js';
import { mondayOf } from '../../core/time.js';
import { now } from '../clock.js';

document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL('./plan.css?v=20261208-full-calendar', import.meta.url).href }));

registerTab('plan', { render: renderPlan });
registerTab('today', { render: renderTodayCalendar });
registerManage({ id: 'usualWeek', title: '일정 계획하기', order: 10, open: openUsualWeek });
registerAdd({ id: 'event', title: '일정', detail: '날짜와 시간이 정해진 일', icon: 'calendarPlus', order: 10, open: (onBack) => openEvent(null, { onBack }) });
registerAdd({ id: 'memo', title: '메모', detail: '생일이나 여행처럼 날짜만 있는 것', icon: 'memo', order: 20, open: (onBack) => openMemo(null, { onBack }) });
registerOpen('usualWeek', () => openUsualWeek());
registerOpen('event', (id, options) => openEvent(id, options));
registerOpen('memo', (id, options) => openMemo(id, options));
registerOpen('plan', (id) => openPlanBlock(id));
registerOpen('manualPlan', openPlacedPlan);
registerOpen('balance', (week) => openBalance(week ?? mondayOf(now())));
registerOpen('calendarDate', openCalendarDate);
