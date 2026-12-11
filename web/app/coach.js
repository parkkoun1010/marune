import { button, closeAllSheets, h } from './ui.js';

const stages = [
  { id: 'usualWeek', title: '평소 시간표 열기', hint: '여기서 매주 반복할 시간표를 만들어요.',
    instruction: '수면이나 수업처럼 먼저 지킬 시간부터 정해 주세요.', next: '보호 일정으로' },
  { id: 'life', title: '보호 일정 등록', hint: '수면, 식사, 수업처럼 지킬 시간을 비워 둬요.',
    instruction: '추가 버튼에서 지킬 시간을 하나 등록해 주세요.', saved: '보호 일정을 저장했어요.', next: '카테고리로' },
  { id: 'categories', title: '카테고리 추가', hint: '공부나 운동처럼 일정의 성격에 따라 묶어요.',
    instruction: '카테고리를 추가하고 이름과 색을 골라 주세요.', saved: '카테고리를 저장했어요.', next: '프로젝트로' },
  { id: 'projects', title: '프로젝트 추가', hint: '팀 발표처럼 목표와 마감이 있는 일을 묶어요.',
    instruction: '프로젝트 이름을 적어 주세요. 마감이 있으면 함께 정해 주세요.', saved: '프로젝트를 저장했어요.', next: '루틴으로' },
  { id: 'routines', title: '루틴 추가', hint: '운동이나 독서처럼 반복할 활동을 적어요.',
    instruction: '한 번에 쓸 시간과 일주일에 할 횟수를 정해 주세요.', saved: '루틴을 저장했어요.', next: '시간표에 배치' },
  { id: 'usualWeek', title: '시간표에 활동 배치', hint: '만들어 둔 프로젝트나 루틴에 시간을 잡아요.',
    instruction: '시간 칸 추가에서 프로젝트나 루틴을 골라 주세요.', next: '안내 마치기' },
];

const progressKey = (scope) => `marune.app.setupCoach:${scope}`;
const completionKey = (scope) => `marune.app.setupCoachDone:${scope}`;
const pauseKey = (scope) => `marune.app.setupCoachPaused:${scope}`;

export function pausedSetupGuide(scope) {
  try {
    const pause = JSON.parse(localStorage.getItem(pauseKey(scope)));
    return pause && Number.isInteger(pause.index) && stages[pause.index] && ['manage', 'drawer', 'step'].includes(pause.surface) ? pause : null;
  } catch { return null; }
}

export function rememberFirstUseComplete(scope) {
  try { localStorage.setItem(completionKey(scope), '1'); } catch { /* The guide can still be closed in this tab. */ }
  try { localStorage.removeItem(pauseKey(scope)); } catch { /* No persisted pause. */ }
  try { sessionStorage.removeItem(progressKey(scope)); } catch { /* No persisted progress. */ }
}

