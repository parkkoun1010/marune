(() => {
  'use strict';
  const S = window.MaruneSurvey;
  const C = window.MaruneCharacters;
  if (!S || !C) return;

  const $ = (id) => document.getElementById(id);
  const root = document.documentElement;
  const mode = S.parseMode(location.search);
  const isQA = mode.qa;
  const endpointMeta = document.querySelector('meta[name="marune-collection-endpoint"]');
  const remote = S.resolveCollection(location.search, location, endpointMeta ? endpointMeta.content : '');
  const isTest = remote.isTest;
  const collector = remote.send && window.MaruneCollection ? window.MaruneCollection.create({ endpoint: endpointMeta.content }) : null;
  const MODE_NOTE = {
    qa: 'QA 모드라 답변은 이 브라우저의 QA 저장소에만 저장되고 서버로 보내지 않아요.',
    local: '로컬 미리보기라 답변은 이 브라우저에만 저장되고 서버로 보내지 않아요.',
    shared: '공유 링크로 연 화면이라 답변은 이 브라우저에만 저장되고 서버로 보내지 않아요.',
    no_endpoint: '서버 전송이 설정되지 않아 답변은 이 브라우저에만 저장돼요.',
  };
  const localWhy = collector ? null : (remote.why in MODE_NOTE ? remote.why : 'no_endpoint');

  let storage = null;
  try { storage = window.localStorage; storage.getItem('marune_probe'); } catch (_) { storage = null; }
  const store = S.createStore(storage, isTest);

  // ---- state ------------------------------------------------------------
  let answers = {};
  let currentId = 'q1';
  let responseId = null;
  let introEarly = false;
  let introOpen = false;
  let resultShown = false;
  let completing = false;
  let sharedView = !!mode.sharedType;
  let current = null; // { slug, tags, fallback }

  const scrollTo = (el) => el.scrollIntoView({ block: 'start' });
  const show = (el, on) => { el.hidden = !on; };
  const say = (el, text) => { el.textContent = ''; setTimeout(() => { el.textContent = text; }, 30); };

  function log(name, props) {
    if (sharedView) return; // friend-shared sample view stores nothing
    const rec = S.buildEventRecord(name, { surveyResponseId: responseId, isTest, props });
    if (rec) {
      store.appendEvent(rec);
      if (collector) collector.queueEvent(rec);
    }
  }

  const entryNoteMode = localWhy === 'shared' ? null : localWhy;
  if (entryNoteMode || (!localWhy && isTest)) {
    const entryNote = document.createElement('p');
    entryNote.className = 'entry__save';
    entryNote.id = 'entry-save-note';
    entryNote.textContent = entryNoteMode ? MODE_NOTE[entryNoteMode].replace('답변은', '설문 답변은') : '수집 테스트 모드예요. 설문 답변은 테스트 응답으로 표시돼 저장돼요.';
    document.querySelector('.entry__cta').after(entryNote);
  }
  if (collector) {
    window.addEventListener('pagehide', () => { collector.flushEvents(); });
    document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') collector.flushEvents(); });
  }

  // ---- QA mode ----------------------------------------------------------
  if (isQA) {
    document.title = '[QA] ' + document.title;
    document.body.classList.add('is-qa');
    document.querySelectorAll('[data-qa-only]').forEach((el) => show(el, true));
    show($('qa-banner'), true);
  }

  // ---- intro (product section) gating -----------------------------------
  function openIntro(manual) {
    if (!introOpen) {
      introOpen = true;
      root.classList.add('intro-open');
      if (manual) {
        if (!resultShown) introEarly = true;
        log('intro_open', { before_result: !resultShown });
      }
    }
    if (manual) { const t = $('about-title'); scrollTo($('about')); t.focus({ preventScroll: true }); }
  }
  $('open-intro').addEventListener('click', () => { cancelAuto(); openIntro(true); });

  // ---- survey -----------------------------------------------------------
  const form = $('survey-form');
  const legend = $('q-legend');
  const optionsBox = $('q-options');
  const errEl = $('q-error');
  const statusEl = $('q-status');
  const nextBtn = $('q-next');

  const AUTO_DELAY_MS = 180;
  let autoTimer = null;
  const cancelAuto = () => { if (autoTimer !== null) { clearTimeout(autoTimer); autoTimer = null; } };
  function scheduleAuto(qid) {
    cancelAuto();
    autoTimer = setTimeout(() => {
      autoTimer = null;
      if (currentId === qid && !completing && !$('survey').hidden) goNext();
    }, AUTO_DELAY_MS);
  }

  function setError(msg) {
    errEl.textContent = msg || '';
    show(errEl, !!msg);
  }

  function renderQuestion(focus) {
    cancelAuto();
    const q = S.getQuestion(currentId);
    const ids = S.visibleQuestionIds(answers);
    const idx = ids.indexOf(currentId);
    legend.textContent = '';
    const num = document.createElement('span');
    num.className = 'vh';
    num.textContent = `질문 ${idx + 1} / ${ids.length}. `;
    legend.append(num, document.createTextNode(S.questionText(q, answers)));
    const hint = q.id === 'q7_reason' ? '' : q.hint;
    $('q-hint').textContent = hint || '';
    show($('q-hint'), !!hint);
    $('progress').max = ids.length;
    $('progress').value = idx + 1;
    $('progress-text').textContent = `${idx + 1} / ${ids.length}`;
    $('q-back').disabled = idx === 0;
    nextBtn.textContent = idx === ids.length - 1 ? '결과 보기' : '다음';
    setError('');
    statusEl.textContent = '';
    if (q.kind === 'text') buildTextQuestion(q); else buildOptions(q);
    if (focus) legend.focus({ preventScroll: true });
  }

  function buildOptions(q) {
    optionsBox.textContent = '';
    const multi = q.kind === 'multi';
    const isScale = !!q.ends;
    const list = document.createElement('div');
    list.className = 'choices' + (isScale ? ' choices--scale' : '') + (multi ? ' choices--multi' : '');
    for (const opt of q.options) {
      const label = document.createElement('label');
      const input = document.createElement('input');
      input.type = multi ? 'checkbox' : 'radio';
      input.name = q.id;
      input.value = String(opt.value);
      const span = document.createElement('span');
      if (isScale) {
        const n = document.createElement('b');
        n.textContent = String(opt.value);
        span.append(n);
        const first = opt.value === 1, last = opt.value === q.options.length;
        const sr = document.createElement('i');
        sr.className = 'vh';
        sr.textContent = `점${first ? ' (' + q.ends[0] + ')' : last ? ' (' + q.ends[1] + ')' : ''}`;
        span.append(sr);
      } else span.textContent = opt.label;
      label.append(input, span);
      list.append(label);
      input.checked = multi ? (answers[q.id] || []).includes(opt.value) : answers[q.id] === opt.value;
      input.addEventListener('change', () => onChoice(q, opt, input, list, false));
      if (!multi) {
        // Mouse/touch clicks (detail > 0) are deliberate, including on an already-checked radio.
        // Keyboard-generated clicks (detail 0, e.g. arrow keys) are exploration; Space is handled on keyup.
        input.addEventListener('click', (e) => { if (e.detail > 0) onChoice(q, opt, input, list, true); });
        input.addEventListener('keyup', (e) => {
          if (e.key !== ' ' && e.code !== 'Space') return;
          input.checked = true;
          onChoice(q, opt, input, list, true);
        });
      }
    }
    optionsBox.append(list);
    if (q.id === 'q10' || q.id === 'q11') buildOtherField(q.id);
    if (isScale) {
      const ends = document.createElement('p');
      ends.className = 'scale__ends';
      ends.setAttribute('aria-hidden', 'true');
      ends.innerHTML = '<span></span><span></span>';
      ends.children[0].textContent = '1 · ' + q.ends[0];
      ends.children[1].textContent = '5 · ' + q.ends[1];
      optionsBox.append(ends);
    }
    if (multi) {
      const cnt = document.createElement('p');
      cnt.className = 'qcount';
      cnt.id = 'q-count';
      optionsBox.append(cnt);
      updateCount(q);
    }
  }

  const otherOpen = (qid) => (qid === 'q10' ? answers.q10 === 'other' : (answers.q11 || []).includes('other'));

  function buildOtherField(qid) {
    const wrap = document.createElement('div');
    wrap.className = 'q-other';
    wrap.id = 'q-other-wrap';
    const label = document.createElement('label');
    label.htmlFor = 'q-other';
    label.textContent = '기타 내용을 적어 주세요';
    const multiline = qid === 'q11';
    const field = document.createElement(multiline ? 'textarea' : 'input');
    if (multiline) { field.rows = 3; field.placeholder = '원하는 기능을 적어 주세요.'; } else field.type = 'text';
    field.id = 'q-other';
    field.maxLength = S.TEXT_MAX;
    field.autocomplete = 'off';
    field.value = otherOpen(qid) ? answers[`${qid}_other`] || '' : '';
    field.addEventListener('input', () => { answers = S.setOtherText(answers, qid, field.value); setError(''); });
    wrap.append(label, field);
    wrap.hidden = !otherOpen(qid);
    optionsBox.append(wrap);
  }

  function buildTextQuestion(q) {
    optionsBox.textContent = '';
    const field = document.createElement('textarea');
    field.id = 'q-text';
    field.className = 'q-textarea';
    field.rows = 4;
    field.maxLength = S.TEXT_MAX;
    field.autocomplete = 'off';
    field.setAttribute('aria-labelledby', 'q-legend');
    field.value = answers[q.id] || '';
    field.addEventListener('input', () => { answers = S.setText(answers, q.id, field.value); setError(''); });
    optionsBox.append(field);
  }

  function syncOther(qid, focusIt) {
    const wrap = $('q-other-wrap');
    if (!wrap) return;
    const open = otherOpen(qid);
    wrap.hidden = !open;
    if (!open) $('q-other').value = '';
    else if (focusIt) $('q-other').focus();
  }

  function updateCount(q) {
    const el = $('q-count');
    if (!el) return;
    const n = (answers[q.id] || []).length;
    el.textContent = q.max ? `${n} / ${q.max} 선택` : `${n}개 선택`;
  }

  function onChoice(q, opt, input, list, deliberate) {
    setError('');
    if (q.kind === 'single') {
      if (!deliberate && answers[q.id] === opt.value) return;
      answers = S.setAnswer(answers, q.id, opt.value);
      syncOther(q.id, deliberate);
      if (S.autoAdvances(q.id, opt.value) && deliberate) scheduleAuto(q.id); else cancelAuto();
      return;
    }
    const res = S.toggleMulti(answers, q.id, opt.value);
    if (res.rejected === 'limit') {
      input.checked = false;
      setError(`최대 ${q.max}개까지 고를 수 있어요. 다른 항목을 해제한 뒤 골라 주세요.`);
      return;
    }
    answers = res.answers;
    const chosen = answers[q.id] || [];
    list.querySelectorAll('input').forEach((el) => { el.checked = chosen.includes(el.value); });
    updateCount(q);
    syncOther(q.id, input.checked && opt.value === 'other');
    if (res.notice === 'cleared_others') statusEl.textContent = '단독으로만 고를 수 있는 항목이라 다른 선택을 해제했어요.';
    else if (res.notice === 'cleared_exclusive') statusEl.textContent = '단독 항목 선택을 해제했어요.';
    else statusEl.textContent = '';
  }

  function startSurvey() {
    if (collector && collector.submitting()) return;
    cancelAuto();
    answers = {};
    currentId = 'q1';
    responseId = S.randomId();
    introEarly = introOpen; // intro already on screen (e.g. retake after a result) counts as exposed
    completing = false;
    resultShown = false;
    sharedView = false;
    current = null;
    saveToken++;
    show($('result'), false);
    show($('survey'), true);
    renderQuestion(true);
    log('survey_start');
    log('question_view', { q: 'q1' });
    scrollTo($('survey'));
  }

  $('start-survey').addEventListener('click', () => {
    if (!$('survey').hidden && !resultShown && !sharedView) { legend.focus(); scrollTo($('survey')); return; }
    startSurvey();
  });

  $('q-back').addEventListener('click', () => {
    cancelAuto();
    const prev = S.neighborId(answers, currentId, -1);
    if (!prev) return;
    currentId = prev;
    renderQuestion(true);
  });

  form.addEventListener('submit', (e) => {
    e.preventDefault();
    goNext();
  });

  function goNext() {
    cancelAuto();
    if (completing) return;
    const q = S.getQuestion(currentId);
    if (!S.isAnswered(answers, q.id)) {
      if ((q.id === 'q10' || q.id === 'q11') && otherOpen(q.id)) {
        setError('기타 내용을 입력해 주세요.');
        $('q-other').focus();
        return;
      }
      setError(q.kind === 'multi' ? '하나 이상 골라 주세요.' : '하나를 골라 주세요.');
      const first = optionsBox.querySelector('input:checked') || optionsBox.querySelector('input');
      if (first) first.focus();
      return;
    }
    const next = S.neighborId(answers, currentId, 1);
    if (next) {
      currentId = next;
      renderQuestion(true);
      log('question_view', { q: next });
      return;
    }
    complete();
  }

  function complete() {
    cancelAuto();
    const missing = S.missingQuestions(answers);
    if (missing.length) { currentId = missing[0]; renderQuestion(true); setError('아직 답하지 않은 질문이 있어요.'); return; }
    completing = true;
    nextBtn.disabled = true;
    const result = S.classify(answers);
    const record = S.buildResponseRecord(answers, { surveyResponseId: responseId, isTest, introSeenBeforeResult: introEarly });
    const saved = store.appendResponse(record);
    log('survey_complete');
    current = { slug: result.type, tags: record.tags, fallback: result.fallback };
    show($('survey'), false);
    nextBtn.disabled = false;
    renderResult({ own: true, saved });
    log('result_view');
    openIntro(false);
    if (collector) {
      saveRemote(record);
      collector.flushEvents();
    }
  }

  // ---- server save status (the opaque POST is never trusted; only the server receipt counts) ----
  const saveNote = $('result-save-note');
  const retryBtn = $('result-save-retry');
  let saveToken = 0;
  let lastRecord = null;
  function setSaveNote(text, retry) {
    saveNote.textContent = text;
    show(saveNote, !!text);
    show(retryBtn, !!retry);
  }
  async function saveRemote(record) {
    const token = ++saveToken;
    lastRecord = record;
    setSaveNote('답변을 저장하는 중이에요…', false);
    $('retake').disabled = true;
    const res = await collector.submit('response', collector.wire.response(record), record.survey_response_id);
    $('retake').disabled = false;
    if (token !== saveToken) return;
    if (res.ok) setSaveNote(isTest ? '답변이 저장됐어요. (수집 테스트 응답)' : '답변이 저장됐어요.', false);
    else setSaveNote('답변을 서버에 저장하지 못했어요. 결과는 그대로 볼 수 있고, 아래 버튼으로 다시 시도할 수 있어요.', true);
  }
  retryBtn.addEventListener('click', () => { if (lastRecord && collector) saveRemote(lastRecord); });

  // ---- result -----------------------------------------------------------
  function renderResult({ own, saved }) {
    const t = S.TYPES[current.slug];
    resultShown = true;
    $('rcard').dataset.type = t.slug;
    $('rcard-art').innerHTML = C.svg(t.slug);
    $('result-name').textContent = t.name;
    $('result-tagline').textContent = t.tagline;
    $('result-desc').textContent = t.desc;
    $('result-summary').textContent = own ? `나의 시간관리 방식 요약 · ${t.summary}` : '';
    show($('result-summary'), own);
    const tags = $('result-tags');
    tags.textContent = '';
    if (own) for (const k of current.tags) { const li = document.createElement('li'); li.textContent = S.tagLabel(k); tags.append(li); }
    show(tags, own && current.tags.length > 0);
    const note = $('result-note');
    note.textContent = own && current.fallback ? S.FALLBACK_NOTE : '';
    show(note, own && current.fallback);
    $('result-eyebrow').textContent = own ? '나의 시간관리 유형' : '친구가 공유한 유형';
    show($('take-own'), !own);
    show($('retake'), own);
    if (!own || collector) setSaveNote('', false);
    else if (!saved.ok) setSaveNote('이 브라우저에 답변을 저장하지 못했어요(저장소 사용 불가). 결과는 그대로 볼 수 있어요.', false);
    else setSaveNote(MODE_NOTE[localWhy], false);
    setupShare();
    show($('result'), true);
    scrollTo($('result'));
    $('result-name').focus({ preventScroll: true });
  }

  $('retake').addEventListener('click', startSurvey);
  $('take-own').addEventListener('click', startSurvey);

  // ---- share ------------------------------------------------------------
  const shareStatus = $('share-status');
  let shareUrl = '';
  let shareMsg = '';

  function setupShare() {
    shareUrl = S.buildShareUrl(location.href, current.slug) || '';
    shareMsg = S.shareText(current.slug, shareUrl);
    $('share-text').value = shareMsg;
    $('share-url').value = shareUrl;
    shareStatus.textContent = '';
    show($('share-image-box'), false);
    show($('share-native'), typeof navigator.share === 'function');
  }

  async function copy(value, kind, okMsg, field) {
    let ok = false;
    if (navigator.clipboard && window.isSecureContext) {
      try { await navigator.clipboard.writeText(value); ok = true; } catch (_) { ok = false; }
    }
    log('share_action', { kind, ok });
    if (ok) { say(shareStatus, okMsg); return; }
    field.focus();
    field.select();
    say(shareStatus, '자동 복사를 쓸 수 없어요. 선택된 내용을 직접 복사해 주세요(Cmd/Ctrl+C 또는 길게 누르기).');
  }
  $('share-copy-text').addEventListener('click', () => copy(shareMsg, 'copy_text', '공유 문구와 링크를 복사했어요.', $('share-text')));
  $('share-copy-link').addEventListener('click', () => copy(shareUrl, 'copy_link', '링크를 복사했어요.', $('share-url')));

  $('share-native').addEventListener('click', async () => {
    const t = S.TYPES[current.slug];
    try {
      await navigator.share({ title: `나는 ${t.name}`, text: shareMsg.split('\n').slice(0, 2).join('\n'), url: shareUrl });
      log('share_action', { kind: 'native', ok: true });
      say(shareStatus, '공유 창으로 보냈어요.');
    } catch (err) {
      log('share_action', { kind: 'native', ok: false });
      if (err && err.name === 'AbortError') say(shareStatus, '공유를 취소했어요.');
      else say(shareStatus, '이 기기에서 공유 창을 열지 못했어요. 링크나 문구를 복사해서 보내 주세요.');
    }
  });

  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  function cardSvg() {
    const t = S.TYPES[current.slug];
    const tags = sharedView ? [] : current.tags.map(S.tagLabel);
    const font = `font-family="'Apple SD Gothic Neo','Noto Sans KR','Malgun Gothic',sans-serif"`;
    const desc = S.wrapText(t.desc, 22).slice(0, 5).map((l, i) => `<text x="360" y="${700 + i * 40}" ${font} font-size="26" fill="#d6d5ea" text-anchor="middle">${esc(l)}</text>`).join('');
    let x = 360 - (tags.reduce((w, tg) => w + tg.length * 24 + 44, 0) - 14) / 2;
    const chips = tags.map((tg) => {
      const w = tg.length * 24 + 30;
      const out = `<rect x="${x}" y="${900}" width="${w}" height="46" rx="23" fill="none" stroke="#a37bff" stroke-width="2"/><text x="${x + w / 2}" y="931" ${font} font-size="24" fill="#c2a8ff" text-anchor="middle">${esc(tg)}</text>`;
      x += w + 14;
      return out;
    }).join('');
    return `<svg xmlns="http://www.w3.org/2000/svg" width="720" height="1000" viewBox="0 0 720 1000">` +
      `<defs><linearGradient id="bg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1b1d44"/><stop offset="1" stop-color="#050819"/></linearGradient></defs>` +
      `<rect width="720" height="1000" rx="40" fill="url(#bg)"/>` +
      `<text x="360" y="72" ${font} font-size="24" fill="#c2a8ff" text-anchor="middle">2분 시간관리 유형</text>` +
      `<g transform="translate(130 100) scale(2.3)">${C.inner(t.slug)}</g>` +
      `<text x="360" y="605" ${font} font-size="58" font-weight="700" fill="#f4f3fb" text-anchor="middle">${esc(t.name)}</text>` +
      `<text x="360" y="655" ${font} font-size="28" fill="#ffcc73" text-anchor="middle">${esc(t.tagline)}</text>` +
      desc + chips + `</svg>`;
  }

  let imageUrl = '';
  $('share-image').addEventListener('click', async () => {
    try {
      const svgUrl = URL.createObjectURL(new Blob([cardSvg()], { type: 'image/svg+xml;charset=utf-8' }));
      const img = new Image();
      await new Promise((res, rej) => { img.onload = res; img.onerror = rej; img.src = svgUrl; });
      const canvas = document.createElement('canvas');
      canvas.width = 1440; canvas.height = 2000;
      canvas.getContext('2d').drawImage(img, 0, 0, 1440, 2000);
      URL.revokeObjectURL(svgUrl);
      const blob = await new Promise((res) => canvas.toBlob(res, 'image/png'));
      if (!blob) throw new Error('no blob');
      if (imageUrl) URL.revokeObjectURL(imageUrl);
      imageUrl = URL.createObjectURL(blob);
      const name = `time-style-${current.slug}.png`;
      const preview = $('share-image-preview');
      preview.src = imageUrl;
      show($('share-image-box'), true);
      const a = document.createElement('a');
      a.href = imageUrl;
      a.download = name;
      document.body.append(a);
      a.click();
      a.remove();
      log('share_action', { kind: 'image', ok: true });
      say(shareStatus, `이미지 다운로드를 요청했어요(${name}). 저장됐는지는 브라우저 다운로드 목록에서 확인해 주세요. 아래 미리보기를 길게 누르거나 우클릭해서 저장할 수도 있어요.`);
    } catch (_) {
      log('share_action', { kind: 'image', ok: false });
      say(shareStatus, '이 브라우저에서는 이미지를 만들지 못했어요. 링크 복사를 이용해 주세요.');
    }
  });

  // ---- optional application ----------------------------------------------
  const appForm = $('app-form');
  const appResult = $('app-result');
  let appBusy = false;
  let appViewLogged = false;
  const appFields = { email: ['app-email', 'app-email-err'], interest: ['app-trial', 'app-interest-err'], consent: ['app-consent', 'app-consent-err'] };

  if ('IntersectionObserver' in window) {
    new IntersectionObserver((entries, obs) => {
      if (entries.some((en) => en.isIntersecting) && !appViewLogged) { appViewLogged = true; log('application_form_view'); obs.disconnect(); }
    }).observe(appForm);
  }

  function clearAppErrors() {
    for (const [input, err] of Object.values(appFields)) {
      show($(err), false);
      $(err).textContent = '';
      $(input).removeAttribute('aria-invalid');
    }
  }
  appForm.addEventListener('input', () => { if (!appBusy) appResult.textContent = ''; });
  if (localWhy && localWhy !== 'shared') {
    $('app-mode-note').textContent = MODE_NOTE[localWhy].replace('답변은', '입력한 이메일은').replace('서버로 보내지 않아요', '서버로 보내지 않고 운영자에게 전달되지 않아요');
    show($('app-mode-note'), true);
  } else if (!localWhy && isTest) {
    $('app-mode-note').textContent = '수집 테스트 모드예요. 신청은 테스트로 표시돼 전달돼요.';
    show($('app-mode-note'), true);
  }
  let pendingApp = null;

  appForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (appBusy) return;
    clearAppErrors();
    appResult.textContent = '';
    const input = { email: $('app-email').value, wantsTrial: $('app-trial').checked, wantsNews: $('app-news').checked, consent: $('app-consent').checked };
    const errors = S.validateApplication(input);
    const keys = Object.keys(errors);
    if (keys.length) {
      for (const k of keys) {
        const [inp, err] = appFields[k];
        $(err).textContent = errors[k];
        show($(err), true);
        $(inp).setAttribute('aria-invalid', 'true');
      }
      $(appFields[keys[0]][0]).focus();
      return;
    }
    appBusy = true;
    $('app-submit').disabled = true;
    if (collector) {
      const sig = [input.email.trim().toLowerCase(), input.wantsTrial, input.wantsNews].join('|');
      if (!pendingApp || pendingApp.sig !== sig) pendingApp = { sig, record: S.buildApplicationRecord(input, { isTest }) };
      appResult.textContent = '관심 등록을 전달하는 중이에요…';
      const sent = await collector.submit('application', collector.wire.application(pendingApp.record), pendingApp.record.application_id);
      if (sent.ok) {
        pendingApp = null;
        appForm.reset();
        appResult.textContent = isTest ? '관심 등록이 완료됐어요. (수집 테스트 신청)' : '관심 등록이 완료됐어요.';
      } else {
        appResult.textContent = '관심 등록을 전달하지 못했어요. 입력한 내용은 그대로 두었어요. 같은 내용으로 다시 눌러 주세요.';
      }
      appBusy = false;
      $('app-submit').disabled = false;
      return;
    }
    const record = S.buildApplicationRecord(input, { isTest });
    const res = store.appendApplication(record);
    if (res.ok) {
      appForm.reset();
      appResult.textContent = `이 브라우저에만 저장했어요${isQA ? ' (QA 테스트 저장소)' : ''}. 서버로는 전송하지 않았고 Marune 운영자에게 전달되지 않았어요.`;
    } else if (res.reason === 'duplicate') {
      appResult.textContent = '같은 이메일이 이 브라우저에 이미 저장되어 있어요. 새로 저장하지 않았어요.';
    } else {
      appResult.textContent = '저장하지 못했어요(이 브라우저의 저장소를 쓸 수 없어요). 아무것도 저장되거나 전송되지 않았어요.';
    }
    appBusy = false;
    $('app-submit').disabled = false;
  });

  // ---- QA tools ---------------------------------------------------------
  if (isQA) {
    const normal = S.createStore(storage, false);
    const counts = (s) => S.NAMESPACES.map((ns) => `${ns} ${s.count(ns)}`).join(' · ');
    const refresh = () => {
      $('qa-counts').textContent = `QA 저장소: ${counts(store)}\n실제(비-QA) 저장소(읽기 전용): ${counts(normal)}`;
      const r = store.read('survey_responses').slice(-1)[0];
      const a = store.read('pilot_applications').slice(-1)[0];
      const view = { last_response: r || null, last_application: a ? { ...a, email: '(숨김)' } : null, last_application_fields: a ? Object.keys(a) : [] };
      $('qa-dump').textContent = JSON.stringify(view, null, 1);
    };
    $('qa-counts').style.whiteSpace = 'pre-line';
    $('qa-gallery').innerHTML = S.TYPE_SLUGS.map((s) => `<figure><div>${C.svg(s)}</div><figcaption>${S.TYPES[s].name}</figcaption></figure>`).join('');
    $('qa-refresh').addEventListener('click', refresh);
    $('qa-export').addEventListener('click', () => {
      const a = document.createElement('a');
      a.href = URL.createObjectURL(new Blob([S.exportResearch(store)], { type: 'application/json' }));
      a.download = 'marune-qa-export.json';
      document.body.append(a);
      a.click();
      a.remove();
    });
    $('qa-clear').addEventListener('click', () => {
      if (window.confirm('QA 저장소의 응답·이벤트·신청을 모두 삭제할까요? (실제 저장소는 건드리지 않아요)')) { store.clearAll(); refresh(); }
    });
    $('qa-tools').addEventListener('toggle', refresh);
    refresh();
  }

  // ---- friend-shared link entry ------------------------------------------
  if (sharedView) {
    current = { slug: mode.sharedType, tags: [], fallback: false };
    renderResult({ own: false });
  }
})();
