// 관리 › 백업 and 변경 기록 as iOS words them (S35, S36, S38, S40, S42, S46, S47, S49): the kind's title, the exact
// moment, what a backup holds, the status of the data, and what is refused. Run from web/:
// node --test tests/settings-backup.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { STATUS, exactMoment, includedCounts, ledgerTitle, restoreError, statusLevel } from '../app/manage/backup-logic.js';
import { SCHEMA, diagnose, emptyData, makeBackup, parseBackup } from '../core/model.js';
import { example } from './reflect-fixture.mjs';

test('a 변경 기록 row is titled by its kind, as iOS titles it', () => {
  assert.equal(ledgerTitle({ kind: 'baseline', summary: '수면 · 항목 1개' }), '계획 기준 변경');
  assert.equal(ledgerTitle({ kind: 'apply', summary: 'x' }), '계획 적용');
  assert.equal(ledgerTitle({ kind: 'schedule', summary: 'x' }), '일정 직접 변경');
  assert.equal(ledgerTitle({ kind: 'record', summary: 'x' }), '실행 결과 기록');
  assert.equal(ledgerTitle({ kind: 'estimate', summary: 'x' }), '예상 시간 조정');
  assert.equal(ledgerTitle({ kind: 'restore', summary: 'x' }), '백업 복원 완료');
  assert.equal(ledgerTitle({ kind: 'undo', summary: '일정 추가 되돌리기' }), '되돌리기');
});

test('a moment reads with its year, month, day, hour and minute, as iOS ko_KR does', () => {
  assert.equal(exactMoment(new Date(2026, 11, 9, 15, 5).toISOString()), '2026년 12월 9일 오후 3:05');
  assert.equal(exactMoment(new Date(2026, 11, 9, 0, 5).toISOString()), '2026년 12월 9일 오전 12:05');
  assert.equal(exactMoment(new Date(2026, 0, 2, 9, 30).toISOString()), '2026년 1월 2일 오전 9:30');
  assert.equal(exactMoment(new Date(2025, 11, 31, 12, 0).toISOString()), '2025년 12월 31일 오후 12:00');
});

test('포함된 항목 lists each kind, 0 too, and 일정 counts 일정, 메모 and plans', () => {
  const data = emptyData();
  assert.deepEqual(includedCounts(data).map(([name, n]) => `${name} ${n}`),
    ['프로젝트 0', '할 일 0', '루틴 0', '일정 0', '실행 기록 0', '변경 기록 0']);
  const full = example();
  const plans = full.weeks.reduce((n, w) => n + w.plans.length, 0);
  assert.equal(includedCounts(full)[3][1], full.events.length + full.memos.length + plans);
});

test('the data reads 정상 until something is wrong, and a prepared restore comes first', () => {
  const healthy = diagnose(emptyData());
  assert.equal(healthy.level, 'healthy');
  assert.equal(healthy.kinds, 11);
  assert.deepEqual(healthy.issues, []);
  assert.equal(statusLevel({ pending: false, report: null }), 'healthy');
  assert.equal(statusLevel({ pending: true, report: healthy }), 'pending');
  assert.deepEqual(STATUS.pending, ['복원 준비됨', '앱을 다시 열면 이 백업으로 복원돼요.']);
  assert.deepEqual(STATUS.blocking, ['복구 필요', '일부 데이터가 맞지 않아서 지금은 데이터를 바꿀 수 없어요.']);
});

test('a record that breaks its rule needs recovery; a repeated 변경 기록 number only needs a look', () => {
  const broken = example();
  broken.life = [{ ...broken.life[0], days: [7] }, ...broken.life.slice(1)];
  const report = diagnose(broken);
  assert.equal(report.level, 'blocking');
  assert.deepEqual(report.issues, [{ severity: 'blocking', collection: 'life' }]);
  const repeated = emptyData();
  const entry = { id: 'c1', seq: 1, at: '2026-12-09T00:00:00.000Z', kind: 'apply', summary: 'x' };
  repeated.changelog = [entry, { ...entry, id: 'c2' }];
  assert.deepEqual(diagnose(repeated), { level: 'warning', kinds: 11, issues: [{ severity: 'warning', collection: 'changelog' }] });
});

test('a newer backup is not supported; any other bad file cannot be read', () => {
  const doc = makeBackup(example());
  doc.schema = SCHEMA + 1;
  const newer = parseBackup(JSON.stringify(doc));
  assert.equal(newer.error, '이 앱 버전에서 지원하지 않는 백업이에요.');
  assert.equal(restoreError(newer.error), '이 앱 버전에서 지원하지 않는 백업이에요.');
  assert.equal(restoreError(parseBackup('not json').error), '백업 파일을 읽을 수 없어요. 다른 파일을 선택해 주세요.');
});
