// 관리 › 보호 일정 and + › 보호 일정 as iOS's LifeFrameEditing.swift: the list's groups, order, and words, what the
// editor says and what 저장 writes, and the items + › 보호 일정 adds (C42–C62, A16, A60), through their pure functions.
import test from 'node:test';
import assert from 'node:assert/strict';
import { emptyData } from '../core/model.js';
import * as F from '../app/manage/life-logic.js';
import * as L from '../app/manage/logic.js';
import * as S from '../app/manage/start-logic.js';

const TODAY = '2026-12-10';
const ALL = [0, 1, 2, 3, 4, 5, 6];
const OFF = F.periodOf(null, null, TODAY);

function life(id, extra = {}) {
  return { id, title: id, days: [0, 1, 2, 3, 4], start: 540, end: 600, need: null, from: null, to: null, travelBefore: 0, travelAfter: 0, category: null, project: null, ...extra };
}
const sleep = (id, extra = {}) => life(id, { title: '수면', days: ALL, start: 23 * 60, end: 31 * 60, ...extra });
const data = (items) => ({ ...emptyData(), life: items });
const times = (f) => [f.start, f.end, f.need];
const dates = (f) => [f.from, f.to];

test('the list keeps 고정 and 유동 apart; 수면 first, then by name, then by the first day shown (Monday first) and the start (C42, C46)', () => {
  const sundayNight = sleep('sun', { days: [6] });
  const mondayNight = sleep('mon', { days: [0] });
  const breakfast = life('breakfast', { title: '아침', start: 7 * 60, end: 8 * 60 });
  const wednesday = life('wed', { title: '수업', days: [2], start: 9 * 60, end: 12 * 60 });
  const monday = life('mon-class', { title: '수업', days: [0], start: 13 * 60, end: 15 * 60 });
  const lunch = life('lunch', { title: '점심', days: ALL, start: 0, end: 1440, need: 60 });
  const { fixed, flexible } = L.lifeList(data([breakfast, wednesday, sundayNight, lunch, monday, mondayNight]));
  assert.deepEqual(fixed.map((f) => f.id), ['mon', 'sun', 'mon-class', 'wed', 'breakfast']);
  assert.deepEqual(flexible.map((f) => f.id), ['lunch']);
});

test('a row reads its days with ·, a 수면 its nights and length, a 유동 one 하루 중 어딘가 or its 시간대, and a 기간 without the year (C44, C45)', () => {
  assert.deepEqual(L.lifeText(life('class', { days: [0, 2, 4], start: 540, end: 720, from: '2026-09-01', to: '2027-02-19' })),
    { days: '월·수·금', time: '09:00–12:00', period: '9월 1일~2월 19일' });
  assert.deepEqual(L.lifeText(sleep('night', { end: 31 * 60 + 30 })), { days: '매일', time: '23:00–07:30 · 8시간 30분', period: null });
  assert.deepEqual(L.lifeText(sleep('late', { days: [6], start: 60, end: 540 })).days, '토', 'a 수면 after midnight reads as the night before');
  assert.equal(L.lifeText(sleep('week', { days: [0, 1, 2, 3, 6] })).days, '일·월·화·수·목');
  assert.deepEqual(L.lifeText(life('lunch', { days: [5, 6], start: 0, end: 1440, need: 60, to: '2026-06-30' })),
    { days: '주말', time: '하루 중 어딘가 · 약 1시간', period: '6월 30일까지' });
  assert.deepEqual(L.lifeText(life('meal', { start: 690, end: 840, need: 45, from: '2027-03-02' })),
    { days: '평일', time: '11:30–14:00 사이 · 약 45분', period: '3월 2일부터' });
  assert.equal(L.lifeText(sleep('nap', { start: 22 * 60, end: 31 * 60, need: 420 })).time, '22:00–07:00 사이 · 약 7시간');
  assert.equal(L.lifeText(life('x', { days: [0, 6] })).days, '월·일');
});

