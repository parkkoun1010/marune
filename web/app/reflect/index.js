// Today, Reflect, 일정 검색, and 지난주 돌아보기 in the app shell.

import { registerOpen, registerTab } from '../shell.js';
import { openLastWeek, renderReflect, resetReflect } from './reflect.js';
import { openSearch } from './search.js';
import { startTodayClock } from './today.js';

document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL('./reflect.css', import.meta.url).href }));

registerTab('reflect', { render: renderReflect });
registerOpen('lastWeek', () => openLastWeek());
registerOpen('search', openSearch);

// Reflect's unit is not kept: another tab brings it back to this week (RF-01).
document.getElementById('tabbar')?.addEventListener('click', (e) => {
  const tab = e.target.closest?.('[data-tab]')?.dataset.tab;
  if (tab && tab !== 'reflect') resetReflect();
});

startTodayClock();
