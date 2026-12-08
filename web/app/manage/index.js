// 관리: joins the shell (CONTRACT.md) with its rows under 관리, its choices under +, the openers other screens use,
// and the first run.

import { registerAdd, registerManage, registerOpen, registerStart } from '../shell.js';
import { store } from '../store.js';
import { openBackup, openChangelog, openStartOver } from './backup.js';
import { openCategories, openCategoryEditor, openSubEditor } from './categories.js';
import { openLife, openLifeEditor } from './life.js';
import { openProject, openProjectEditor, openProjects } from './projects.js';
import { openRoutineEditor, openRoutines } from './routines.js';
import { renderStart } from './start.js';
import { openTask, openTaskEditor, openTasks } from './tasks.js';

document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL('./manage.css?v=20261208-guide-dock', import.meta.url).href }));

registerManage({ id: 'categories', title: '카테고리', order: 20, open: openCategories });
registerManage({ id: 'projects', title: '프로젝트', order: 30, open: openProjects });
registerManage({ id: 'tasks', title: '할 일', order: 40, open: openTasks });
registerManage({ id: 'routines', title: '루틴', order: 50, open: openRoutines });
registerManage({ id: 'life', title: '보호 일정', order: 60, open: openLife });
registerManage({ id: 'backup', title: '백업', order: 80, open: openBackup });
registerManage({ id: 'changelog', title: '변경 기록', order: 90, open: openChangelog });
registerManage({ id: 'startOver', title: '초기화', order: 100, open: openStartOver });

registerAdd({ id: 'task', title: '할 일', detail: '한 번 하면 끝나는 일', icon: 'task', order: 30, open: (onBack) => openTaskEditor({ onBack }) });
registerAdd({ id: 'project', title: '프로젝트', detail: '끝이 있는 큰 일', icon: 'project', order: 40, open: (onBack) => openProjectEditor(null, { onBack }) });
registerAdd({ id: 'routine', title: '루틴', detail: '꾸준히 계속하고 싶은 것', icon: 'routine', order: 50, open: (onBack) => openRoutineEditor(null, { onBack }) });
registerAdd({ id: 'life', title: '보호 일정', detail: '수면, 수업, 식사처럼 늘 지키는 시간', icon: 'shield', order: 60, open: (onBack) => openLifeEditor(null, { onBack }) });

// By id the item's own screen opens; with none, a new one.
registerOpen('task', (id) => (id && store.find('tasks', id) ? openTask(id) : openTaskEditor()));
registerOpen('project', (id) => (id && store.find('projects', id) ? openProject(id) : openProjectEditor()));
registerOpen('routine', (id) => openRoutineEditor(id ? store.find('routines', id) ?? null : null));
registerOpen('life', (id) => {
  const life = store.find('life', id);
  if (life) openLifeEditor(life);
});
registerOpen('category', (id) => {
  const c = id ? store.find('categories', id) : null;
  if (c?.parent) openSubEditor(c);
  else openCategoryEditor(c ?? null);
});

registerStart({ render: renderStart });
