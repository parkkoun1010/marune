// Wires the page: app screens, the replanning demo, feedback, the beta sign-up, and the funnel events.

import { AWAKE } from '../engine/usual-week-engine.js';
import { DAY_NAMES, QUICK_EVENTS } from '../demo/preset.js?v=20261207-university-task';
import { clock, dueText, duration, hours, makeReport } from '../demo/report.js';
import { readWeek } from '../demo/week.js?v=20261207-university-task';
import { siteFunnel } from './funnel.js?v=20261208-web-cta';
import { bindLaunchSignup } from './launch-notice.js';
import { SCREENS } from './screens.js?v=20261208-usual-term';
import { barRow, drawnBlocks, el, ghostBlocks, proposalBlocks, renderWeek } from './week-view.js?v=20261208-usual-term';

const $ = (id) => document.getElementById(id);

const funnel = siteFunnel();
window.marune = { events: funnel.events, sends: funnel.sends };
funnel.track('visit');
for (const link of document.querySelectorAll('[data-web-app-link]')) {
  link.addEventListener('click', () => funnel.track('web_app_click'));
}

// Keep the calendar and scrolled-to controls below the titles, including when text wraps.
const siteBar = document.querySelector('.top');
const sectionTitles = [...document.querySelectorAll('.section-title')];
const stickySizes = new ResizeObserver((entries) => {
  for (const { target } of entries) {
    if (target === siteBar) {
      document.documentElement.style.setProperty('--site-bar-height', `${target.offsetHeight}px`);
    } else if (target.classList.contains('section-title')) {
      target.parentElement.style.setProperty('--section-title-height', `${target.offsetHeight}px`);
    }
  }
  updateLandingScroll();
});
stickySizes.observe(siteBar);
for (const title of sectionTitles) {
  stickySizes.observe(title);
  stickySizes.observe(title.nextElementSibling);
}

const heroIru = document.querySelector('.hero__iru');
const iruMotion = matchMedia('(prefers-reduced-motion: no-preference)');
let scrollFrame = 0;
function updateLandingScroll() {
  if (scrollFrame) return;
  scrollFrame = requestAnimationFrame(() => {
    scrollFrame = 0;
    const barBottom = siteBar.offsetHeight;
    // Clip content passing behind the transparent sticky title.
    const clips = sectionTitles.map((title) => {
      const body = title.nextElementSibling;
      const bottom = title.getBoundingClientRect().bottom;
      const overlap = bottom > barBottom ? bottom - body.getBoundingClientRect().top : 0;
      return { body, clip: overlap > 0 ? `${overlap}px` : '' };
    });
    for (const { body, clip } of clips) {
      if (body.style.getPropertyValue('--section-clip-top') !== clip) {
        body.style.setProperty('--section-clip-top', clip);
      }
    }
    // Scale the artwork inside its reserved space so the heading does not shift.
    if (iruMotion.matches) {
      const progress = Math.max(0, Math.min(scrollY / 88, 1));
      heroIru.style.setProperty('--iru-scale', String(1 - progress * 3 / 7));
    }
  });
}
addEventListener('scroll', updateLandingScroll, { passive: true });
addEventListener('pageshow', updateLandingScroll);
iruMotion.addEventListener('change', updateLandingScroll);
updateLandingScroll();

// ---- Korean particles: 받침 decides 과/와, 을/를, 이/가.
function closes(word) {
  const code = String(word).trim().slice(-1).charCodeAt(0);
  return code >= 0xac00 && code <= 0xd7a3 ? (code - 0xac00) % 28 : -1;
}
const gwa = (w) => (closes(w) > 0 ? '과' : '와');
const eul = (w) => (closes(w) > 0 ? '을' : '를');
const iga = (w) => (closes(w) > 0 ? '이' : '가');

// ---- app screens
for (const shot of SCREENS) {
  const li = el('li');
  const fig = el('figure');
  fig.style.margin = '0';
  const phone = el('div', 'phone');
  if (shot.src) {
    const img = el('img');
    img.src = shot.src;
    img.width = shot.width;
    img.height = shot.height;
    img.loading = 'lazy';
    img.alt = shot.caption;
    phone.append(img);
  } else {
    const wait = el('div', 'phone__wait');
    const icon = el('img');
    icon.src = 'assets/icon.png';
    icon.alt = '';
    wait.append(icon, el('p', null, '화면 준비 중'));
    phone.append(wait);
  }
  fig.append(phone, el('figcaption', null, shot.caption));
  li.append(fig);
  $('screens').append(li);
}

