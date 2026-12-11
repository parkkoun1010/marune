// Record 완료, 일부, or 못 함, or clear a record, from Today's marks (mark.js), the only place iOS changes one (R57).
// As iOS, a record has no 되돌리기 and no notice: the mark shows it.

import { RECORD_STATUSES } from '../../core/model.js';
import { makeRecord } from '../../core/week.js';
import { now } from '../clock.js';
import { store } from '../store.js';
import { track } from '../track.js';
import { josa, toast } from '../ui.js';

/** Writes the record of `row` ({ ref, title }): 완료 with no minutes, as iOS keeps the plan's length; 일부 with them. */
export async function saveRecord(row, status, minutes = null) {
  const record = makeRecord(store.data, row.ref, status, minutes, now().toISOString());
  if (!record) {
    toast('일정을 찾을 수 없어요.');
    return;
  }
  const label = RECORD_STATUSES[status];
  await store.write({ put: { records: [record] } }, {
    log: { kind: 'record', summary: `${row.title}${josa(row.title, '을/를')} ${label}${josa(label, '으로/로')} 기록했어요.` },
  });
  track('app_record_saved');
}

export async function clearRecord(row) {
  await store.write({ remove: { records: [row.record.id] } }, { log: { kind: 'record', summary: `${row.title} 기록 삭제` } });
}