test('the editor opens a stored item as it is, and 저장 stays off until something changes (C60)', () => {
  const cls = life('class', { title: '수업', days: [0, 2, 4], start: 540, end: 720, travelBefore: 15 });
  const d = F.editDraft(cls, TODAY);
  assert.deepEqual([d.title, d.days, d.start, d.end, d.need, d.band], ['수업', [0, 2, 4], 540, 720, null, false]);
  assert.deepEqual(F.editResult(data([cls]), d), { doc: cls, message: null, canSave: false, dropped: null });
  const renamed = F.editResult(data([cls]), { ...d, title: ' 전공 수업 ' });
  assert.equal(renamed.canSave, true);
  assert.deepEqual(renamed.doc, { ...cls, title: '전공 수업' });
  assert.equal(F.editResult(data([cls]), { ...d, title: '수업 ' }).canSave, false, 'a name that trims to the stored one is no change');
});

test('the editor says what is wrong in iOS order and keeps 저장 off (C58)', () => {
  const cls = life('class', { title: '수업' });
  const d = F.editDraft(cls, TODAY);
  const say = (change) => F.editResult(data([cls]), { ...d, ...change });
  assert.equal(say({ days: [], title: '' }).message, '요일을 하나 이상 골라 주세요.');
  assert.equal(say({ title: '  ' }).message, '이름을 입력해 주세요.');
  assert.equal(say({ end: 540 }).message, '시작과 끝을 다르게 정해 주세요.');
  const banded = F.selectLevel({ ...d, band: true }, 'flexible');
  assert.equal(say({ ...banded, need: 90 }).message, '필요한 시간은 시간대보다 길 수 없어요.');
  assert.equal(say({ ...banded, end: 540 }).message, '시작과 끝을 다르게 정해 주세요.');
  assert.equal(say({ period: { on: true, start: '2027-01-10', end: '2027-01-09' } }).message, '끝나는 날은 시작하는 날보다 앞설 수 없어요.');
  for (const change of [{ days: [] }, { title: '' }, { end: 540 }, { ...banded, need: 90 }]) {
    assert.deepEqual([say(change).canSave, say(change).doc], [false, null]);
  }
});

test('유동 keeps a length free in the whole day or inside a 시간대, and switching keeps as much time as before (C49)', () => {
  const cls = life('class', { title: '수업', start: 540, end: 630 });
  const d = F.selectLevel(F.editDraft(cls, TODAY), 'flexible');
  assert.equal(d.need, 90);
  assert.deepEqual([F.editView(d).note, F.editView(d).showsTimes, F.editView(d).needTitle],
    ['하루 중 어딘가에 정한 시간을 한 번에 이어서 비워 둬요.', false, '필요한 시간']);
  assert.deepEqual(times(F.editResult(data([cls]), d).doc), [0, 1440, 90]);
  const banded = { ...d, band: true };
  const v = F.editView(banded);
  assert.deepEqual([v.note, v.startTitle, v.endTitle, v.needTitle],
    ['시간대 안에서 정한 시간을 한 번에 이어서 비워 둬요.', '시간대 시작', '시간대 끝', '그 안에서 필요한 시간']);
  assert.deepEqual(times(F.editResult(data([cls]), banded).doc), [540, 630, 90]);
  const back = F.selectLevel(d, 'fixed');
  assert.equal(F.editView(back).note, '이 시간을 모두 비워 둬요.');
  assert.equal(F.editResult(data([cls]), back).canSave, false, 'back to 고정 with the same times is no change');
  // A 유동 item with no 시간대 opens at 09:00 for its length, so turning one on shows valid times at once.
  const lunch = life('lunch', { title: '점심', days: ALL, start: 0, end: 1440, need: 60 });
  const open = F.editDraft(lunch, TODAY);
  assert.deepEqual([open.start, open.end, open.band], [540, 600, false]);
  assert.equal(F.editResult(data([lunch]), open).canSave, false);
  assert.deepEqual(times(F.editResult(data([lunch]), { ...open, band: true }).doc), [540, 600, 60]);
  assert.equal(F.selectLevel(F.selectLevel(open, 'fixed'), 'flexible').need, 60, '유동 again takes the stored length');
});

