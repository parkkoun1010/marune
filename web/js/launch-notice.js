import { LAUNCH_CONSENT_VERSION, validateApplication } from './records.js?v=20261207-landing-feedback';

const key = 'marune.launchNoticeSeen';

export function launchNoticeSeen() {
  try { return localStorage.getItem(key) === '1'; }
  catch { return false; }
}

export function rememberLaunchNotice() {
  try { localStorage.setItem(key, '1'); }
  catch { /* The card can still be dismissed for this page. */ }
}

export function bindLaunchSignup(form, funnel) {
  const confirmation = document.createElement('dialog');
  confirmation.className = 'launch-confirm';
  confirmation.id = 'launch-confirm';
  confirmation.setAttribute('aria-labelledby', 'launch-confirm-title');
  confirmation.innerHTML = `
    <form method="dialog">
      <h2 id="launch-confirm-title">출시 알림을 받으시겠어요?</h2>
      <p>입력한 이메일은 iOS 앱 출시와 3개월 무료 혜택을 안내하는 데 써요. 안내가 끝나면 지우고, 늦어도 2027년 6월 30일까지 보관해요.</p>
      <p>만 14세 이상이면 신청할 수 있어요. 동의한 분에게만 출시 안내 메일을 보내요. 신청을 취소하려면 parkkoun1010@gmail.com으로 연락해 주세요.</p>
      <div class="launch-confirm__actions">
        <button class="btn btn--quiet" type="submit" value="cancel" autofocus>취소</button>
        <button class="btn btn--primary" type="submit" value="agree">동의하고 신청</button>
      </div>
    </form>`;
  document.body.append(confirmation);

  const email = form.elements.email;
  const error = form.querySelector('[data-email-error]');
  const submit = form.querySelector('button[type="submit"]');
  const status = form.querySelector('[role="status"]');
  let pendingEmail;
  form.addEventListener('submit', (event) => {
    event.preventDefault();
    if (submit.disabled) return;
    const { email: emailError } = validateApplication({ email: email.value });
    error.textContent = emailError ?? '';
    error.hidden = !emailError;
    if (emailError) {
      email.setAttribute('aria-invalid', 'true');
      email.focus();
      return;
    }
    email.removeAttribute('aria-invalid');
    pendingEmail = email.value;
    confirmation.returnValue = '';
    confirmation.showModal();
  });
  function showStatus(text, state = '') {
    status.textContent = text;
    status.className = state ? `status is-${state}` : 'status';
  }
  confirmation.addEventListener('close', async () => {
    const address = pendingEmail;
    pendingEmail = undefined;
    if (confirmation.returnValue !== 'agree') return;
    if (!funnel.sends) {
      showStatus('미리보기에서는 신청을 저장하지 않아요.', 'warn');
      return;
    }
    submit.disabled = true;
    showStatus('신청을 보내는 중…');
    const result = await funnel.apply(address, LAUNCH_CONSENT_VERSION);
    submit.disabled = false;
    if (result.ok) {
      rememberLaunchNotice();
      showStatus('신청했어요. 출시 소식과 혜택을 이메일로 알려요.', 'ok');
      form.reset();
    } else showStatus('신청을 보내지 못했어요. 다시 시도해 주세요.', 'warn');
  });
}