// ---- the demo
const usualRead = readWeek(null);
const usualReport = makeReport(usualRead);
const legend = $('legend');
for (const c of usualRead.categories) {
  const li = el('li');
  const swatch = el('i');
  swatch.style.background = c.color;
  li.append(swatch, document.createTextNode(c.name));
  legend.append(li);
}
const restLegend = el('li');
const restSwatch = el('i');
restSwatch.style.cssText = 'border:1px solid rgba(97,209,168,.6);background:rgba(97,209,168,.12)';
restLegend.append(restSwatch, document.createTextNode('꼭 쉬는 시간'));
legend.append(restLegend);

function showUsual() {
  $('week-title').textContent = '평소 시간표';
  renderWeek($('week'), drawnBlocks(usualRead.blocks, usualRead), { label: '학생의 예시 시간표. 평일 수업, 과제, 팀 프로젝트, 저녁 운동과 취미.' });
  $('week-note').textContent = `한 주 기준 ${usualReport.bars.map((b) => `${b.name} ${hours(b.usual)}시간`).join(', ')}, 자유 시간 ${hours(usualReport.free.usual)}시간`;
}
showUsual();
let drawnWidth = innerWidth;
addEventListener('resize', () => {
  if (innerWidth === drawnWidth) return; // a phone's toolbar changes only the height
  drawnWidth = innerWidth;
  if (current) drawCurrent(); else showUsual();
});

// Form: 15-minute times, as the app's pickers offer them.
const daySel = $('ev-day'), startSel = $('ev-start'), endSel = $('ev-end'), nameIn = $('ev-name');
DAY_NAMES.forEach((name, d) => daySel.append(new Option(name, String(d))));
for (let m = 0; m < 1440; m += 15) startSel.append(new Option(clock(m), String(m)));
for (let m = 15; m <= 1440; m += 15) endSel.append(new Option(clock(m), String(m)));
daySel.value = '2'; startSel.value = String(18 * 60); endSel.value = String(21 * 60);

const eventTabs = [$('example-tab'), $('custom-tab')];
function selectEventTab(tab) {
  for (const option of eventTabs) {
    const selected = option === tab;
    option.tabIndex = selected ? 0 : -1;
    option.setAttribute('aria-selected', String(selected));
    $(option.getAttribute('aria-controls')).hidden = !selected;
  }
}
for (const tab of eventTabs) {
  tab.addEventListener('click', () => selectEventTab(tab));
  tab.addEventListener('keydown', (event) => {
    let next;
    if (event.key === 'Home') next = eventTabs[0];
    else if (event.key === 'End') next = eventTabs.at(-1);
    else if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') next = eventTabs.find((option) => option !== tab);
    else return;
    event.preventDefault();
    selectEventTab(next);
    next.focus();
  });
}

for (const q of QUICK_EVENTS) {
  const b = el('button', 'quick__btn');
  b.type = 'button';
  b.setAttribute('aria-pressed', 'false');
  b.dataset.id = q.id;
  b.append(el('b', null, q.title), el('span', null, `${DAY_NAMES[q.day]} ${clock(q.start)}~${clock(q.end)}`));
  b.addEventListener('click', () => compute(q.id, q));
  $('quick').append(b);
}
$('event-form').addEventListener('submit', (e) => {
  e.preventDefault();
  if ($('custom-panel').hidden) return;
  const ev = {
    day: Number(daySel.value), start: Number(startSel.value), end: Number(endSel.value),
    title: nameIn.value.trim().slice(0, 20) || '새 일정',
  };
  if (ev.end <= ev.start) {
    const err = $('ev-error');
    err.textContent = '종료 시간이 시작 시간보다 늦어야 합니다.';
    err.hidden = false;
    endSel.focus();
    return;
  }
  $('ev-error').hidden = true;
  compute('custom', ev);
});

let current = null; // { read, report, decided }
let demoRevision = 0;
const changeVisibility = new IntersectionObserver((entries) => {
  for (const { target, intersectionRatio } of entries) {
    if (intersectionRatio < 0.5 || target.dataset.demoHighlight !== 'pending') continue;
    changeVisibility.unobserve(target);
    target.dataset.demoHighlight = 'active';
    const revision = demoRevision;
    setTimeout(() => { if (revision === demoRevision) delete target.dataset.demoHighlight; }, 1400);
  }
}, { threshold: 0.5 });

function demoItems() {
  const items = document.querySelectorAll('#sheet .sheet__lead:not(.visually-hidden), #sheet .card > *, #sheet-details > .sheet__note, #week [data-week-change]');
  return [...items].map((node) => {
    const group = node.closest('.sec')?.querySelector('h4').textContent ?? '';
    const key = node.dataset.weekChange ?? JSON.stringify([group, node.getAttribute('aria-label') ?? node.textContent]);
    return [node, key];
  });
}