test('이동 시간 belongs to a 고정 item that is not 수면, and a save that ends it says so (C55)', () => {
  const cls = life('class', { title: '수업', travelBefore: 30, travelAfter: 15 });
  const d = F.editDraft(cls, TODAY);
  assert.equal(F.editView(d).keepsTravel, true);
  assert.equal(F.editResult(data([cls]), { ...d, travelBefore: 0, travelAfter: 45 }).doc.travelAfter, 45);
  const flexible = F.selectLevel(d, 'flexible');
  assert.equal(F.editView(flexible).keepsTravel, false);
  const saved = F.editResult(data([cls]), flexible);
  assert.deepEqual([saved.doc.travelBefore, saved.doc.travelAfter, saved.dropped], [0, 0, '저장하면 이동 시간이 빠져요.']);
});

test('수면 is edited by the nights it starts: its times decide the stored day, and it takes no 이동 시간 or new 기간 (C52, C54)', () => {
  const late = sleep('late', { days: [6], start: 60, end: 540 });
  const d = F.editDraft(late, TODAY);
  assert.deepEqual(d.days, [5], 'Saturday night after midnight is stored on Sunday and shown on Saturday');
  const v = F.editView(d);
  assert.deepEqual([v.sleep, v.startTitle, v.endTitle, v.keepsTravel], [true, '자는 시간', '일어나는 시간', false]);
  const earlier = F.editResult(data([late]), { ...d, start: 23 * 60, end: 7 * 60 });
  assert.deepEqual([earlier.doc.days, earlier.doc.start, earlier.doc.end], [[5], 1380, 1860]);
  const cls = life('class', { title: '수업', travelBefore: 30, from: '2026-09-01', to: '2026-12-19' });
  const renamed = F.editResult(data([cls]), { ...F.editDraft(cls, TODAY), title: '수면' });
  assert.equal(renamed.dropped, '저장하면 이동 시간과 기간이 빠져요.');
  assert.deepEqual([renamed.doc.travelBefore, ...dates(renamed.doc)], [0, null, null]);
  const kept = sleep('kept', { from: '2026-12-01' });
  assert.deepEqual(dates(F.editResult(data([kept]), { ...F.editDraft(kept, TODAY), start: 22 * 60 }).doc), ['2026-12-01', null],
    'a 수면 stored with a 기간 keeps it');
});

test('no change or deletion may leave a night that had 수면 without one (C59, C61)', () => {
  const night = sleep('night');
  const d = F.editDraft(night, TODAY);
  const noMonday = F.editResult(data([night]), { ...d, days: [1, 2, 3, 4, 5, 6] });
  assert.deepEqual([noMonday.message, noMonday.canSave], ['월에 잠드는 수면이 없어져요. 그 요일을 먼저 다른 수면에 넣어 주세요.', false]);
  assert.equal(F.editResult(data([night]), { ...d, title: '낮잠' }).message, '매일 잠드는 수면이 없어져요. 그 요일을 먼저 다른 수면에 넣어 주세요.');
  assert.equal(F.editResult(data([night]), { ...d, days: [1, 2, 3, 4, 5] }).message, '일·월에 잠드는 수면이 없어져요. 그 요일을 먼저 다른 수면에 넣어 주세요.');
  const monday = sleep('monday', { days: [0], start: 22 * 60, end: 30 * 60 });
  assert.equal(F.editResult(data([night, monday]), { ...d, days: [1, 2, 3, 4, 5, 6] }).canSave, true);
  assert.equal(F.deleteRefusal(data([night]), 'night'), '매일 잠드는 수면이 없어져요. 그 요일을 먼저 다른 수면에 넣어 주세요.');
  assert.equal(F.deleteRefusal(data([night, life('class')]), 'class'), null);
});

test('기간 opens as stored, one with an open end stays as it is until changed, and a new one runs 90 days from today (C56)', () => {
  assert.deepEqual(OFF, { on: false, start: TODAY, end: '2027-03-10' });
  assert.deepEqual(F.periodOf('2026-12-01', null, TODAY), { on: true, start: '2026-12-01', end: '2027-03-10' });
  assert.deepEqual(F.periodOf(null, '2027-01-31', TODAY), { on: true, start: TODAY, end: '2027-01-31' });
  assert.deepEqual(F.periodOf('2027-05-01', null, TODAY), { on: true, start: '2027-05-01', end: '2027-05-01' });
  const term = life('term', { title: '수업', from: '2026-12-01' });
  const d = F.editDraft(term, TODAY);
  assert.deepEqual(dates(F.editResult(data([term]), { ...d, title: '전공' }).doc), ['2026-12-01', null]);
  assert.deepEqual(dates(F.editResult(data([term]), { ...d, period: { ...d.period, end: '2027-01-31' } }).doc), ['2026-12-01', '2027-01-31']);
  assert.deepEqual(dates(F.editResult(data([term]), { ...d, period: { ...d.period, on: false } }).doc), [null, null]);
});

