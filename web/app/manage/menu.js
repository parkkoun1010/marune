import { h, openSheet, svg } from '../ui.js';

const sections = [
  ['시간표', [
    ['usualWeek', 'timeline', '매주 반복할 시간표를 만들어요.'],
  ]],
  ['분류', [
    ['categories', 'categories', '일정들을 분류하여 같은 색과 카테고리로 묶어요.'],
    ['life', 'shield', '수면과 식사 등 일상생활에서 지켜야 할 시간을 유지해요.'],
    ['projects', 'project', '한 목표에 마감을 정하고 일정 기간 동안 필요한 일들을 묶어서 관리해요.'],
    ['tasks', 'list', '달성 조건이 있는 기간이 비교적 짧은 일들을 관리해요.'],
    ['routines', 'routine', '반복적으로 유지할 습관이나 루틴을 관리해요.'],
  ]],
  ['백업과 기록', [
    ['backup', 'download', '백업 파일을 저장하고 불러와요.'],
    ['changelog', 'history', '일정과 기록을 언제 바꿨는지 확인해요.'],
  ]],
  ['웹 설정', [
    ['account', 'account', '구글 계정에 로그인하여 시간표를 저장해요.'],
    ['startOver', 'undo', '이 브라우저의 시간표와 실행 기록을 초기화해요.'],
  ]],
];

export function openManagementMenu(entries, navigation, { onClose = null, onSelect = (entry) => entry.open() } = {}) {
  const available = new Map(entries.map((entry) => [entry.id, entry]));
  const listed = new Set(sections.flatMap(([, items]) => items.map(([id]) => id)));
  return openSheet({ title: '관리', management: navigation, onClose, render(body) {
    function group(title, items) {
      const rows = items.filter(([id]) => available.has(id)).map(([id, icon, detail]) => {
        const entry = available.get(id);
        const description = `manage-detail-${id}`;
        return h('button', {
          type: 'button', class: `manage-menu__row${id === 'startOver' ? ' manage-menu__row--reset' : ''}`,
          onclick: () => onSelect(entry), 'aria-label': entry.title,
          'aria-describedby': detail ? description : null, data: { manageEntry: id },
        }, h('span', { class: 'manage-menu__icon' }, svg(icon, 19)),
        h('span', { class: 'manage-menu__text' }, h('span', { class: 'manage-menu__label' }, entry.title),
          detail ? h('span', { class: 'manage-menu__description', id: description }, detail) : null), svg('next', 15));
      });
      if (rows.length) body.append(h('section', { class: 'manage-menu__group', 'aria-label': title },
        h('h3', { class: 'manage-menu__group-title' }, title),
        h('div', { class: 'manage-menu__rows' }, rows)));
    }

    sections.forEach(([title, items]) => group(title, items));
    group('기타', entries.filter(({ id }) => !listed.has(id)).map(({ id }) => [id, 'gear']));
  } });
}
