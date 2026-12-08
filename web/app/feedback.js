import { siteFunnel } from '../js/funnel.js';
import { TEXT_MAX } from '../js/records.js';
import { errorLine, h, openSheet } from './ui.js';

export function openAppFeedback() {
  const funnel = siteFunnel();
  openSheet({ title: '의견 남기기', className: 'sheet--feedback', render(body) {
    const message = h('textarea', { 'aria-label': '의견', placeholder: '사용하면서 불편했던 점이나 필요한 기능', maxlength: TEXT_MAX, rows: 4 });
    const error = errorLine();
    const status = h('p', { class: 'feedback-status', role: 'status' });
    const send = h('button', { class: 'btn btn--primary btn--wide', type: 'submit' }, '보내기');

    async function submit(event) {
      event.preventDefault();
      if (send.disabled) return;
      const text = message.value.trim();
      error.show(null);
      status.textContent = '';
      if (!text) {
        error.show('의견을 입력해 주세요.');
        message.focus();
        return;
      }
      if (!funnel.sends) {
        status.textContent = '미리보기에서는 의견을 보낼 수 없어요.';
        return;
      }
      const form = event.currentTarget;
      message.readOnly = true;
      send.disabled = true;
      status.textContent = '보내는 중…';
      const result = await funnel.feedback('general', text);
      send.disabled = false;
      message.readOnly = false;
      status.textContent = result.ok ? '의견을 보냈어요.' : '의견을 보내지 못했어요. 다시 시도해 주세요.';
      if (result.ok) form.reset();
    }

    body.append(h('form', { class: 'form', onsubmit: submit }, message, error, send, status));
  } });
}