function updateDemoView() {
  const previous = new Set(demoItems().map(([, key]) => key));
  demoRevision += 1;
  changeVisibility.disconnect();
  changeVisibility.takeRecords();
  delete $('demo-result-title').dataset.demoHighlight;
  drawCurrent();
  renderSheet();
  for (const [node, key] of demoItems()) {
    if (previous.has(key)) continue;
    node.dataset.demoHighlight = 'pending';
    changeVisibility.observe(node);
  }
  $('demo-result-status').textContent = $('demo-result-title').textContent;
}

function compute(preset, ev) {
  for (const b of $('quick').children) b.setAttribute('aria-pressed', String(b.dataset.id === preset));
  funnel.track('demo_start', { preset });
  const read = readWeek(ev);
  const report = makeReport(read);
  current = { read, report, decided: false };
  updateDemoView();
  funnel.track('proposal_view', { changes: report.changes.length });
  $('after').hidden = true;
}

function drawCurrent() {
  const { read, report, decided } = current;
  const ev = read.event;
  const fromHour = Math.min(7, Math.floor(ev.start / 60));
  if (decided) {
    $('week-title').textContent = report.changes.length ? '바꾼 주' : `${ev.title}${eul(ev.title)} 넣은 주`;
    renderWeek($('week'), drawnBlocks(report.after, read, { applied: true }), { fromHour, hitDay: ev.day, label: '제안을 적용한 이번 주' });
    $('week-note').textContent = report.changes.length ? '보라색 테두리로 표시한 계획은 이번에 추가한 시간' : '';
  } else {
    $('week-title').textContent = `${ev.title}${eul(ev.title)} 넣은 주`;
    renderWeek($('week'), [...drawnBlocks(report.before, read), ...ghostBlocks(read), ...proposalBlocks(report, read)],
      { fromHour, hitDay: ev.day, label: `${DAY_NAMES[ev.day]} ${ev.title}${iga(ev.title)} 들어간 이번 주와 제안` });
    $('week-note').textContent = [read.pushedOut.length ? '점선 테두리는 빠진 계획' : '', report.changes.length ? '보라색 점선은 조정안' : '']
      .filter(Boolean).join(', ');
  }
}

function section(title, ...children) {
  const sec = el('section', 'sec');
  sec.append(el('h4', null, title));
  const card = el('div', 'card');
  card.append(...children);
  sec.append(card);
  return sec;
}

function rowNode({ title, time, status, statusClass, detail }) {
  const row = el('div', 'row');
  const top = el('div', 'row__top');
  top.append(el('span', 'row__title', title));
  if (time) top.append(el('span', 'row__time', time));
  row.append(top);
  if (status) row.append(el('span', `row__status ${statusClass ?? ''}`, status));
  if (detail) row.append(el('span', 'row__detail', detail));
  return row;
}

function changeNode(change, applied) {
  const node = el('div', `change${applied ? ' is-applied' : ''}`);
  node.append(el('span', 'change__mark'));
  const text = el('div', 'row');
  text.append(el('span', 'row__title', change.title), el('span', 'row__detail', change.detail));
  node.append(text);
  return node;
}

const STATUS = {
  met: () => ['마감 전 시간 확보', ''],
  metByChanges: (_, decided) => [decided ? '마감 전 시간 확보' : '조정안으로 시간 확보 가능', 'is-lavender'],
  short: (row) => [`${duration(row.short)} 부족`, 'is-amber'],
  unchecked: () => ['시간 미확인', 'is-amber'],
};

