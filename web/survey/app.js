(() => {
  'use strict';
  const root = document.documentElement;
  root.classList.add('js');

  // Anonymous local preview records: no personal data, no free text, never transmitted.
  const KEY = 'marune_landing_preview_events';
  const ALLOWED = ['page_view', 'cta_click', 'reveal_view', 'situation_select', 'reveal_close', 'step_view'];
  const readList = () => {
    try {
      const list = JSON.parse(localStorage.getItem(KEY) || '[]');
      return Array.isArray(list) ? list : [];
    } catch (_) { return []; }
  };
  // QA and friend-shared views write nothing, so test visits never mix into these local records.
  const quiet = /[?&](qa|type)=/.test(location.search);
  function track(name, props) {
    if (quiet || !ALLOWED.includes(name)) return false;
    const evt = { name, t: new Date().toISOString(), ...(props || {}) };
    let saved = false;
    try {
      localStorage.setItem(KEY, JSON.stringify([...readList(), evt].slice(-200)));
      saved = true;
    } catch (_) { /* storage blocked or full: the page keeps working */ }
    window.dispatchEvent(new CustomEvent('marune:preview-event', { detail: evt }));
    return saved;
  }
  window.maruneLanding = {
    events: readList,
    clear: () => { try { localStorage.removeItem(KEY); return true; } catch (_) { return false; } },
  };
  track('page_view');

  const bar = document.getElementById('bar');
  const onScroll = () => bar.style.setProperty('--frost', Math.min(scrollY / 160, 1).toFixed(3));
  addEventListener('scroll', onScroll, { passive: true });
  onScroll();

  // example states
  const tabs = [...document.querySelectorAll('[role="tab"]')];
  const panels = [...document.querySelectorAll('[role="tabpanel"]')];
  function selectStep(n, focusTab, silent) {
    tabs.forEach((t) => {
      const on = Number(t.dataset.step) === n;
      t.setAttribute('aria-selected', String(on));
      t.tabIndex = on ? 0 : -1;
      if (on && focusTab) t.focus();
    });
    panels.forEach((p) => { p.hidden = Number(p.dataset.step) !== n; });
    if (!silent) track('step_view', { step: n });
  }
  selectStep(1, false, true);
  tabs.forEach((t, i) => {
    t.addEventListener('click', () => selectStep(Number(t.dataset.step)));
    t.addEventListener('keydown', (e) => {
      const k = e.key;
      if (!['ArrowDown', 'ArrowUp', 'ArrowRight', 'ArrowLeft', 'Home', 'End'].includes(k)) return;
      e.preventDefault();
      const next = k === 'Home' ? 0 : k === 'End' ? tabs.length - 1 : (i + (k === 'ArrowDown' || k === 'ArrowRight' ? 1 : -1) + tabs.length) % tabs.length;
      selectStep(Number(tabs[next].dataset.step), true);
    });
  });
  document.querySelectorAll('[data-goto]').forEach((b) =>
    b.addEventListener('click', () => selectStep(Number(b.dataset.goto), true)));
  document.querySelectorAll('[data-source="hero-example"]').forEach((a) =>
    a.addEventListener('click', () => track('cta_click', { source: 'hero-example' })));

  // situation dialog
  const dlg = document.getElementById('reveal');
  const form = document.getElementById('reveal-form');
  const stepAsk = document.getElementById('step-ask');
  const stepDone = document.getElementById('step-done');
  const askTitle = document.getElementById('ask-title');
  const doneTitle = document.getElementById('done-title');
  const doneDesc = document.getElementById('done-desc');
  const recordNote = document.getElementById('record-note');
  const choiceErr = document.getElementById('choice-err');
  const RESULTS = {
    time_slips: ['내 시간이 자꾸 밀려요', '변화 예시처럼, 급한 일이 생겨도 운동이나 취미, 자유시간 같은 자리를 먼저 지키는 쪽으로 옮길 수 있는 일을 찾는 모습을 만들고 있어요.'],
    replan_burden: ['계획을 다시 짜는 게 힘들어요', '일정이 바뀔 때 한 주를 혼자 다시 계산하는 대신, 조정안을 준비해 두고 바꿀지는 내가 확인하는 흐름을 만들고 있어요.'],
    work_lingers: ['쉬어도 일이 마음에 남아요', '지금 할 일과 나중에 다시 볼 일을 나누어 두고, 정해지지 않은 자유시간도 남길 수 있는 흐름을 만들고 있어요.'],
    not_needed: ['지금은 크게 필요하지 않아요', '그렇군요. 필요하지 않다는 답도 소중한 참고가 돼요. 변화 예시는 언제든 다시 볼 수 있어요.'],
  };
  let opener = null;
  let source = 'unknown';

  function showStep(which) {
    const ask = which === 'ask';
    stepAsk.hidden = !ask;
    stepDone.hidden = ask;
    const title = ask ? askTitle : doneTitle;
    dlg.setAttribute('aria-labelledby', title.id);
    if (ask) dlg.removeAttribute('aria-describedby');
    else dlg.setAttribute('aria-describedby', 'done-desc');
    title.focus();
  }
  function openReveal(from, src) {
    opener = from; source = src;
    form.reset();
    choiceErr.hidden = true;
    track('cta_click', { source });
    if (typeof dlg.showModal !== 'function') return;
    dlg.showModal();
    showStep('ask');
    track('reveal_view', { source });
  }
  function closeReveal(how) {
    if (dlg.open) { track('reveal_close', { how }); dlg.close(); }
  }
  document.querySelectorAll('[data-open-reveal]').forEach((b) =>
    b.addEventListener('click', () => openReveal(b, b.dataset.source || 'unknown')));
  dlg.addEventListener('close', () => {
    if (opener && document.contains(opener)) opener.focus();
  });
  dlg.addEventListener('keydown', (e) => {
    if (e.key !== 'Tab') return;
    const seq = [...dlg.querySelectorAll('button, input')].filter((el) => !el.closest('[hidden]') && !el.disabled && el.offsetParent !== null);
    if (!seq.length) return;
    const first = seq[0], last = seq[seq.length - 1];
    const a = document.activeElement;
    if (e.shiftKey && (a === first || !seq.includes(a))) { e.preventDefault(); last.focus(); }
    else if (!e.shiftKey && a === last) { e.preventDefault(); first.focus(); }
  });
  dlg.addEventListener('cancel', () => track('reveal_close', { how: 'escape' }));
  dlg.addEventListener('click', (e) => { if (e.target === dlg) closeReveal('backdrop'); });
  dlg.querySelectorAll('[data-close]').forEach((b) => b.addEventListener('click', () => closeReveal('button')));
  form.querySelectorAll('input[name="situation"]').forEach((r) =>
    r.addEventListener('change', () => { choiceErr.hidden = true; }));
  document.getElementById('again').addEventListener('click', () => { form.reset(); showStep('ask'); });

  form.addEventListener('submit', (e) => {
    e.preventDefault();
    const picked = form.querySelector('input[name="situation"]:checked');
    if (!picked) { choiceErr.hidden = false; return; }
    const [label, text] = RESULTS[picked.value];
    const saved = track('situation_select', { choice: picked.value, source });
    doneTitle.textContent = label;
    doneDesc.textContent = text;
    const failure = !quiet && !saved ? '이 브라우저에 기록하지 못했지만(저장소 사용 불가), 결과는 그대로 볼 수 있어요.' : '';
    recordNote.textContent = failure;
    recordNote.hidden = !failure;
    showStep('done');
  });
})();