test('picking a project takes its 카테고리; 없음 or a project without one keeps the 카테고리 there is', () => {
  const d = { category: 'mine', project: null };
  assert.deepEqual(F.withProject(d, { key: 'p', category: 'study' }), { category: 'study', project: 'p' });
  assert.deepEqual(F.withProject(d, { key: 'q', category: null }), { category: 'mine', project: 'q' });
  assert.deepEqual(F.withProject({ category: 'study', project: 'p' }, null), { category: 'study', project: null });
});

test('+ › 보호 일정 starts 고정, every day 09:00–10:00, and 추가 stays off until its name and times can be kept (A16, A60)', () => {
  const d = F.addDraft();
  assert.deepEqual([d.level, d.pattern.mode, d.pattern.rows[0].start, d.pattern.rows[0].end], ['fixed', 'everyDay', 540, 600]);
  assert.equal(F.addItems(d, OFF), null);
  const named = F.withTitle(d, ' 수업 ');
  assert.deepEqual(F.addItems(named, OFF), [{ title: '수업', days: ALL, start: 540, end: 600, need: null, from: null, to: null,
    travelBefore: 0, travelAfter: 0, category: null, project: null }]);
  named.pattern.rows[0].end = 540;
  assert.equal(F.addItems(named, OFF), null, 'a 고정 row needs a start apart from its end');
});

test('평일/주말 and 요일별 지정 keep a time per group of days, each group its own item (A60)', () => {
  const d = F.withTitle(F.addDraft(), '운동');
  d.pattern = S.selectMode(d.pattern, 'weekdayWeekend');
  Object.assign(d.pattern.rows[1], { start: 600, end: 720 });
  assert.deepEqual(F.addItems(d, OFF).map((x) => [x.days, x.start, x.end]), [[[0, 1, 2, 3, 4], 540, 600], [[5, 6], 600, 720]]);
  d.pattern = S.selectMode(d.pattern, 'custom');
  assert.equal(F.addItems(d, OFF), null, '요일별 지정 starts with a row with no days');
  d.pattern.rows[0].days = [0, 2];
  // iOS counts its weekday numbers from Sunday (1), so 일 comes first while it has no time, then 월 to 토.
  assert.deepEqual(F.addRow({ ...d.pattern, rows: [{ ...d.pattern.rows[0], days: [6, 0] }] }).rows[1].days, [1], 'with 일 taken, the first free day from 월');
  d.pattern = F.addRow(d.pattern);
  assert.deepEqual(d.pattern.rows[1].days, [6], 'a new row takes the first day still without a time, 일 first as iOS');
  assert.equal(F.addItems(d, OFF).length, 2);
  d.pattern.rows[1].days = [0, 1];
  assert.equal(F.addItems(d, OFF), null, 'a day in two rows cannot be kept');
  const third = F.addRow(d.pattern);
  const after = F.addRow({ ...third, rows: third.rows.filter((r) => r !== third.rows[1]) });
  assert.equal(new Set(after.rows.map((r) => r.id)).size, after.rows.length, 'a row added after one is deleted takes an id of its own');
});