function renderSheet() {
  const { read, report, decided } = current ?? { read: usualRead, report: usualReport, decided: false };
  const ev = read.event;
  const details = $('sheet-details');
  details.replaceChildren();
  $('sheet').dataset.state = decided ? 'applied' : ev ? 'proposal' : 'usual';
  const n = read.pushedOut.length;
  let lead = '일정 변경 결과';
  if (decided) lead = report.changes.length ? `조정안 ${report.changes.length}개 적용 완료` : '조정 없이 일정 확인 완료';
  else if (ev) lead = `${DAY_NAMES[ev.day]} ${ev.title}${gwa(ev.title)} 겹친 계획 ${n ? `${n}개` : '없음'}`;
  $('demo-result-title').textContent = lead;
  $('demo-result-title').classList.toggle('visually-hidden', !ev);

  if (ev && !decided) {
    const notes = [];
    const life = [...new Set(read.lifeOverlap)];
    if (life.length) notes.push(`겹치는 보호 일정은 ${life.join(', ')}입니다.`);
    if (ev.end <= AWAKE[0] || ev.start >= AWAKE[1]) notes.push(`조정안은 깨어 있는 시간(${clock(AWAKE[0])}–${clock(AWAKE[1])}) 안에서 계산합니다.`);
    for (const t of notes) details.append(el('p', 'sheet__note', t));
  }

  if (!decided) {
    const pushed = read.pushedOut.map((p) => rowNode({
      title: p.title, time: `(${DAY_NAMES[p.day][0]}) ${clock(p.start)}–${clock(p.end)}`,
    }));
    if (!pushed.length) pushed.push(el('p', 'sheet__note', '없음'));
    details.append(section('빠진 계획', ...pushed));
  }

  const deadlineChanges = report.changes.filter((c) => c.phase === 'deadline');
  const balance = report.changes.filter((c) => c.phase === 'balance');
  if (balance.length) {
    details.append(section(decided ? '반영한 계획' : '시간 조정안', ...balance.map((c) => changeNode(c, decided))));
  } else if (!decided) {
    const note = !ev ? '일정을 추가하면 여기에 표시됩니다.' : deadlineChanges.length ? '마감 항목에 조정안 표시' : '옮길 계획 없음';
    details.append(section('시간 조정안', el('p', 'sheet__note', note)));
  }
  if (report.deadlines.length) {
    const rows = report.deadlines.map((row) => {
      const [status, cls] = STATUS[row.status](row, decided);
      return rowNode({ title: row.title, time: dueText(row.due), status, statusClass: cls, detail: row.note });
    });
    details.append(section('마감', ...rows, ...deadlineChanges.map((c) => changeNode(c, decided))));
  }
  if (report.left.length) {
    details.append(section('이번 주에 남은 계획', ...report.left.map((l) => rowNode({ title: `${l.title} ${duration(l.minutes)}`, detail: l.reason }))));
  }
  const bars = [...report.bars, report.free].map((bar) => barRow(decided ? { ...bar, now: bar.after } : bar));
  details.append(section('평소 시간표와 이번 주 비교', ...bars));

  if (!ev) return;
  const decide = el('div', 'decide');
  if (!decided) {
    if (!report.changes.length) decide.append(el('p', 'sheet__note', '조정할 시간 없음'));
    const btn = el('button', `btn btn--wide ${report.changes.length ? 'btn--decide' : 'btn--quiet'}`, report.changes.length ? '이대로 바꾸기' : '그대로 두기');
    btn.type = 'button';
    btn.addEventListener('click', () => decideCurrent(btn), { once: true });
    decide.append(btn);
  } else {
    const again = el('button', 'btn btn--quiet btn--wide', '다른 일정 넣기');
    again.type = 'button';
    again.id = 'try-another-event';
    again.addEventListener('click', () => {
      $('event-form').scrollIntoView({ block: 'start' });
      eventTabs.find((tab) => tab.tabIndex === 0).focus({ preventScroll: true });
    });
    decide.append(again);
  }
  details.append(decide);
}
renderSheet();

function decideCurrent(btn) {
  if (current.decided) return;
  const moveFocus = document.activeElement === btn;
  current.decided = true;
  funnel.track('demo_complete', { changes: current.report.changes.length });
  updateDemoView();
  $('after').hidden = false;
  if (moveFocus) $('try-another-event').focus({ preventScroll: true });
}

// ---- feedback
$('feedback').addEventListener('submit', async (e) => {
  e.preventDefault();
  const choice = $('after').hidden ? null : new FormData(e.target).get('choice');
  const text = $('fb-text').value;
  const err = $('fb-error'), status = $('fb-status');
  if (!choice && !text.trim()) { err.textContent = '의견을 입력해 주세요.'; err.hidden = false; $('fb-text').focus(); return; }
  err.hidden = true;
  if (!funnel.sends) { status.textContent = '이 미리보기에서는 의견을 보낼 수 없습니다.'; status.className = 'status is-warn'; return; }
  $('fb-submit').disabled = true;
  status.textContent = '보내는 중…';
  status.className = 'status';
  const res = await funnel.feedback(choice ?? 'general', text);
  $('fb-submit').disabled = false;
  if (res.ok) { status.textContent = '의견을 보냈습니다.'; status.className = 'status is-ok'; e.target.reset(); }
  else { status.textContent = '보내지 못했습니다. 다시 시도해 주세요.'; status.className = 'status is-warn'; }
});

bindLaunchSignup($('beta-form'), funnel);
