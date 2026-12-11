// + 일정's choice of 새 일정 or 기존 항목, as iOS's DirectAddPillSelector (A20): one form, so the date and the times
// stay as they were when it changes.

import { segmented } from '../ui.js';

export function scheduleSource(value, onChange) {
  return segmented({ label: '일정 종류', value, options: [['new', '새 일정'], ['item', '기존 항목']],
    onChange: (next) => { if (next !== value) onChange(next); } });
}