test('named 수면, the rows are nights: 평일/주말 are 일–목 and 금·토, the times decide the stored days, and no 기간 is kept (A60, C52)', () => {
  const d = F.addDraft();
  d.pattern = S.selectMode(d.pattern, 'weekdayWeekend');
  const named = F.withTitle(d, '수면');
  assert.deepEqual(named.pattern.rows.map((r) => r.days), [[6, 0, 1, 2, 3], [4, 5]]);
  const v = F.addView(named);
  assert.deepEqual([v.dayNote, v.startTitle, v.endTitle, v.travelRows, v.offersBand],
    ['요일은 잠드는 날이에요. 자정 넘어 낮 12시 전에 잠들면 전날로 쳐요.', '자는 시간', '일어나는 시간', false, false]);
  Object.assign(named.pattern.rows[0], { start: 23 * 60, end: 7 * 60 });
  Object.assign(named.pattern.rows[1], { start: 30, end: 9 * 60 });
  assert.deepEqual(F.addItems(named, { on: true, start: TODAY, end: '2027-01-31' }).map((x) => [x.title, x.days, x.start, x.end, ...dates(x)]),
    [['수면', [0, 1, 2, 3, 6], 1380, 1860, null, null], ['수면', [5, 6], 30, 540, null, null]]);
  assert.deepEqual(F.withTitle(named, '낮잠').pattern.rows.map((r) => [r.days, r.start]), [[[0, 1, 2, 3, 4], 1380], [[5, 6], 30]]);
  const flexible = F.addView({ ...named, level: 'flexible' });
  assert.deepEqual([flexible.band, flexible.offersBand, flexible.startTitle], [true, false, '시간대 시작'], 'a 유동 수면 always has a 시간대');
});

test('유동 without a 시간대 keeps its length anywhere in the day; with one, inside it and never longer (C49, A60)', () => {
  const d = { ...F.withTitle(F.addDraft(), '점심'), level: 'flexible' };
  assert.equal(F.rowNeed(d.pattern.rows[0]), 60, 'a row keeps its whole range until a length is picked');
  const v = F.addView(d);
  assert.deepEqual([v.offersBand, v.showsTimes, v.needTitle, v.note, v.travelRows],
    [true, false, '필요한 시간', '하루 중 어딘가에 정한 시간을 한 번에 이어서 비워 둬요.', false]);
  assert.deepEqual(F.addItems(d, OFF).map(times), [[0, 1440, 60]]);
  d.pattern.rows[0].need = 90;
  assert.deepEqual(F.addItems(d, OFF).map(times), [[0, 1440, 90]]);
  const banded = { ...d, band: true };
  Object.assign(banded.pattern.rows[0], { start: 11 * 60, end: 14 * 60 });
  assert.deepEqual([F.addView(banded).needTitle, F.addView(banded).showsTimes], ['그 안에서 필요한 시간', true]);
  assert.deepEqual(F.addItems(banded, OFF).map(times), [[660, 840, 90]]);
  banded.pattern.rows[0].need = 240;
  assert.equal(F.addItems(banded, OFF), null);
});

test('a 고정 row keeps the 이동 시간 given to it, and the 기간 and 카테고리 go to every item that is not 수면 (C55, A61)', () => {
  const d = { ...F.withTitle(F.addDraft(), '수업'), category: 'study' };
  Object.assign(d.pattern.rows[0], { travelBefore: 30, travelAfter: 15 });
  assert.equal(F.addView(d).travelRows, true);
  const [item] = F.addItems(d, { on: true, start: '2027-03-02', end: '2027-06-19' });
  assert.deepEqual([item.travelBefore, item.travelAfter, ...dates(item), item.category], [30, 15, '2027-03-02', '2027-06-19', 'study']);
  const flexible = { ...d, level: 'flexible' };
  assert.equal(F.addView(flexible).travelRows, false);
  assert.deepEqual(F.addItems(flexible, OFF).map((x) => [x.travelBefore, x.travelAfter]), [[0, 0]]);
});

test('추가 adds next to what is stored and skips an item stored the same way; a 기간 ending before it starts is refused at the save', () => {
  const stored = life('stored', { title: 'Yoga', days: ALL, category: 'a' });
  const same = { ...stored, id: 'n1', title: 'yoga', category: 'b', project: 'p' };
  const later = { ...stored, id: 'n2', start: 600, end: 660 };
  assert.deepEqual(F.additions([stored], [same, later]).map((x) => x.id), ['n2']);
  assert.deepEqual(F.additions([], [same, { ...same, id: 'n3' }]).map((x) => x.id), ['n1'], 'the same item twice is added once');
  assert.equal(F.periodInverted([{ from: '2027-01-10', to: '2027-01-09' }]), true);
  assert.equal(F.periodInverted([{ from: '2027-01-10', to: '2027-01-10' }, { from: null, to: null }]), false);
});
