// Record 완료, 일부, or 못 함 with the actual time spent. Every write can be taken back from its toast.

import { RECORD_STATUSES } from '../../core/model.js';
import { makeRecord } from '../../core/week.js';
import { now } from '../clock.js';
import { openItem } from '../shell.js';
import { store } from '../store.js';
import { track } from '../track.js';
import { button, errorLine, field, h, josa, openSheet, segmented, toast } from '../ui.js';
import { dayTitle, duration, range } from './words.js';

const CHOICES = Object.entries(RECORD_STATUSES);

async function undoLast() {
  const out = await store.undo();
  if (!out.ok) toast('되돌릴 수 없어요.');
}

/** Writes the record of `row` ({ ref, title }) and offers 되돌리기. */
export async function saveRecord(row, status, minutes = null) {
  const record = makeRecord(store.data, row.ref, status, minutes, now().toISOString());
  if (!record) {
    toast('일정을 찾을 수 없어요.');
    return;
  }
  const label = RECORD_STATUSES[status];
  await store.write({ put: { records: [record] } }, {
    undo: '기록',
    log: { kind: 'record', summary: `${row.title}${josa(row.title, '을/를')} ${label}${josa(label, '으로/로')} 기록했어요.` },
  });
  track('app_record_saved');
  toast(`${label}${josa(label, '으로/로')} 기록했어요.`, { label: '되돌리기', run: undoLast });
}

async function clearRecord(row) {
  await store.write({ remove: { records: [row.record.id] } }, {
    undo: '기록 지우기', log: { kind: 'record', summary: `${row.title} 기록 삭제` },
  });
  toast('기록을 지웠어요.', { label: '되돌리기', run: undoLast });
}

/** Lengths from 5분 by 5분 up to `max`, keeping `keep` when it is off that step. */
function steps(max, keep) {
  const out = [];
  for (let m = 5; m <= max; m += 5) out.push(m);
  if (keep && !out.includes(keep)) out.push(keep);
  return out.sort((a, b) => a - b);
}

/**
 * The sheet for one block or 일정: row { type 'plan'|'event', id, ref, title, start, end, minutes, record }. 완료 keeps
 * the minutes only when one is picked; 일부 needs them, at most the plan.
 */
export function openRecord(row) {
  let status = row.record?.status ?? 'done';
  let doneMinutes = row.record?.status === 'done' ? row.record.minutes : null;
  let partMinutes = row.record?.status === 'partial' ? row.record.minutes : null;
  const half = Math.max(5, Math.floor(row.minutes / 2 / 5) * 5);
  openSheet({
    title: row.title,
    render(body, close) {
      const error = errorLine();
      const minutesHost = h('div');
      const drawMinutes = () => {
        minutesHost.textContent = '';
        if (status === 'missed') return;
        const select = h('select', { class: 'select' });
        if (status === 'done') {
          select.append(h('option', { value: '', selected: doneMinutes == null }, `계획대로 ${duration(row.minutes)}`));
          for (const m of steps(Math.max(row.minutes * 2, row.minutes + 60), doneMinutes)) select.append(h('option', { value: String(m), selected: m === doneMinutes }, duration(m)));
          select.addEventListener('change', () => { doneMinutes = select.value === '' ? null : Number(select.value); });
        } else {
          const value = partMinutes ?? Math.min(half, row.minutes);
          partMinutes = value;
          for (const m of steps(row.minutes, partMinutes)) select.append(h('option', { value: String(m), selected: m === value }, duration(m)));
          select.addEventListener('change', () => { partMinutes = Number(select.value); });
        }
        minutesHost.append(field('실제 시간', select));
      };
      body.append(
        h('p', { class: 'note record__when' }, `${dayTitle(row.start.slice(0, 10))} ${range(row.start, row.end)}`),
        h('div', { class: 'form record__form' },
          segmented({ options: CHOICES, value: status, label: '기록', onChange: (v) => { status = v; drawMinutes(); } }),
          minutesHost,
          error),
        h('div', { class: 'actions' },
          button('저장', async () => {
            if (status === 'partial' && !(partMinutes > 0)) { error.show('실제로 쓴 시간을 선택하세요.'); return; }
            close();
            await saveRecord(row, status, status === 'done' ? doneMinutes : status === 'partial' ? partMinutes : null);
          }, { kind: 'primary', wide: true }),
          row.record ? button('기록 지우기', async () => { close(); await clearRecord(row); }, { kind: 'quiet', wide: true }) : null,
          button(row.type === 'event' ? '일정 보기' : '계획 보기', () => {
            close();
            if (!openItem(row.type === 'event' ? 'event' : 'plan', row.id)) toast('Plan에서 확인할 수 있어요.');
          }, { kind: 'plain' })),
      );
      drawMinutes();
    },
  });
}