export function showFirstUseCoach({ fresh, resume = null, scope, manage, openDrawer, onFinish }) {
  const key = progressKey(scope);
  let index = resume?.index ?? 0;
  if (!fresh && !resume) {
    try {
      const saved = sessionStorage.getItem(key);
      if (saved !== null && stages[Number(saved)]) index = Number(saved);
      else if (localStorage.getItem(completionKey(scope))) return null;
    } catch { /* Start the guide without restoring its progress. */ }
  }

  let drawer;
  let target;
  let guideBanner;
  let findInlineTarget;
  let savedStep = resume?.stepSaved || resume?.lifeSaved ? index : null;
  let ended = false;
  const locked = new Set();
  const listeners = new AbortController();
  const progress = h('p', { class: 'app-coach__progress' });
  const cue = h('strong', { class: 'app-coach__cue', 'aria-hidden': 'true' }, '클릭!');
  const heading = h('h2');
  const copy = h('p', { class: 'app-coach__copy', id: 'app-coach-copy' });
  const spot = h('div', { class: 'app-coach__spot', 'aria-hidden': 'true' });
  const skip = button('안내 건너뛰기', () => finish({ dismissed: true }), { kind: 'plain', small: true });
  const card = h('section', { class: 'app-coach__card' }, progress, heading, copy, h('div', { class: 'app-coach__actions' }, skip));
  const overlay = h('div', { class: 'app-coach', role: 'region', 'aria-label': '첫 시간표 안내' }, spot, card);
  const sizes = new ResizeObserver(place);
  const inlineChanges = new MutationObserver(() => {
    lockOutsideStep();
    place();
  });
  sizes.observe(card);
  sizes.observe(overlay);

  function remember() {
    try { sessionStorage.setItem(key, String(index)); } catch { /* Continue in this tab. */ }
  }

  function place() {
    const control = target ?? findInlineTarget?.();
    if (!control || control.closest('[inert]')) { cue.hidden = true; return; }
    const controlRect = control.getBoundingClientRect();
    const bounds = target ? overlay.getBoundingClientRect() : null;
    const rect = bounds ? new DOMRect(controlRect.x - bounds.x, controlRect.y - bounds.y, controlRect.width, controlRect.height) : controlRect;
    const width = bounds?.width ?? document.documentElement.clientWidth;
    const height = bounds?.height ?? window.innerHeight;
    const edge = 12;
    const gap = 12;
    const cueSide = placeCue(control, rect, width, height, edge, gap);
    if (!target) return;
    const left = Math.min(Math.max(edge, rect.left + (rect.width - card.offsetWidth) / 2), width - card.offsetWidth - edge);
    const aboveGap = gap + (cueSide === 'above' ? cue.offsetHeight + gap : 0);
    const belowGap = gap + (cueSide === 'below' ? cue.offsetHeight + gap : 0);
    const above = rect.top - aboveGap - edge;
    const below = height - rect.bottom - belowGap - edge;
    const useBelow = below >= card.scrollHeight + 2 || below >= above;
    card.style.maxHeight = `${Math.max(0, useBelow ? below : above)}px`;
    card.style.left = `${left}px`;
    card.style.top = `${useBelow ? Math.max(edge, rect.bottom + belowGap) : Math.max(edge, rect.top - aboveGap - card.offsetHeight)}px`;
    spot.style.left = `${rect.left - 3}px`;
    spot.style.top = `${rect.top - 3}px`;
    spot.style.width = `${rect.width + 6}px`;
    spot.style.height = `${rect.height + 6}px`;
    spot.style.borderRadius = getComputedStyle(target).borderRadius;
  }

  function placeCue(control, rect, width, height, edge, gap) {
    cue.hidden = rect.bottom <= 0 || rect.top >= height || rect.width === 0;
    if (cue.hidden) return null;
    const x = rect.left + rect.width / 2;
    const y = rect.top + rect.height / 2;
    const w = cue.offsetWidth;
    const h = cue.offsetHeight;
    const clamp = (n, min, max) => Math.min(Math.max(n, min), max);
    const anchorX = clamp(x - w / 2, edge, width - w - edge);
    const anchorY = clamp(y - h / 2, 3, height - h - 3);
    const positions = {
      right: [rect.right + gap, anchorY], left: [rect.left - w - gap, anchorY],
      below: [anchorX, rect.bottom + gap], above: [anchorX, rect.top - h - gap],
    };
    const inlineAction = control.closest('.app-coach__screen .app-coach__actions');
    const order = inlineAction ? ['below', 'above'] : ['right', 'left', 'above', 'below'];
    const neighbors = target ? [] : stepControls().filter((item) => item !== control).map((item) => item.getBoundingClientRect());
    const side = order.find((name) => {
      const [left, top] = positions[name];
      return left >= edge && left + w <= width - edge && top >= 3 && top + h <= height - 3
        && !neighbors.some((other) => other.left < left + w && other.right > left && other.top < top + h && other.bottom > top);
    });
    if (!side) { cue.hidden = true; return null; }
    const [left, top] = positions[side];
    cue.dataset.side = side;
    cue.style.left = `${left}px`;
    cue.style.top = `${top}px`;
    return side;
  }

  function clearSpot() {
    unlockStep();
    if (target) {
      const ids = (target.getAttribute('aria-describedby') ?? '').split(/\s+/).filter((id) => id && id !== copy.id);
      if (ids.length) target.setAttribute('aria-describedby', ids.join(' '));
      else target.removeAttribute('aria-describedby');
      sizes.unobserve(target);
      target = null;
    }
    overlay.remove();
    clearInlineCue();
    document.body.classList.remove('has-app-coach');
  }

  function clearInlineCue() {
    cue.remove();
    findInlineTarget = undefined;
    inlineChanges.disconnect();
  }

  function stepControls() {
    if (target && !target.closest('[inert]')) return [target, skip];
    if (!guideBanner || guideBanner.closest('[inert]')) return [];
    const body = guideBanner.nextElementSibling;
    const ownActions = ['life', 'categories'].includes(stages[index].id);
    const selector = ownActions ? 'button' : '[data-coach-target]';
    const footer = body.nextElementSibling;
    // A list whose + is in its toolbar (관리 › 프로젝트, as iOS) offers that + as the step's action.
    const bar = guideBanner.parentElement.querySelector(':scope > .management-toolbar');
    return [...guideBanner.querySelectorAll('button'), ...(bar ? bar.querySelectorAll('[data-coach-target]') : []),
      ...body.querySelectorAll(selector), ...(footer?.matches('.m-dock') ? footer.querySelectorAll(selector) : [])];
  }

  function unlockStep() {
    for (const element of locked) element.inert = false;
    locked.clear();
  }

  function lockOutsideStep() {
    unlockStep();
    const controls = stepControls();
    if (!controls.length) return;
    const scope = target === manage ? document.getElementById('app') : target?.closest('.sheet') ?? guideBanner.parentElement;
    const keep = [target, overlay, guideBanner, cue, ...controls].filter(Boolean);
    function lockSiblings(parent) {
      for (const child of parent.children) {
        if (keep.includes(child) || child.inert) continue;
        if (keep.some((node) => child.contains(node))) lockSiblings(child);
        else { child.inert = true; locked.add(child); }
      }
    }
    lockSiblings(scope);
  }

  function highlight(control, host, title, hint) {
    clearSpot();
    target = control;
    progress.textContent = control === manage ? '안내 시작' : '메뉴에서 선택';
    heading.textContent = title;
    copy.textContent = hint;
    const existing = target.getAttribute('aria-describedby');
    target.setAttribute('aria-describedby', [existing, copy.id].filter(Boolean).join(' '));
    document.body.classList.add('has-app-coach');
    host.append(overlay);
    overlay.append(cue);
    lockOutsideStep();
    card.style.maxHeight = '';
    // Focus after the sheet has restored its opener, so the actual highlighted button takes keyboard input.
    requestAnimationFrame(() => {
      if (target !== control) return;
      target.scrollIntoView({ block: 'nearest', inline: 'nearest' });
      target.focus({ preventScroll: true });
      place();
    });
    sizes.observe(target);
    place();
  }

  function showManage() {
    highlight(manage, document.body, '관리 메뉴 열기', '왼쪽 위 관리 버튼을 눌러 주세요.');
  }

  function showDrawer() {
    const stage = stages[index];
    const row = drawer.body.querySelector(`[data-manage-entry="${stage.id}"]`);
    if (row) highlight(row, drawer.body.parentElement, stage.title, stage.hint);
    else finish();
    return row;
  }

  function openManage(enterStep = false) {
    drawer = openDrawer({
      onClose: () => {
        drawer = undefined;
        if (!ended) showManage();
      },
      onSelect: select,
    });
    const row = showDrawer();
    if (enterStep) row?.click();
  }

  function select(entry) {
    if (ended) { entry.open(); return; }
    const stage = stages[index];
    if (entry.id !== stage.id) return;
    clearSpot();
    const last = index === stages.length - 1;
    const protectFirst = stage.id === 'life' && savedStep !== index;
    const title = h('h3', { tabindex: '-1' }, stage.title);
    const instruction = h('p', { class: 'app-coach__copy', id: protectFirst ? 'app-coach-life-copy' : null },
      savedStep === index ? stage.saved : stage.instruction);
    const advance = button(protectFirst ? '나중에 추가' : stage.next, () => {
      if (last) {
        finish();
        return;
      }
      index += 1;
      remember();
      sheet.close({ immediate: true });
    }, { kind: protectFirst ? 'plain' : 'primary', small: true });
    const banner = h('section', { class: 'app-coach__screen', 'aria-label': '첫 시간표 안내', 'data-awaiting-life': protectFirst },
      h('p', { class: 'app-coach__progress' }, `${index + 1} / ${stages.length}`),
      title, instruction,
      h('div', { class: 'app-coach__actions' },
        button('안내 건너뛰기', () => finish({ dismissed: true }), { kind: 'plain', small: true }), advance));
    const sheet = entry.open({
      showAddSlot: last,
      onClose: () => {
        unlockStep();
        guideBanner = undefined;
        clearInlineCue();
        if (!ended && drawer) showDrawer();
      },
      onAddSaved: stage.saved ? () => {
        if (!banner.isConnected || savedStep === index) return;
        savedStep = index;
        banner.removeAttribute('data-awaiting-life');
        instruction.textContent = stage.saved;
        advance.textContent = stage.next;
        advance.classList.replace('btn--plain', 'btn--primary');
        advance.focus({ preventScroll: true });
        place();
      } : null,
    });
    guideBanner = banner;
    sheet.body.before(banner);
    const panel = sheet.body.parentElement;
    findInlineTarget = () => {
      if (savedStep === index) return advance;
      return panel.querySelector('[data-life-add], [data-coach-target]') ?? advance;
    };
    panel.append(cue);
    inlineChanges.observe(panel, { attributes: true, attributeFilter: ['inert'] });
    inlineChanges.observe(sheet.body, { childList: true, subtree: true });
    panel.addEventListener('animationend', place, { once: true });
    lockOutsideStep();
    place();
    const add = protectFirst && panel.querySelector('[data-life-add]');
    if (add) {
      add.setAttribute('aria-describedby', instruction.id);
      add.focus({ preventScroll: true });
    } else title.focus({ preventScroll: true });
  }

  function finish({ dismissed = false } = {}) {
    ended = true;
    const surface = guideBanner ? 'step' : drawer ? 'drawer' : 'manage';
    const stepSaved = savedStep === index;
    clearSpot();
    guideBanner?.remove();
    listeners.abort();
    sizes.disconnect();
    rememberFirstUseComplete(scope);
    if (dismissed) {
      try { localStorage.setItem(pauseKey(scope), JSON.stringify({ index, surface, stepSaved })); } catch { /* Continue without a saved pause. */ }
    }
    closeAllSheets();
    manage.focus({ preventScroll: true });
    onFinish({ dismissed });
  }

  document.addEventListener('keydown', (event) => {
    const controls = stepControls();
    if (!controls.length || !['Tab', 'Escape'].includes(event.key)) return;
    event.preventDefault();
    event.stopPropagation();
    if (event.key === 'Escape') finish({ dismissed: true });
    else {
      const index = controls.indexOf(document.activeElement);
      const next = event.shiftKey ? (index <= 0 ? controls.length - 1 : index - 1) : (index + 1) % controls.length;
      controls[next].focus();
    }
  }, { capture: true, signal: listeners.signal });
  function ignoreOutsideStep(event) {
    const controls = stepControls();
    if (!controls.length || controls.some((control) => control.contains(event.target))) return;
    event.preventDefault();
    event.stopPropagation();
  }
  for (const type of ['pointerdown', 'click']) {
    document.addEventListener(type, ignoreOutsideStep, { capture: true, signal: listeners.signal });
  }
  window.addEventListener('resize', place, { signal: listeners.signal });
  window.addEventListener('scroll', place, { passive: true, capture: true, signal: listeners.signal });
  window.visualViewport?.addEventListener('resize', place, { signal: listeners.signal });
  window.visualViewport?.addEventListener('scroll', place, { signal: listeners.signal });
  remember();
  if (resume && resume.surface !== 'manage') openManage(resume.surface === 'step');
  else showManage();
  return { openManage };
}
