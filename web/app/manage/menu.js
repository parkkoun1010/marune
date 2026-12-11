import { h, openSheet, svg } from '../ui.js';

// As iOS's 관리 (LifeStructureRootView): the first group has no header, and each row is an icon and a name (C1, C2).
const sections = [
  [null, [
    ['categories', 'categories'],
    ['life', 'shield'],
    // As iOS's 관리: 보통 주 (평소 시간표 on the web) is the third row, after 카테고리 and 보호 일정 (P52).
    ['usualWeek', 'timeline'],
    ['projects', 'project'],
    ['tasks', 'list'],
    ['routines', 'routine'],
  ]],
  ['캘린더', [
    ['alerts', 'bell'],
  ]],
  ['백업과 기록', [
    ['backup', 'download'],
    ['changelog', 'history'],
  ]],
  ['웹 설정', [
    ['account', 'account'],
    ['startOver', 'undo'],
  ]],
];

export function openManagementMenu(entries, navigation, { onClose = null, onSelect = (entry) => entry.open() } = {}) {
  const available = new Map(entries.map((entry) => [entry.id, entry]));
  const listed = new Set(sections.flatMap(([, items]) => items.map(([id]) => id)));
  return openSheet({ title: '관리', management: navigation, onClose, render(body) {
    function group(title, items) {
      const rows = items.filter(([id]) => available.has(id)).map(([id, icon]) => {
        const entry = available.get(id);
        return h('button', {
          type: 'button', class: `manage-menu__row${id === 'startOver' ? ' manage-menu__row--reset' : ''}`,
          onclick: () => onSelect(entry), 'aria-label': entry.title, data: { manageEntry: id },
        }, h('span', { class: 'manage-menu__icon' }, svg(icon, 19)),
        h('span', { class: 'manage-menu__text' }, h('span', { class: 'manage-menu__label' }, entry.title)), svg('next', 15));
      });
      if (rows.length) body.append(h('section', { class: 'manage-menu__group', 'aria-label': title },
        title ? h('h3', { class: 'manage-menu__group-title' }, title) : null,
        h('div', { class: 'manage-menu__rows' }, rows)));
    }

    sections.forEach(([title, items]) => group(title, items));
    group('기타', entries.filter(({ id }) => !listed.has(id)).map(({ id }) => [id, 'gear']));
  } });
}
