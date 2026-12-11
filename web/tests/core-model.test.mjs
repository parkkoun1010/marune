// The stored model's boundary and its writes: the example data, backup files, and patches with their 되돌리기.
// Run from web/: node --test tests/core-model.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import * as PRESET from '../demo/preset.js';
import { SCHEMA, exampleWeek, fromPreset, makeBackup, parseBackup, recordId } from '../core/model.js';
import { applyPatch, undoEntry, undoProblem } from '../core/patch.js';
import { makeRecord, saveEvent, stampWeek } from '../core/week.js';

const WEEK = '2026-12-07';

function example() {
  const data = fromPreset(PRESET, WEEK, '2026-12-06T00:00:00.000Z');
  data.weeks = [stampWeek(data, WEEK, '2026-12-06T00:00:00.000Z')];
  return data;
}

test('the example week has no slot or 보호 일정 over another, so the 보통 주 editor accepts every slot as it is', () => {
  const data = example();
  const spans = [...data.slots, ...data.life].flatMap((s) => s.days.map((d) => ({ id: s.id, d, start: s.start, end: s.end })));
  for (const a of spans) {
    const clash = spans.find((b) => b.id !== a.id && b.d === a.d && b.start < a.end && a.start < b.end);
    assert.equal(clash, undefined, `${a.id} on day ${a.d} meets ${clash?.id}`);
  }
});

test('the example\'s deadlines fall in the week it starts in, or the next one on a Sunday', () => {
  assert.equal(exampleWeek(new Date(2026, 11, 9, 10)), '2026-12-07'); // a Wednesday
  assert.equal(exampleWeek(new Date(2026, 11, 13, 20)), '2026-12-14'); // a Sunday evening
  const data = fromPreset(PRESET, '2026-12-14');
  assert.deepEqual(data.tasks.map((t) => t.due), ['2026-12-17T18:00', '2026-12-20T23:59', '2026-12-16T23:59']);
});

test('a backup reads back as the same data', () => {
  const data = example();
  data.categories[0].icon = 'paintpalette.fill';
  const text = JSON.stringify(makeBackup(data, '2026-12-06T09:00:00.000Z'));
  const out = parseBackup(text);
  assert.equal(out.ok, true);
  for (const c of Object.keys(out.data)) assert.deepEqual(out.data[c], data[c], c);
});

test('a backup that is not whole and right is refused with a reason, field by field', () => {
  const good = makeBackup(example());
  const broken = (edit) => { const doc = structuredClone(good); edit(doc); return parseBackup(JSON.stringify(doc)); };
  assert.equal(parseBackup('not json').ok, false);
  assert.equal(broken((d) => { d.app = 'something-else'; }).ok, false);
  assert.match(broken((d) => { d.schema = SCHEMA + 1; }).error, /이 앱 버전에서 지원하지 않는 백업이에요/);
  assert.match(broken((d) => { d.data.categories[0].color = 'blue'; }).error, /카테고리 목록의 1번째/);
  assert.match(broken((d) => { d.data.slots[3].days = [7]; }).error, /평소 시간표 칸 목록의 4번째/);
  assert.match(broken((d) => { d.data.slots[0].end = d.data.slots[0].start; }).error, /평소 시간표 칸 목록의 1번째/);
  assert.match(broken((d) => { d.data.tasks.push(structuredClone(d.data.tasks[0])); }).error, /중복 항목/);
  assert.match(broken((d) => { d.data.weeks[0].plans[0].state = 'gone'; }).error, /주 목록의 1번째/);
  // A reference to an item the file lacks is kept; it reads as none.
  assert.equal(broken((d) => { d.data.tasks[0].project = 'missing'; }).ok, true);
});

test('a patch replaces docs in place, adds new ones last, and removes by id', () => {
  const data = { ...example(), events: [{ id: 'a' }, { id: 'b' }, { id: 'c' }] };
  const out = applyPatch(data, { put: { events: [{ id: 'b', x: 1 }, { id: 'd' }] }, remove: { events: ['a'] } });
  assert.deepEqual(out.events, [{ id: 'b', x: 1 }, { id: 'c' }, { id: 'd' }]);
  assert.equal(out.slots, data.slots);
  assert.throws(() => applyPatch(data, { put: { nothing: [] } }));
});

test('되돌리기 restores what a change replaced, and refuses once it changed again or a plan it touched got a record', () => {
  const data = example();
  const event = { id: 'e1', title: '친구 약속', start: '2026-12-09T18:00', end: '2026-12-09T22:00', category: null, project: null, location: '', notes: '' };
  const saved = saveEvent(data, event, '2026-12-07T07:00');
  const entry = undoEntry(data, saved.patch, '일정 추가');
  const after = applyPatch(data, saved.patch);
  assert.equal(undoProblem(after, entry), null);
  const undone = applyPatch(after, entry.before);
  assert.deepEqual(undone.events, data.events);
  assert.deepEqual(undone.weeks, data.weeks);

  const moved = applyPatch(after, { put: { events: [{ ...event, title: '다른 약속' }] } });
  assert.equal(undoProblem(moved, entry), 'changed');

  const pushedId = saved.pushed[0];
  const record = makeRecord(after, { kind: 'block', id: pushedId }, 'done');
  assert.equal(record.id, recordId({ kind: 'block', id: pushedId }));
  assert.equal(undoProblem(applyPatch(after, { put: { records: [record] } }), entry), 'recorded');
});
