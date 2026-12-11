// Today's list rows and the 메모 bars draw as iOS's do (MaruneCategoryColorRules.swift, MaruneNowView.swift
// MaruneTodayFlowRow): a fill is the color at a strength over midnight, text takes the dark ink only where the light
// text reads under 4.5:1, a row reads "HH:mm–HH:mm (N분)", and its icon is the kind's on the 카테고리's tile.
// Run from web/: node --test tests/today-list-look.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { darkInk, fillOf } from '../core/look.js';
import { PALETTE } from '../core/model.js';
import { rowIcon, rowTime } from '../app/reflect/logic/today.js';

test('a fill is the color at its strength over midnight, as iOS composites an opacity fill', () => {
  assert.equal(fillOf('#1B76E7', 0.8), 'rgb(23, 96, 190)');
  assert.equal(fillOf('#7A8CC4', 0.3), 'rgb(40, 47, 77)');
});

test('every preset keeps the light text at every strength; a light color of the user\'s takes the dark ink at 0.80', () => {
  for (const color of PALETTE) for (const strength of [0.8, 0.52, 0.3, 0.18]) assert.equal(darkInk(color, strength), false, `${color} ${strength}`);
  assert.equal(darkInk('#FFE14D', 0.8), true);
  // At a 메모's 0.30 the same yellow is dark enough for the light text.
  assert.equal(darkInk('#FFE14D', 0.3), false);
});

test('a row\'s time is "HH:mm–HH:mm (N분)", with the length as iOS writes it (T14)', () => {
  assert.equal(rowTime({ start: '2026-12-09T15:00', end: '2026-12-09T17:00' }), '15:00–17:00 (2시간)');
  assert.equal(rowTime({ start: '2026-12-09T08:00', end: '2026-12-09T08:45' }), '08:00–08:45 (45분)');
  assert.equal(rowTime({ start: '2026-12-09T19:00', end: '2026-12-09T20:30' }), '19:00–20:30 (1시간 30분)');
  // An end at the next midnight reads 00:00, as iOS's HH:mm.
  assert.equal(rowTime({ start: '2026-12-09T23:00', end: '2026-12-10T00:00' }), '23:00–00:00 (1시간)');
});

test('a row\'s icon is its kind\'s, on its 카테고리\'s tile, else slate for 일정 and 보호 일정 and indigo for plans (T14)', () => {
  assert.deepEqual(rowIcon({ type: 'event' }, null), { icon: 'pin', fill: 'rgb(40, 47, 77)', glyph: 'slate' });
  assert.deepEqual(rowIcon({ type: 'life' }, null), { icon: 'shield', fill: 'rgb(40, 47, 77)', glyph: 'slate' });
  assert.deepEqual(rowIcon({ type: 'plan', itemKind: 'routine' }, null), { icon: 'routine', fill: 'rgb(62, 54, 160)', glyph: 'light' });
  assert.deepEqual(rowIcon({ type: 'plan', itemKind: 'task' }, '#067D4D'), { icon: 'checklist', fill: 'rgb(6, 102, 67)', glyph: 'light' });
  assert.deepEqual(rowIcon({ type: 'plan', itemKind: 'project' }, null).icon, 'checklist');
  assert.equal(rowIcon({ type: 'event' }, '#FFE14D').glyph, 'dark');
});
