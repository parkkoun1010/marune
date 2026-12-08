// What the page may send to the experiment backend (backend/beta/Code.gs), built field by field.
// Events are anonymous: no email, no free text, no IP, no user agent. The unit of analysis is the
// random browser id (docs/xyz-preregistration.md). `beta_apply` is never sent by the page: the
// server writes it to the public events when it saves an application, so the public data counts
// exactly the applications that were stored.

export const WIRE_VERSION = 1;
export const SCHEMA_VERSION = 1;
export const CONSENT_VERSION = 'beta-consent-1';
export const LAUNCH_CONSENT_VERSION = 'launch-consent-1';
export const TEXT_MAX = 500;
export const MAX_EVENTS = 50;

// The web app's own events (web/app/): exploratory, outside the pre-registered test, and with no props.
export const APP_EVENT_NAMES = ['app_open', 'app_week_saved', 'app_event_added', 'app_replan_applied', 'app_record_saved', 'app_backup_exported'];
// Events the pages send. The server adds `beta_apply` on its own.
export const EVENT_NAMES = ['visit', 'web_app_click', 'demo_start', 'proposal_view', 'demo_complete', 'feedback_submit', ...APP_EVENT_NAMES];
// Which quick pick started the demo, or `custom` for a typed event.
export const PRESETS = ['custom', 'weekday', 'weekend', 'deadline'];
export const FEEDBACK_CHOICES = ['would_use', 'with_changes', 'not_for_me'];
// The props each event may carry; anything else is dropped before sending.
export const EVENT_PROPS = {
  visit: [],
  web_app_click: [],
  demo_start: ['preset'],
  proposal_view: ['changes'],
  demo_complete: ['changes'],
  feedback_submit: ['choice'],
  ...Object.fromEntries(APP_EVENT_NAMES.map((name) => [name, []])),
};
export const MAX_CHANGES = 11; // the engine's 8 deadline moves and 3 balance moves

// Reserved for testing (RFC 2606, RFC 6761): an application with such an address is stored but flagged.
const TEST_DOMAINS = ['example.com', 'example.org', 'example.net'];
const TEST_TLDS = ['test', 'invalid', 'localhost'];

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const EMAIL_RE = /^[^\s@]+@[^\s@.][^\s@]*\.[^\s@.]{2,}$/;
const CONTROL_RE = /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g;

export function randomId(cryptoObj = globalThis.crypto) {
  if (cryptoObj && typeof cryptoObj.randomUUID === 'function') return cryptoObj.randomUUID();
  const b = new Uint8Array(16);
  cryptoObj.getRandomValues(b);
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  const h = [...b].map((x) => x.toString(16).padStart(2, '0')).join('');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

export const isUuid = (v) => typeof v === 'string' && UUID_RE.test(v);

/** `?src=` or `?utm_source=`, lowercased and cut to what the server accepts; '' when absent. */
export function sourceFrom(search) {
  let p;
  try { p = new URLSearchParams(search || ''); } catch (_) { return ''; }
  const raw = p.get('src') || p.get('utm_source') || '';
  return raw.toLowerCase().replace(/[^a-z0-9._-]/g, '').slice(0, 40);
}

/** mobile or desktop, from the user agent; nothing else of it leaves the page. */
export function deviceFrom(userAgent, maxTouchPoints = 0) {
  const ua = String(userAgent || '');
  const ipadAsMac = /Macintosh/.test(ua) && maxTouchPoints > 1;
  return /Mobi|Android|iPhone|iPad|iPod/i.test(ua) || ipadAsMac ? 'mobile' : 'desktop';
}

function cleanProps(name, props) {
  const out = {};
  for (const key of EVENT_PROPS[name] || []) {
    const v = props ? props[key] : undefined;
    if (key === 'preset' && PRESETS.includes(v)) out.preset = v;
    if (key === 'changes' && Number.isInteger(v) && v >= 0 && v <= MAX_CHANGES) out.changes = v;
    if (key === 'choice' && FEEDBACK_CHOICES.includes(v)) out.choice = v;
  }
  return out;
}

// The fields every record about this browser carries, so the analysis can exclude on them.
function visitFields(ctx) {
  return {
    browser_id: ctx.browserId,
    session_id: ctx.sessionId,
    src: ctx.src,
    is_internal: !!ctx.isInternal,
    is_test: !!ctx.isTest,
    webdriver: !!ctx.webdriver,
    device: ctx.device === 'mobile' ? 'mobile' : 'desktop',
  };
}

/** One event, or null for a name the page may not send. `ctx` holds the ids and flags of this visit. */
export function buildEvent(name, props, ctx) {
  if (!EVENT_NAMES.includes(name)) return null;
  return {
    schema_version: SCHEMA_VERSION,
    event_id: ctx.newId(),
    name,
    at: new Date(ctx.now()).toISOString(),
    ...visitFields(ctx),
    props: cleanProps(name, props),
  };
}

export function normalizeEmail(email) {
  return String(email || '').replace(CONTROL_RE, '').trim().toLowerCase();
}

/** True for an address on a domain reserved for testing; the server flags such applications. */
export function isTestEmail(email) {
  const domain = normalizeEmail(email).split('@').pop() || '';
  return TEST_DOMAINS.some((d) => domain === d || domain.endsWith('.' + d))
    || TEST_TLDS.some((t) => domain === t || domain.endsWith('.' + t));
}

/** Field errors for the beta form; empty when it can be sent. */
export function validateApplication({ email, consent }) {
  const errors = {};
  const e = normalizeEmail(email);
  if (!e) errors.email = '이메일을 적어 주세요.';
  else if (e.length > 254 || !EMAIL_RE.test(e)) errors.email = '이메일 형식을 확인해 주세요.';
  if (consent !== true) errors.consent = '동의해야 신청할 수 있어요.';
  return errors;
}

export function buildApplication({ email, consentVersion = CONSENT_VERSION }, ctx) {
  return {
    application_id: ctx.newId(),
    email: normalizeEmail(email),
    ...visitFields(ctx),
    consent: true,
    consent_version: consentVersion,
  };
}

export function cleanText(text) {
  return String(text || '').replace(CONTROL_RE, '').trim().slice(0, TEXT_MAX);
}

// Feedback carries no browser id: its free text stays apart from the funnel.
export function buildFeedback({ choice, text }, ctx) {
  const message = cleanText(text);
  if (!FEEDBACK_CHOICES.includes(choice) && (choice !== 'general' || !message)) return null;
  return { feedback_id: ctx.newId(), choice, text: message, is_test: !!ctx.isTest };
}

export const wire = {
  events: (events) => ({ v: WIRE_VERSION, kind: 'events', events }),
  application: (r) => ({ v: WIRE_VERSION, kind: 'application', record: r }),
  feedback: (r) => ({ v: WIRE_VERSION, kind: 'feedback', record: r }),
};
