(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.MaruneSurvey = factory();
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  const SCHEMA_VERSION = 1;
  const INSTRUMENT_ID = 'marune-time-style';
  const INSTRUMENT_VERSION = '1.2.0';
  const TEXT_MAX = 500;
  const CONSENT_VERSION = 'pilot-consent-1';

  // Option order is fixed as listed (not randomized); Q11 appends two exclusive options at the end.
  const o = (value, label) => ({ value, label });
  const scale = (n) => Array.from({ length: n }, (_, i) => o(i + 1, String(i + 1)));
  const COUNT_OPTIONS = [o('0', '0회'), o('1', '1회'), o('2_3', '2~3회'), o('4_plus', '4회 이상')];

  const QUESTIONS = [
    {
      id: 'q1', kind: 'single', text: '최근 4주간, 평소 일정과 할 일을 주로 어떻게 계획했나요?',
      options: [o('advance', '매일 또는 매주 미리 계획하는 편이에요'), o('on_demand', '중요한 일이나 마감이 있을 때 계획해요'), o('ad_hoc', '대체로 그때그때 정해요')],
    },
    {
      id: 'q2', kind: 'single', text: '계획을 세울 때 가장 주로 사용하는 방식은?',
      options: [o('digital', '캘린더·투두 앱 등 디지털 도구'), o('paper', '종이 다이어리나 메모'), o('mental', '머릿속으로 기억하고 정리'), o('none', '별도로 계획하지 않음')],
    },
    { id: 'q3', kind: 'single', text: '지금 어떤 상태에 가장 가까운가요?', options: [o('undergrad', '대학생'), o('grad', '대학원생'), o('worker', '직장인'), o('other', '기타')] },
    {
      id: 'q4', kind: 'single', text: '자신의 시간을 계획하고 관리하는 것이 얼마나 중요하다고 생각하나요?',
      options: scale(5), ends: ['전혀 중요하지 않아요', '매우 중요해요'],
    },
    { id: 'q5', kind: 'single', text: '최근 4주간 새로운 일정이나 예상보다 길어진 일 때문에 계획을 다시 조정한 적이 몇 번 있나요?', options: COUNT_OPTIONS },
    { id: 'q6', kind: 'single', text: '최근 4주간 해야 할 일 때문에 운동·취미·휴식 등 개인 활동을 미루거나 취소한 적이 몇 번 있나요?', options: COUNT_OPTIONS },
    {
      id: 'q7', kind: 'multi', max: null, exclusive: ['none'], text: '현재 일정과 할 일을 어떤 방식으로 관리하나요?', hint: '사용하는 방식을 모두 골라 주세요.',
      options: [o('calendar', '캘린더 앱'), o('todo', '투두 앱'), o('notes', '노션/메모'), o('paper', '종이'), o('mental', '머릿속'), o('none', '별도 관리 안 함'), o('other', '기타')],
    },
    {
      id: 'q7_reason', kind: 'text', optional: true, text: '현재 방식을 사용하는 이유는 무엇인가요?', noneText: '별도로 관리하지 않는 이유가 있나요?',
      hint: '선택 사항이에요. 짧게 적거나 건너뛰어도 괜찮아요.',
    },
    {
      id: 'q8', kind: 'single', text: '현재 방식에 얼마나 만족하나요?',
      options: scale(5), ends: ['전혀 만족하지 않아요', '매우 만족해요'],
    },
    {
      id: 'q9', kind: 'multi', max: 2, exclusive: [], text: '시간관리를 할 때 가장 중요하게 생각하는 것은?', hint: '최대 2개까지 고를 수 있어요.',
      options: [o('deadline', '마감 준수'), o('efficiency', '효율적인 업무 처리'), o('flexible_plan', '유연한 계획'), o('personal_time', '개인 시간 확보'), o('exercise_hobby', '운동/취미 유지'), o('peace_of_mind', '심리적 여유'), o('free_choice', '자유로운 선택권')],
    },
    {
      id: 'q10', kind: 'single', text: '현재 시간관리를 하면서 가장 불편한 점은?', hint: '하나만 골라 주세요.',
      options: [o('replan_hassle', '계획을 다시 짜는 것이 번거로움'), o('personal_time_slips', '개인 시간이 자꾸 밀림'), o('too_many_tasks', '할 일이 너무 많아 무엇부터 해야 할지 모르겠음'), o('duration_estimate', '예상 소요시간을 가늠하기 어려움'), o('execution_gap', '계획은 세우지만 잘 실행되지 않음'), o('unfinished_on_mind', '미완료된 일이 계속 마음에 남음'), o('no_discomfort', '특별한 불편 없음'), o('other', '기타')],
    },
    {
      id: 'q11', kind: 'multi', max: 2, exclusive: ['enough_now', 'not_sure'], text: '다음 중 실제로 도움이 될 것 같은 기능은?', hint: '최대 2개까지 고를 수 있어요. "현재 방식으로 충분해요"와 "잘 모르겠음"은 단독으로만 고를 수 있어요.',
      options: [o('auto_replan', '일정 변화에 따른 자동 재계획'), o('protect_time', '운동/취미/휴식 같은 중요한 시간 보호'), o('life_area_balance', '삶의 영역별 시간 배분'), o('duration_based', '실제 소요시간을 고려한 계획'), o('quick_input', '빠르고 간단한 일정 입력'), o('daily_wrapup', '하루 마무리/다음 확인 시점 정리'), o('calendar_sync', '기존 캘린더와 연동'), o('other', '기타'), o('enough_now', '현재 방식으로 충분해요'), o('not_sure', '잘 모르겠음')],
    },
  ];
  const QUESTION_IDS = QUESTIONS.map((q) => q.id);
  const getQuestion = (id) => QUESTIONS.find((q) => q.id === id) || null;

  // ---- answers ----------------------------------------------------------
  const isValidOption = (q, value) => q.options.some((opt) => opt.value === value);

  function setAnswer(answers, qid, value) {
    const q = getQuestion(qid);
    if (!q || q.kind !== 'single' || !isValidOption(q, value)) return answers;
    if (answers[qid] === value) return answers;
    const next = { ...answers, [qid]: value };
    if (qid === 'q10' && value !== 'other') delete next.q10_other;
    return next;
  }

  // Free text for Q10 "other"; only kept while "other" is the selected answer.
  const clip = (text) => String(text == null ? '' : text).slice(0, TEXT_MAX);
  const otherSelected = (answers, qid) => (qid === 'q10' ? answers.q10 === 'other' : qid === 'q11' && Array.isArray(answers.q11) && answers.q11.includes('other'));
  function setOtherText(answers, qid, text) {
    if (!otherSelected(answers, qid)) return answers;
    return { ...answers, [`${qid}_other`]: clip(text) };
  }

  // Optional free-text reason for Q7; any Q7 change clears it (see toggleMulti).
  function setText(answers, qid, text) {
    const q = getQuestion(qid);
    if (!q || q.kind !== 'text') return answers;
    return { ...answers, [qid]: clip(text) };
  }
  const questionText = (q, answers) => (q.noneText && q7IsSoleNone((answers || {}).q7) ? q.noneText : q.text);

  function toggleMulti(answers, qid, value) {
    const q = getQuestion(qid);
    if (!q || q.kind !== 'multi' || !isValidOption(q, value)) return { answers, rejected: null, notice: null };
    const cur = Array.isArray(answers[qid]) ? answers[qid] : [];
    const order = (list) => q.options.map((x) => x.value).filter((v) => list.includes(v));
    // Any Q7 change makes the old Q8 satisfaction rating stale (or not applicable for "none").
    const done = (list, notice) => {
      const next = { ...answers, [qid]: list };
      if (qid === 'q7') { delete next.q8; delete next.q7_reason; }
      if (qid === 'q11' && !list.includes('other')) delete next.q11_other;
      return { answers: next, rejected: null, notice };
    };
    if (cur.includes(value)) return done(order(cur.filter((v) => v !== value)), null);
    if (q.exclusive.includes(value)) return done([value], cur.length ? 'cleared_others' : null);
    const kept = cur.filter((v) => !q.exclusive.includes(v));
    const notice = kept.length !== cur.length ? 'cleared_exclusive' : null;
    if (q.max && kept.length >= q.max) return { answers, rejected: 'limit', notice: null };
    return done(order([...kept, value]), notice);
  }

  // Single-choice answers advance on a deliberate pick; Q10 "other" stays open for its text field.
  const autoAdvances = (qid, value) => {
    const q = getQuestion(qid);
    return !!q && q.kind === 'single' && !(qid === 'q10' && value === 'other');
  };

  const isAnswered = (answers, qid) => {
    const q = getQuestion(qid);
    const v = answers[qid];
    if (!q) return false;
    if (q.kind === 'text') return true;
    if (q.kind === 'multi') {
      if (!Array.isArray(v) || v.length < 1) return false;
      if (qid === 'q11' && v.includes('other')) return typeof answers.q11_other === 'string' && answers.q11_other.trim().length > 0;
      return true;
    }
    if (v === undefined || !isValidOption(q, v)) return false;
    if (qid === 'q10' && v === 'other') return typeof answers.q10_other === 'string' && answers.q10_other.trim().length > 0;
    return true;
  };

  // Q8 is skipped only when "별도 관리 안 함" is the sole Q7 answer (legacy 1.0.0 string 'none' also counts).
  const q7IsSoleNone = (v) => v === 'none' || (Array.isArray(v) && v.length === 1 && v[0] === 'none');
  const q8Applicable = (answers) => !q7IsSoleNone(answers.q7);
  const visibleQuestionIds = (answers) => QUESTION_IDS.filter((id) => id !== 'q8' || q8Applicable(answers));
  function neighborId(answers, current, delta) {
    const ids = visibleQuestionIds(answers);
    const i = ids.indexOf(current);
    return i < 0 ? null : ids[i + delta] || null;
  }
  const missingQuestions = (answers) => visibleQuestionIds(answers).filter((id) => !isAnswered(answers, id));

  // ---- classification (Q1 + Q2 only) -------------------------------------
  const TYPES = {
    planner: {
      slug: 'planner', name: '착착 플래너', tagline: '계획이 있어야 마음이 편해!',
      desc: '일정과 할 일을 미리 정리해 두는 편이에요. 캘린더나 메모로 하루의 흐름을 잡는 게 익숙하고, 정해 둔 흐름이 있으면 하루를 한결 가볍게 시작해요.',
      summary: '최근 4주 동안 나는 일정과 할 일을 미리 정리해 두고, 그 흐름을 따라 하루를 보내는 편이었어요.',
      share: '계획이 있어야 마음이 편한 착착 플래너',
    },
    'mental-architect': {
      slug: 'mental-architect', name: '머릿속 설계자', tagline: '내 머릿속엔 이미 계획표가 있어.',
      desc: '하루를 미리 생각해 두지만 꼭 앱이나 메모에 적지는 않는 타입이에요. 머릿속으로 일정을 정리하고, 해야 할 순서도 스스로 그려 두는 편이에요.',
      summary: '최근 4주 동안 나는 계획을 미리 세우되, 주로 머릿속에서 정리하는 편이었어요.',
      share: '머릿속에 이미 계획표가 있는 머릿속 설계자',
    },
    'situational-strategist': {
      slug: 'situational-strategist', name: '상황별 전략가', tagline: '필요할 때만 계획 모드 ON!',
      desc: '평소에는 유연하게 움직이다가도 중요한 일정이나 마감이 생기면 계획을 세우는 타입이에요. 필요한 순간에 맞춰 계획 모드를 켜는 방식이에요.',
      summary: '최근 4주 동안 나는 중요한 일이나 마감이 있을 때 계획을 세우는 편이었어요.',
      share: '필요할 때만 계획 모드를 켜는 상황별 전략가',
    },
    'improv-explorer': {
      slug: 'improv-explorer', name: '즉흥 탐험가', tagline: '일단 오늘은 오늘의 흐름대로!',
      desc: '필요한 약속과 마감은 챙기지만, 그 외 시간은 미리 정하기보다 그때그때 고르는 타입이에요. 그날의 흐름에 맞춰 움직이는 편이에요.',
      summary: '최근 4주 동안 나는 대체로 그때그때 정하며 하루를 보내는 편이었어요.',
      share: '오늘의 흐름대로 움직이는 즉흥 탐험가',
    },
  };
  const TYPE_SLUGS = Object.keys(TYPES);
  const isKnownType = (slug) => typeof slug === 'string' && TYPE_SLUGS.includes(slug);

  // Rule table. Every Q1 x Q2 combination is classified; the only contradictory cell is
  // advance + none, which falls back to mental-architect (no external record to check it).
  function classify(answers) {
    const { q1, q2 } = answers;
    if (q1 === 'advance') {
      if (q2 === 'digital' || q2 === 'paper') return { type: 'planner', rule: 'advance+digital|paper', fallback: false };
      if (q2 === 'mental') return { type: 'mental-architect', rule: 'advance+mental', fallback: false };
      if (q2 === 'none') return { type: 'mental-architect', rule: 'advance+none:fallback', fallback: true };
    }
    if (q1 === 'on_demand' && isValidOption(QUESTIONS[1], q2)) return { type: 'situational-strategist', rule: 'on_demand', fallback: false };
    if (q1 === 'ad_hoc' && isValidOption(QUESTIONS[1], q2)) return { type: 'improv-explorer', rule: 'ad_hoc', fallback: false };
    return null;
  }
  const FALLBACK_NOTE = '계획한다고 답했지만 계획 방식은 "별도로 계획하지 않음"을 골라서, 답변과 가장 가까운 유형으로 대략 정리했어요. 설문 답변만으로 만든 요약이라 실제와 다를 수 있어요.';

  // ---- tags (Q9, Q10 only) -----------------------------------------------
  const TAG_LABELS = {
    deadline: '#마감중시', flexibility: '#유연성중시', own_time: '#내시간보호', breathing_room: '#여유중시',
    freedom: '#자유중시', replan_burden: '#재계획부담', unfinished_on_mind: '#마음에남는일', execution_gap: '#실행어려움',
  };
  const Q9_TAG = { deadline: 'deadline', flexible_plan: 'flexibility', personal_time: 'own_time', exercise_hobby: 'own_time', peace_of_mind: 'breathing_room', free_choice: 'freedom' };
  const Q10_TAG = { replan_hassle: 'replan_burden', personal_time_slips: 'own_time', unfinished_on_mind: 'unfinished_on_mind', execution_gap: 'execution_gap' };

  // Up to 2 tags: first Q9 tag, then the Q10 tag, then the remaining Q9 tag. Answers without a mapped tag add none.
  function deriveTags(answers) {
    const q9 = [];
    for (const v of answers.q9 || []) { const t = Q9_TAG[v]; if (t && !q9.includes(t)) q9.push(t); }
    const q10 = Q10_TAG[answers.q10];
    const out = [];
    const add = (t) => { if (t && !out.includes(t) && out.length < 2) out.push(t); };
    add(q9[0]); add(q10); q9.slice(1).forEach(add);
    return out;
  }
  const tagLabel = (key) => TAG_LABELS[key] || '';

  // ---- ids / records -----------------------------------------------------
  function randomId(cryptoLike) {
    const c = cryptoLike || (typeof crypto !== 'undefined' ? crypto : null);
    if (c && typeof c.randomUUID === 'function') return c.randomUUID();
    const bytes = new Uint8Array(16);
    if (c && c.getRandomValues) c.getRandomValues(bytes); else for (let i = 0; i < 16; i++) bytes[i] = Math.floor(Math.random() * 256);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    const h = Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
    return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
  }

  function buildResponseRecord(answers, ctx) {
    const result = classify(answers);
    if (!result || missingQuestions(answers).length) return null;
    const na = !q8Applicable(answers);
    const a = {};
    for (const id of QUESTION_IDS) a[id] = answers[id] === undefined ? null : answers[id];
    a.q7_reason = typeof answers.q7_reason === 'string' && answers.q7_reason.trim() ? answers.q7_reason.trim().slice(0, TEXT_MAX) : null;
    a.q8 = na ? null : answers.q8;
    a.q10_other = answers.q10 === 'other' ? String(answers.q10_other).trim().slice(0, TEXT_MAX) : null;
    a.q11_other = otherSelected(answers, 'q11') ? String(answers.q11_other).trim().slice(0, TEXT_MAX) : null;
    return {
      schema_version: SCHEMA_VERSION,
      record_type: 'survey_response',
      survey_response_id: ctx.surveyResponseId,
      instrument_id: INSTRUMENT_ID,
      instrument_version: INSTRUMENT_VERSION,
      is_test: !!ctx.isTest,
      created_at: ctx.now || new Date().toISOString(),
      answers: a,
      q8_status: na ? 'not_applicable' : 'answered',
      result_type: result.type,
      classification_rule: result.rule,
      classification_fallback: result.fallback,
      tags: deriveTags(answers),
      intro_seen_before_result: !!ctx.introSeenBeforeResult,
    };
  }

  const EVENT_NAMES = ['survey_start', 'question_view', 'survey_complete', 'result_view', 'share_action', 'intro_open', 'application_form_view'];
  const SHARE_KINDS = ['native', 'copy_link', 'copy_text', 'image'];
  function sanitizeEventProps(props) {
    const out = {};
    const p = props || {};
    if (typeof p.q === 'string' && /^q\d{1,2}(_reason)?$/.test(p.q)) out.q = p.q;
    if (typeof p.ok === 'boolean') out.ok = p.ok;
    if (SHARE_KINDS.includes(p.kind)) out.kind = p.kind;
    if (typeof p.before_result === 'boolean') out.before_result = p.before_result;
    return out;
  }
  function buildEventRecord(name, ctx) {
    if (!EVENT_NAMES.includes(name)) return null;
    const c = ctx || {};
    return {
      schema_version: SCHEMA_VERSION,
      record_type: 'survey_event',
      event_id: randomId(c.crypto),
      survey_response_id: c.surveyResponseId || null,
      name,
      at: c.now || new Date().toISOString(),
      is_test: !!c.isTest,
      props: sanitizeEventProps(c.props),
    };
  }

  // ---- pilot application (contact data; deliberately shares no key with responses/events) ----
  const EMAIL_RE = /^[^\s@]+@[^\s@.][^\s@]*\.[^\s@.]{2,}$/;
  function validateApplication(input) {
    const errors = {};
    const email = String((input && input.email) || '').trim();
    if (!email) errors.email = '이메일을 입력해 주세요.';
    else if (email.length > 254 || !EMAIL_RE.test(email)) errors.email = '이메일 형식을 확인해 주세요.';
    if (!(input && (input.wantsTrial || input.wantsNews))) errors.interest = '하나 이상 골라 주세요.';
    if (!(input && input.consent)) errors.consent = '동의가 필요해요.';
    return errors;
  }
  function buildApplicationRecord(input, ctx) {
    if (Object.keys(validateApplication(input)).length) return null;
    const d = ctx.date || new Date();
    const pad = (n) => String(n).padStart(2, '0');
    return {
      schema_version: SCHEMA_VERSION,
      record_type: 'pilot_application',
      application_id: randomId(ctx.crypto),
      created_date: `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`,
      is_test: !!ctx.isTest,
      email: String(input.email).trim().toLowerCase(),
      wants_trial: !!input.wantsTrial,
      wants_news: !!input.wantsNews,
      consent_version: CONSENT_VERSION,
    };
  }

  // ---- storage: three namespaces, QA data in a separate key space ----------
  const NAMESPACES = ['survey_responses', 'survey_events', 'pilot_applications'];
  const CAPS = { survey_responses: 500, survey_events: 2000, pilot_applications: 200 };
  const keyFor = (isTest, ns) => `marune_survey_v1${isTest ? '_qa' : ''}:${ns}`;

  function createStore(storage, isTest) {
    const read = (ns) => {
      if (!storage || !NAMESPACES.includes(ns)) return [];
      try {
        const list = JSON.parse(storage.getItem(keyFor(isTest, ns)) || '[]');
        return Array.isArray(list) ? list : [];
      } catch (_) { return []; }
    };
    const append = (ns, record) => {
      if (!storage) return { ok: false, reason: 'storage_unavailable' };
      if (!NAMESPACES.includes(ns) || !record) return { ok: false, reason: 'invalid' };
      if (!!record.is_test !== !!isTest) return { ok: false, reason: 'test_flag_mismatch' };
      if (ns === 'pilot_applications' && read(ns).some((r) => r.email === record.email)) return { ok: false, reason: 'duplicate' };
      try {
        storage.setItem(keyFor(isTest, ns), JSON.stringify([...read(ns), record].slice(-CAPS[ns])));
        return { ok: true };
      } catch (_) { return { ok: false, reason: 'storage_unavailable' }; }
    };
    return {
      isTest: !!isTest,
      read,
      count: (ns) => read(ns).length,
      appendResponse: (r) => append('survey_responses', r),
      appendEvent: (r) => append('survey_events', r),
      appendApplication: (r) => append('pilot_applications', r),
      clearAll() {
        if (!storage || !isTest) return false; // only the QA store can be cleared from the UI
        try { NAMESPACES.forEach((ns) => storage.removeItem(keyFor(true, ns))); return true; } catch (_) { return false; }
      },
    };
  }

  // Research export never includes pilot_applications.
  function exportResearch(store, now) {
    return JSON.stringify({
      exported_at: now || new Date().toISOString(),
      is_test: store.isTest,
      instrument_id: INSTRUMENT_ID,
      instrument_version: INSTRUMENT_VERSION,
      survey_responses: store.read('survey_responses'),
      survey_events: store.read('survey_events'),
    }, null, 2);
  }

  // ---- share / mode ------------------------------------------------------
  function buildShareUrl(href, slug) {
    if (!isKnownType(slug)) return null;
    let u;
    try { u = new URL(href); } catch (_) { return null; }
    u.search = '';
    u.hash = '';
    u.searchParams.set('type', slug);
    return u.toString();
  }
  function parseMode(search) {
    let p;
    try { p = new URLSearchParams(search || ''); } catch (_) { p = new URLSearchParams(''); }
    const t = p.get('type');
    return { qa: p.get('qa') === '1', sharedType: isKnownType(t) ? t : null };
  }
  // Server collection is on only for a configured endpoint on a hosted origin, never for QA or a shared ?type= link.
  // ?collection_test=1 (hosted only) sends synthetic records marked is_test=true.
  function resolveCollection(search, loc, endpoint) {
    const m = parseMode(search);
    let p;
    try { p = new URLSearchParams(search || ''); } catch (_) { p = new URLSearchParams(''); }
    const test = p.get('collection_test') === '1';
    const off = (why) => ({ send: false, isTest: m.qa, why });
    if (!endpoint) return off('no_endpoint');
    if (m.qa) return off('qa');
    if (m.sharedType) return off('shared');
    if (isLocalOrigin(loc)) return off('local');
    return { send: true, isTest: test, why: test ? 'test' : 'live' };
  }
  function shareText(slug, url) {
    const t = TYPES[slug];
    if (!t || !url) return '';
    return `나는 "${t.name}"! ${t.tagline}\n너는 어떤 시간관리 유형일까? 2분 시간관리 유형 알아보기\n${url}`;
  }
  function isLocalOrigin(loc) {
    if (!loc) return true;
    if (loc.protocol === 'file:') return true;
    const h = String(loc.hostname || '').toLowerCase();
    return h === '' || h === 'localhost' || h === '127.0.0.1' || h === '::1' || h === '[::1]' || h.endsWith('.local') ||
      /^10\./.test(h) || /^192\.168\./.test(h) || /^172\.(1[6-9]|2\d|3[01])\./.test(h);
  }

  function wrapText(text, maxChars) {
    const lines = [];
    let line = '';
    for (const word of String(text).split(/\s+/).filter(Boolean)) {
      let w = word;
      while (w.length > maxChars) {
        if (line) { lines.push(line); line = ''; }
        lines.push(w.slice(0, maxChars));
        w = w.slice(maxChars);
      }
      if (!line) line = w;
      else if ((line + ' ' + w).length <= maxChars) line += ' ' + w;
      else { lines.push(line); line = w; }
    }
    if (line) lines.push(line);
    return lines;
  }

  return {
    SCHEMA_VERSION, INSTRUMENT_ID, INSTRUMENT_VERSION, TEXT_MAX, CONSENT_VERSION, QUESTIONS, QUESTION_IDS, TYPES, TYPE_SLUGS, TAG_LABELS, NAMESPACES, EVENT_NAMES, FALLBACK_NOTE,
    getQuestion, setAnswer, setOtherText, setText, questionText, autoAdvances, toggleMulti, isAnswered, q8Applicable, visibleQuestionIds, neighborId, missingQuestions,
    classify, deriveTags, tagLabel, isKnownType, randomId, buildResponseRecord, buildEventRecord, sanitizeEventProps,
    validateApplication, buildApplicationRecord, createStore, exportResearch, keyFor,
    buildShareUrl, parseMode, resolveCollection, shareText, isLocalOrigin, wrapText,
  };
});
