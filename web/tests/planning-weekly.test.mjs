// 계획 세우기 (P23–P28, P14, T71): the iOS journeys of LeftOutWorkJourneyTests, LevelOrderJourneyTests,
// DeadlineTaskJourneyTests, WeekBoundaryJourneyTests, RemainingTimeJourneyTests, and the presentation cases of
// Phase6HIntentAndPlanningCommandTests, on the web's stored model. Each test names the Swift test it ports.
import test from 'node:test';
import assert from 'node:assert/strict';
import { planWeek, applyWeek, weekAttention, proposalRows } from '../core/planning/weekly.js';
import { rowTimeText } from '../core/planning/words.js';
import { MONDAY, emptyData, task, routine, project, life, event, planOf, weekDoc, record } from './planning-fixture.mjs';

// PersonalMVPJourney's Thursday 21:00, on the same weekday of the fixture's week: Thursday is 2026-12-10.
const THU = new Date(2026, 11, 10, 21, 0);
const at = (day, hour, minute = 0) => new Date(2026, 11, day, hour, minute);
/** dueOn(day:) of the journeys' November, on the same weekday of December. */
const dueOn = (day) => `2026-12-${String(day + 5).padStart(2, '0')}`;
const DAYS = { thursday: 3, friday: 4, saturday: 5, sunday: 6 };

/** PersonalMVPJourney.leaveFree: every other minute of Thursday to Sunday is a 보호 일정. */
function leavingFree(data, windows, days = DAYS) {
  for (const [name, day] of Object.entries(days)) {
    let cursor = 0;
    for (const [start, end] of [...(windows[name] ?? []), [1440, 1440]]) {
      if (start > cursor) data.life.push(life(`막힌 시간 ${day}:${cursor}`, [day], cursor, start));
      cursor = end;
    }
  }
  return data;
}

const week = (data, values = {}, now = THU) => planWeek({ data, now, values });
function reviewOf(out) {
  assert.equal(out.kind, 'review', JSON.stringify(out).slice(0, 400));
  return out.review;
}
const count = (review, key) => review.changes.adds.filter((a) => a.item === key).length;
const capstone = (data, over = {}) => { data.projects.push(project('cap', { title: '캡스톤', status: 'maintain', ...over })); return data; };

test('six 유지 routines and a task due tonight all fit beside a report nothing can hold (LeftOutWorkJourneyTests.everyRoutineGetsItsPlace)', () => {
  const data = leavingFree(emptyData(), {
    thursday: [[22 * 60, 23 * 60]],
    saturday: [[540, 720], [840, 1020], [1140, 1320]],
    sunday: [[540, 720], [840, 1020], [1140, 1320]],
  });
  data.tasks.push(task('submit', { title: '제출', estimate: 30, due: dueOn(5) }),
    task('report', { title: '보고서', estimate: 240, due: dueOn(6) }));
  for (let n = 1; n <= 6; n++) data.routines.push(routine(`r${n}`, { title: `루틴 ${n}`, minutes: 45, weeklyTarget: 1, order: n }));
  const review = reviewOf(week(data));
  assert.deepEqual([1, 2, 3, 4, 5, 6].map((n) => count(review, `r${n}`)), [1, 1, 1, 1, 1, 1]);
  assert.ok(review.changes.adds.filter((a) => a.item.startsWith('r')).every((a) => a.end - a.start === 45), 'one length');
  assert.equal(count(review, 'submit'), 1);
  assert.deepEqual(review.tradeoffs.filter((t) => t.endsWith('못 넣음')), ['보고서 4시간 못 넣음']);
  assert.equal(review.title, '계획 제안');
  assert.equal(review.summary, '새 계획 7개와 이동 0개를 검토해 주세요.');
});

test('the routine with none done this week gets the one free hour (LeftOutWorkJourneyTests.theRoutineWithFewerThisWeekGetsTheStretch)', () => {
  const data = leavingFree(emptyData(), {
    friday: [[540, 630]], saturday: [[540, 585], [600, 645], [660, 705]], sunday: [[540, 585]],
  });
  data.routines.push(routine('first', { title: '첫째', minutes: 60, weeklyTarget: 3, order: 0 }),
    routine('second', { title: '둘째', minutes: 60, weeklyTarget: 3, order: 1 }));
  const done = planOf('d1', 'first', at(10, 9), at(10, 10));
  data.weeks.push(weekDoc([done]));
  data.records.push(record(done, 'done', 60));
  const review = reviewOf(week(data));
  assert.deepEqual([count(review, 'first'), count(review, 'second')], [0, 1]);
});

test('a project task due sooner gets the one free hour (LeftOutWorkJourneyTests.theTaskDueSoonerGetsTheStretch)', () => {
  const data = capstone(leavingFree(emptyData(), { friday: [[540, 600]], saturday: [[540, 565], [600, 625], [660, 685]] }));
  data.tasks.push(task('talk', { title: '발표', estimate: 60, project: 'cap', due: dueOn(8), order: 0 }),
    task('report', { title: '보고서', estimate: 60, project: 'cap', due: dueOn(6), order: 1 }));
  const review = reviewOf(week(data));
  assert.deepEqual([count(review, 'report'), count(review, 'talk')], [1, 0]);
  assert.ok(review.tradeoffs.includes('캡스톤 1시간 못 넣음'), review.tradeoffs.join(' | '));
});

const threeFreeHours = (end = 630) => leavingFree(emptyData(), { friday: [[540, end]], saturday: [[540, end]], sunday: [[540, end]] });

test('in a tight week a 집중 routine keeps its occurrences before a 유지 one (LevelOrderJourneyTests.aFocusRoutineKeepsItsOccurrences)', () => {
  const data = threeFreeHours();
  data.routines.push(routine('some', { title: '가끔', minutes: 60, weeklyTarget: 1, order: 0 }),
    routine('often', { title: '자주', minutes: 60, weeklyTarget: 3, level: 'focus', order: 1 }));
  const review = reviewOf(week(data));
  assert.deepEqual([count(review, 'often'), count(review, 'some')], [3, 0]);
  assert.ok(review.tradeoffs.includes('가끔 1회 못 넣음'), review.tradeoffs.join(' | '));
});

test('two 유지 routines with room for three get two and one, the first in the list two (LevelOrderJourneyTests.sameLevelRoutinesShareThreeOccurrences)', () => {
  const data = threeFreeHours(600);
  data.routines.push(routine('first', { title: '첫째', minutes: 60, weeklyTarget: 3, order: 0 }),
    routine('second', { title: '둘째', minutes: 60, weeklyTarget: 3, order: 1 }));
  const review = reviewOf(week(data));
  assert.deepEqual([count(review, 'first'), count(review, 'second')], [2, 1]);
  assert.ok(review.tradeoffs.includes('첫째 1회 못 넣음') && review.tradeoffs.includes('둘째 2회 못 넣음'), review.tradeoffs.join(' | '));
});

test('two 유지 routines with room for four get two each (LevelOrderJourneyTests.sameLevelRoutinesShareFourOccurrences)', () => {
  const data = leavingFree(emptyData(), {
    thursday: [[22 * 60, 23 * 60]], friday: [[540, 600]], saturday: [[540, 600]], sunday: [[540, 600]],
  });
  data.routines.push(routine('first', { title: '첫째', minutes: 60, weeklyTarget: 3, order: 0 }),
    routine('second', { title: '둘째', minutes: 60, weeklyTarget: 3, order: 1 }));
  const review = reviewOf(week(data));
  assert.deepEqual([count(review, 'first'), count(review, 'second')], [2, 2]);
});

test('an occurrence done this week counts in the turn (LevelOrderJourneyTests.anOccurrenceDoneThisWeekCounts)', () => {
  const data = leavingFree(emptyData(), { friday: [[540, 600]] });
  data.routines.push(routine('first', { title: '첫째', minutes: 60, weeklyTarget: 3, order: 0 }),
    routine('second', { title: '둘째', minutes: 60, weeklyTarget: 3, order: 1 }));
  const done = planOf('d1', 'first', at(10, 9), at(10, 10));
  data.weeks.push(weekDoc([done]));
  data.records.push(record(done, 'done', 60));
  const review = reviewOf(week(data));
  assert.deepEqual([count(review, 'first'), count(review, 'second')], [0, 1]);
});

test('a 집중 routine and a 유지 routine short of minutes still fill 집중 first (LevelOrderJourneyTests.aFocusRoutineStillFillsFirst)', () => {
  const data = threeFreeHours(600);
  data.routines.push(routine('first', { title: '첫째', minutes: 60, weeklyTarget: 3, order: 0 }),
    routine('second', { title: '둘째', minutes: 60, weeklyTarget: 3, level: 'focus', order: 1 }));
  const review = reviewOf(week(data));
  assert.deepEqual([count(review, 'second'), count(review, 'first')], [3, 0]);
});

test('a task due Saturday is planned before Saturday ends with no goal (DeadlineTaskJourneyTests.aTaskDueSaturdayIsPlanned)', () => {
  const data = capstone(emptyData());
  data.tasks.push(task('report', { title: '보고서', estimate: 60, project: 'cap', due: dueOn(7) }));
  const review = reviewOf(week(data));
  const adds = review.changes.adds.filter((a) => a.item === 'report');
  assert.equal(adds.length, 1);
  assert.equal(adds[0].end - adds[0].start, 60);
  assert.ok(adds[0].date <= '2026-12-12');
});

test('a task due in three weeks is not planned this week (DeadlineTaskJourneyTests.aTaskDueInThreeWeeksWaits)', () => {
  const data = capstone(emptyData());
  data.tasks.push(task('draft', { title: '초안', estimate: 60, project: 'cap', due: dueOn(7) }),
    task('final', { title: '최종본', estimate: 60, project: 'cap', due: dueOn(26) }));
  const review = reviewOf(week(data));
  assert.deepEqual([count(review, 'draft'), count(review, 'final')], [1, 0]);
});

test('a 유지 project goes earliest deadline first and names the third (DeadlineTaskJourneyTests.earliestDeadlineFirst)', () => {
  const data = capstone(leavingFree(emptyData(), { friday: [[540, 660]] }));
  data.tasks.push(task('talk', { title: '발표', estimate: 60, project: 'cap', due: dueOn(8), order: 0 }),
    task('draft', { title: '초안', estimate: 60, project: 'cap', due: dueOn(7), order: 1 }),
    task('research', { title: '자료 조사', estimate: 60, project: 'cap', due: dueOn(6), order: 2 }));
  const review = reviewOf(week(data));
  assert.deepEqual([count(review, 'research'), count(review, 'draft'), count(review, 'talk')], [1, 1, 0]);
  assert.ok(review.tradeoffs.includes('캡스톤 1시간 못 넣음'), review.tradeoffs.join(' | '));
});

test('a 반드시 project\'s due task is required, and one without 예상 시간 stops the plan by name (DeadlineTaskJourneyTests.aRequiredProjectsDueTasksAreRequired)', () => {
  const data = capstone(emptyData(), { status: 'focus', level: 'required' });
  data.tasks.push(task('report', { title: '보고서', estimate: 60, project: 'cap', due: dueOn(7), order: 0 }),
    task('tidy', { title: '정리', estimate: 30, project: 'cap', order: 1 }));
  const review = reviewOf(week(data));
  assert.deepEqual([count(review, 'report'), count(review, 'tidy')], [1, 0]);
  assert.ok(review.reasons.includes('반드시 지킬 항목을 먼저 챙겨요.'), review.reasons.join(' | '));

  data.tasks.push(task('research', { title: '자료 조사', estimate: null, project: 'cap', due: dueOn(6), order: 2 }));
  const out = week(data);
  assert.equal(out.kind, 'resolutions');
  assert.equal(out.title, '지금은 계획을 만들지 못했어요');
  const row = out.options.find((o) => o.title === '필요한 정보 입력');
  assert.equal(row.detail, '자료 조사 · 예상 시간이 없어요.\n예상 시간을 넣으면 계획을 다시 세울 수 있어요.');
});

test('a task past its deadline is not planned (DeadlineTaskJourneyTests.aTaskPastItsDeadlineIsNotPlanned)', () => {
  const data = capstone(emptyData());
  data.tasks.push(task('late', { title: '보고서', estimate: 60, project: 'cap', due: dueOn(4) }));
  assert.equal(count(reviewOf(week(data)), 'late'), 0);
});

const focusedCapstone = () => {
  const data = capstone(emptyData());
  data.tasks.push(task('research', { title: '자료 조사', estimate: 60, project: 'cap', order: 0 }),
    task('draft', { title: '초안', estimate: 120, project: 'cap', order: 1 }));
  return [data, { projects: { cap: { level: 'focus' } }, tasks: { research: { level: 'focus' }, draft: { level: 'focus' } } }];
};

test('a plan made on Thursday places nothing on or after next Monday (WeekBoundaryJourneyTests.aThursdayPlanStopsAtSunday)', () => {
  const [data, values] = focusedCapstone();
  leavingFree(data, { friday: [[540, 600]] });
  const review = reviewOf(week(data, values));
  assert.ok(review.changes.adds.length > 0, "Friday's free hour still takes a task");
  assert.ok(review.changes.adds.every((a) => a.week === MONDAY));
  assert.ok(review.tradeoffs.includes('캡스톤 2시간 못 넣음'), review.tradeoffs.join(' | '));
});

test('on Sunday at 20:00 the plan covers only the rest of Sunday (WeekBoundaryJourneyTests.aSundayEveningPlanCoversTheRestOfSunday)', () => {
  const [data, values] = focusedCapstone();
  const review = reviewOf(week(data, values, at(13, 20)));
  assert.ok(review.changes.adds.length > 0);
  assert.ok(review.changes.adds.every((a) => a.date === '2026-12-13' && a.start >= 20 * 60 && a.end <= 1440));
});

test('a begun task with no 남은 시간 is left out by name (RemainingTimeJourneyTests.noRemainingTimeIsNamed)', () => {
  const data = capstone(emptyData());
  data.tasks.push(task('report', { title: '보고서', estimate: 60, project: 'cap', status: 'doing' }));
  const review = reviewOf(week(data));
  assert.equal(count(review, 'report'), 0);
  assert.ok(review.tradeoffs.includes('보고서 못 넣음 · 남은 시간을 적지 않았어요.'), review.tradeoffs.join(' | '));
});

test('nothing to add or move reads 바꿀 일정 없음 (P25)', () => {
  const review = reviewOf(week(emptyData()));
  assert.equal(review.changesSchedule, false);
  assert.equal(review.title, '바꿀 일정 없음');
  assert.equal(review.summary, '지금은 더 넣거나 옮길 일정이 없어요.');
});

/** A routine plan of the 보통 주 on Friday 09:00 that an 일정 kept beside it now covers. */
function coveredRoutine(fridayFree) {
  const data = leavingFree(emptyData(), { friday: fridayFree });
  data.routines.push(routine('run', { title: '운동', minutes: 60, weeklyTarget: 1 }));
  data.weeks.push(weekDoc([planOf('s1:4', 'run', at(11, 9), at(11, 10), { source: 'usual', slot: 's1' })]));
  data.events.push(event('e1', at(11, 9), at(11, 10), { title: '치과' }));
  return data;
}

test('a plan under an 일정 moves where it fits, after what holds its old place (P25, ProposalRowTests)', () => {
  const data = coveredRoutine([[540, 600], [660, 720]]);
  const review = reviewOf(week(data));
  assert.equal(review.summary, '새 계획 0개와 이동 1개를 검토해 주세요.');
  assert.deepEqual(review.rows.map((r) => r.id), ['actual:e1', `moved-to:${MONDAY}:s1:4`]);
  assert.deepEqual([review.rows[1].from, review.rows[1].to], ['(금) 09:00', '11:00']);
  assert.ok(review.tradeoffs.includes('기존 계획 일부를 옮겨요.'));
  const applied = applyWeek(data, review, THU);
  const plan = applied.patch.put.weeks[0].plans.find((p) => p.id === `${MONDAY}:s1:4`);
  assert.deepEqual([plan.day, plan.start, plan.end, plan.state, plan.pinned], [4, 660, 720, 'planned', false]);
  assert.equal(applied.title, '적용 완료');
});

test('an occurrence with no place left rests this week, and the summary counts it (P28)', () => {
  const data = coveredRoutine([[540, 600]]);
  const review = reviewOf(week(data));
  assert.equal(review.title, '계획 제안');
  assert.equal(review.summary, '새 계획 0개, 이동 0개, 쉬는 회차 1개를 검토해 주세요.');
  assert.deepEqual(review.leftOut, ['운동 1회 못 넣음']);
  assert.deepEqual(review.rows.map((r) => [r.id, r.word ?? null]), [['actual:e1', null], [`cancelled:${MONDAY}:s1:4`, '쉼']]);
  const applied = applyWeek(data, review, THU);
  const plan = applied.patch.put.weeks[0].plans.find((p) => p.id === `${MONDAY}:s1:4`);
  assert.equal(plan.state, 'removed');
});

test('two 유지 goals that cannot both fit ask which to keep, and the answer plans again (Phase6H policyAmbiguityPreserved)', () => {
  const data = leavingFree(emptyData(), { friday: [[540, 600]] });
  data.tasks.push(task('tidy', { title: '정리', estimate: 60, due: dueOn(8) }), task('report', { title: '보고서', estimate: 60, due: dueOn(8) }));
  const out = week(data);
  assert.equal(out.kind, 'tradeoff');
  assert.equal(out.title, '어느 목표를 더 지킬까요?');
  assert.equal(out.question, '이번 주에 더 지키고 싶은 목표를 골라 주세요. 고르면 계획을 다시 세워요.');
  assert.deepEqual(out.options.map((o) => o.title), ['계획 제안', '계획 2']);
  const chosen = out.options.find((o) => count(o, 'tidy') === 1);
  const again = reviewOf(week(data, chosen.values));
  assert.deepEqual([count(again, 'tidy'), count(again, 'report')], [1, 0]);
  assert.ok(again.tradeoffs.includes('보고서 1시간 못 넣음'), again.tradeoffs.join(' | '));
});

test('이대로 적용 writes new plans, and a changed week or a new week makes the proposal stale (P26, P27)', () => {
  const data = leavingFree(emptyData(), { friday: [[540, 600]] });
  data.routines.push(routine('run', { title: '운동', minutes: 60, weeklyTarget: 1 }));
  const review = reviewOf(week(data));
  const applied = applyWeek(data, review, THU);
  assert.deepEqual([applied.kind, applied.title, applied.close], ['applied', '적용 완료', '닫기']);
  const [doc] = applied.patch.put.weeks;
  const plan = doc.plans.at(-1);
  assert.deepEqual([doc.week, plan.item, plan.task, plan.day, plan.start, plan.end, plan.source, plan.state, plan.pinned],
    [MONDAY, 'run', null, 4, 540, 600, 'balance', 'planned', false]);

  const changed = applyWeek({ ...data, events: [event('e9', at(11, 9), at(11, 10))] }, review, THU);
  assert.deepEqual(changed, { kind: 'stale', title: '계획 상태가 바뀌었어요', caption: '이전 제안은 적용할 수 없어요.',
    message: '검토하는 동안 일정이 바뀌었어요. 계획을 다시 세워 주세요.', button: '계획 다시 세우기' });
  const later = applyWeek(data, review, at(14, 9));
  assert.deepEqual([later.kind, later.caption, later.message], ['stale', '새 주가 시작됐어요.', '이번 주 목록을 다시 확인해 주세요.']);
});

test('a plan that began while the proposal waited cannot move any more (P27)', () => {
  const data = coveredRoutine([[540, 600], [660, 720]]);
  const review = reviewOf(week(data));
  assert.deepEqual(applyWeek(data, review, at(11, 9, 30)), { kind: 'failed', title: '계획을 계속하지 못했어요',
    message: '제안이 현재 일정과 맞지 않아요. 계획을 다시 세워 주세요.', retry: '다시 시도' });
});

// The Swift test sets a 반드시 bottleneck by hand; here a 반드시 task due Friday makes it.
test('주의 reads a deadline as room, or as a shortage once its slack is negative (deadlineInAttentionReadsAsRoomOrShortage)', () => {
  const values = { tasks: { report: { level: 'required' } } };
  const room = leavingFree(emptyData(), { friday: [[540, 820]] });
  room.tasks.push(task('report', { title: '보고서', estimate: 240, due: dueOn(6) }));
  const [first] = weekAttention({ data: room, now: THU, values });
  assert.deepEqual([first.title, first.detail], ['여유가 적은 기한', '(토) 오전 12:00까지 40분']);
  const short = leavingFree(emptyData(), { friday: [[540, 660]] });
  short.tasks.push(task('report', { title: '보고서', estimate: 240, due: dueOn(6) }));
  const [shortage] = weekAttention({ data: short, now: THU, values });
  assert.deepEqual([shortage.title, shortage.detail], ['시간 부족', '(토) 오전 12:00까지 부족 2시간']);
  const shorter = leavingFree(emptyData(), { friday: [[540, 735]] });
  shorter.tasks.push(task('report', { title: '보고서', estimate: 240, due: dueOn(6) }));
  assert.equal(weekAttention({ data: shorter, now: THU, values })[0].detail, '(토) 오전 12:00까지 부족 45분');
});

const item = (id, kind, start, end, block = null, blocksPlanning = true) => ({ id, title: id, kind, interval: { start, end }, block, blocksPlanning });

test('a move comes after what holds its time and overlapped its old place, and no other (ProposalRowTests.moveComesAfterWhatOverlappedItsOldPlace)', () => {
  const rows = proposalRows([
    item('actual:study', 'actual', 600, 660, 'study'),
    item('actual:meeting', 'actual', 600, 630, 'meeting'),
    item('actual:lunch', 'actual', 720, 780, 'lunch'),
    item('actual:note', 'actual', 0, 1440, 'note', false),
    item('moved-from:study', 'draftMovedFrom', 600, 660, 'study'),
    item('moved-to:study', 'draftMovedTo', 840, 900, 'study'),
    item('added:reading', 'draftAdded', 960, 1020),
  ]);
  assert.deepEqual(rows.map((r) => r.item.id), ['actual:meeting', 'moved-to:study', 'added:reading']);
  assert.deepEqual(rows.map((r) => r.movedFrom ?? null), [null, { start: 600, end: 660 }, null]);
});

test('what two moves overlapped shows once, above the first (ProposalRowTests.whatTwoMovesOverlappedShowsOnce)', () => {
  const rows = proposalRows([
    item('actual:meeting', 'actual', 540, 720, 'meeting'),
    item('actual:first', 'actual', 540, 600, 'first'),
    item('actual:second', 'actual', 600, 660, 'second'),
    item('moved-from:first', 'draftMovedFrom', 540, 600, 'first'),
    item('moved-from:second', 'draftMovedFrom', 600, 660, 'second'),
    item('moved-to:first', 'draftMovedTo', 840, 900, 'first'),
    item('moved-to:second', 'draftMovedTo', 900, 960, 'second'),
  ]);
  assert.deepEqual(rows.map((r) => r.item.id), ['actual:meeting', 'moved-to:first', 'moved-to:second']);
});

test('a plan left to rest comes after what takes its time (ProposalRowTests.planLeftToRestComesAfterWhatTakesItsTime)', () => {
  const rows = proposalRows([
    item('actual:appointment', 'actual', 1080, 1140, 'appointment'),
    item('actual:piano', 'actual', 1080, 1140, 'piano'),
    item('cancelled:piano', 'draftCancelled', 1080, 1140, 'piano'),
  ]);
  assert.deepEqual(rows.map((r) => r.item.id), ['actual:appointment', 'cancelled:piano']);
});

test('a row reads its time as a weekday and 24-hour HH:mm (previewRowTimeIsAWeekdayAndTwentyFourHourClock)', () => {
  assert.equal(rowTimeText(new Date(2026, 10, 25, 20, 0), new Date(2026, 10, 25, 20, 20)), '(수) 20:00–20:20');
  assert.equal(rowTimeText(new Date(2026, 10, 26, 13, 8), new Date(2026, 10, 26, 13, 38)), '(목) 13:08–13:38');
});

// ---- PersonalMVPJourneyTests: routine days, minimums, what is left out, and plans left to rest

/** PersonalMVPJourney.open(): Thursday 06:00 with the whole week free. */
const MORNING = at(10, 6);
const exercise = (over = {}) => routine('run', { title: '운동', minutes: 30, weeklyTarget: 3, ...over });
const daysOf = (review) => new Set(review.changes.adds.map((a) => a.date));
const lengths = (review, key) => review.changes.adds.filter((a) => a.item === key).map((a) => a.end - a.start).sort((a, b) => b - a);
/** openWithThreeFreeHours: Thursday 21:00, an hour and a half on each of Friday to Sunday. */
const threeFreeStretches = () => threeFreeHours();
const band = (key, minimum, desired) => ({ routines: { [key]: { count: desired, minimum } } });

test("a routine's weekly occurrences take different days (routineOccurrencesTakeDifferentDays)", () => {
  const data = emptyData();
  data.routines.push(exercise());
  const review = reviewOf(week(data, {}, MORNING));
  assert.equal(review.changes.adds.length, 3);
  assert.equal(daysOf(review).size, 3);
});

test('a week with fewer days left than occurrences plans what still fits (occurrencesBeyondTheRemainingDaysAreOmitted)', () => {
  const data = emptyData();
  data.routines.push(exercise());
  assert.deepEqual([...daysOf(reviewOf(week(data, {}, at(12, 6))))].sort(), ['2026-12-12', '2026-12-13']);
});

test('a fully booked day is skipped without blocking the plan (fullyBookedDayIsSkipped)', () => {
  const data = emptyData();
  data.routines.push(exercise({ weeklyTarget: 2 }));
  data.events.push(event('allday', at(13, 0), at(14, 0), { title: '하루 종일 약속' }));
  const review = reviewOf(week(data, {}, at(12, 6)));
  assert.equal(review.changes.adds.length, 1);
  assert.deepEqual([...daysOf(review)], ['2026-12-12']);
});

test('a new occurrence avoids a day the routine already holds (newOccurrenceAvoidsAPlannedDay)', () => {
  const data = emptyData();
  data.routines.push(exercise());
  data.weeks.push(weekDoc([planOf('p1', 'run', at(11, 10), at(11, 10, 30))]));
  const review = reviewOf(week(data, {}, MORNING));
  assert.equal(review.changes.adds.length, 2);
  assert.equal(daysOf(review).size, 2);
  assert.ok(!daysOf(review).has('2026-12-11'));
});

test('a new occurrence avoids a day the routine was already completed on (newOccurrenceAvoidsACompletedDay)', () => {
  const data = emptyData();
  data.routines.push(exercise({ weeklyTarget: 2 }));
  const done = planOf('d1', 'run', at(10, 9), at(10, 9, 30));
  data.weeks.push(weekDoc([done]));
  data.records.push(record(done, 'done', 30));
  const review = reviewOf(week(data, {}, at(10, 12)));
  assert.equal(review.changes.adds.length, 1);
  assert.ok(!daysOf(review).has('2026-12-10'));
});

test('a moved occurrence never crosses into the next week (movedOccurrenceStaysInItsWeek)', () => {
  const data = emptyData();
  data.routines.push(exercise({ weeklyTarget: 1 }));
  const sunday = at(13, 6);
  const applied = applyWeek(data, reviewOf(week(data, {}, sunday)), sunday);
  const after = { ...data, weeks: applied.patch.put.weeks, events: [event('rest', at(13, 6), at(14, 0), { title: '남은 하루 약속' })] };
  assert.notEqual(week(after, {}, sunday).kind, 'review');
});

test('a minimum target is never left out for a desired one (minimumOutranksDesired)', () => {
  const data = threeFreeStretches();
  data.routines.push(routine('wish', { title: '희망', minutes: 60, weeklyTarget: 3, order: 0 }),
    routine('floor', { title: '최소', minutes: 60, weeklyTarget: 2, order: 1 }));
  const review = reviewOf(week(data, band('floor', 2, 2)));
  assert.deepEqual([count(review, 'floor'), count(review, 'wish')], [2, 1]);
});

test('a minimum target that cannot fit stops the plan instead of being left out (minimumIsNeverLeftOut)', () => {
  const data = threeFreeStretches();
  data.routines.push(routine('first', { title: '첫째', minutes: 60, weeklyTarget: 2, order: 0 }),
    routine('second', { title: '둘째', minutes: 60, weeklyTarget: 2, order: 1 }));
  const values = { routines: { first: { count: 2, minimum: 2 }, second: { count: 2, minimum: 2 } } };
  assert.notEqual(week(data, values).kind, 'review');
});

test('a proposal names each routine it left out and how many times (proposalNamesWhatItLeftOut)', () => {
  const data = threeFreeStretches();
  data.routines.push(routine('often', { title: '자주', minutes: 60, weeklyTarget: 3, order: 0 }),
    routine('some', { title: '가끔', minutes: 60, weeklyTarget: 1, order: 1 }));
  const review = reviewOf(week(data));
  assert.ok(review.tradeoffs.includes('자주 1회 못 넣음'), review.tradeoffs.join(' | '));
  assert.ok(!review.tradeoffs.includes('일부 희망 목표가 아직 남아 있어요.'));
  assert.ok(!review.tradeoffs.some((t) => t.startsWith('가끔')));
});

/** openDenseEvening: Thursday 21:24 of the week that exposed the all-or-nothing plan. */
function denseEvening() {
  return leavingFree(emptyData(), {
    thursday: [[1320, 1410]],
    friday: [[510, 600], [1140, 1200], [1230, 1410]],
    saturday: [[510, 600], [720, 1200], [1230, 1410]],
    sunday: [[510, 780], [840, 1020], [1140, 1200], [1230, 1320]],
  });
}
const DENSE_NOW = at(10, 21, 24);
const denseRoutines = (data, list) => list.forEach(([key, title, minutes, weeklyTarget], order) =>
  data.routines.push(routine(key, { title, minutes, weeklyTarget, order })));

test("a dense week's proposal counts what had no day and what did not fit, in list order (leftOutCountsEveryCauseInListOrder)", () => {
  const data = denseEvening();
  denseRoutines(data, [['gym', '헬스', 110, 6], ['read', '독서', 60, 7], ['draw', '드로잉', 90, 3], ['yoga', '요가', 90, 3],
    ['knit', '뜨개질', 60, 2], ['brush', '서예', 60, 1]]);
  const review = reviewOf(week(data, {}, DENSE_NOW));
  assert.deepEqual(review.tradeoffs.filter((t) => t.endsWith('못 넣음')), ['헬스 3회 못 넣음', '독서 4회 못 넣음']);
});

test('the week that exposed the all-or-nothing plan leaves out one occurrence and shortens none (theDenseWeekLeavesOutOne)', () => {
  const data = denseEvening();
  denseRoutines(data, [['gym', '헬스', 110, 3], ['read', '독서', 60, 4], ['draw', '드로잉', 90, 3], ['yoga', '요가', 90, 3],
    ['knit', '뜨개질', 60, 2], ['brush', '서예', 60, 1]]);
  const review = reviewOf(week(data, {}, DENSE_NOW));
  assert.deepEqual(['gym', 'read', 'draw', 'yoga', 'knit', 'brush'].map((k) => lengths(review, k)),
    [[110, 110, 110], [60, 60, 60], [90, 90, 90], [90, 90, 90], [60, 60], [60]]);
  assert.deepEqual(review.leftOut, ['독서 1회 못 넣음']);
});

test('a target with a minimum counts what was left out once (minimumAndDesiredAreNotAddedTogether)', () => {
  const data = emptyData();
  data.routines.push(exercise());
  const review = reviewOf(week(data, band('run', 3, 5), at(12, 6)));
  assert.deepEqual(review.tradeoffs.filter((t) => t.startsWith('운동')), ['운동 3회 못 넣음']);
});

test('a plan that changes nothing says so and still names what is left out (emptyProposalSaysNothingChanges)', () => {
  const data = threeFreeStretches();
  data.routines.push(routine('often', { title: '자주', minutes: 60, weeklyTarget: 3, order: 0 }),
    routine('some', { title: '가끔', minutes: 60, weeklyTarget: 1, order: 1 }));
  const applied = applyWeek(data, reviewOf(week(data)), THU);
  const again = reviewOf(week({ ...data, weeks: applied.patch.put.weeks }));
  assert.equal(again.changesSchedule, false);
  assert.equal(again.title, '바꿀 일정 없음');
  assert.equal(again.summary, '지금은 더 넣거나 옮길 일정이 없어요.');
  assert.ok(again.tradeoffs.includes('자주 1회 못 넣음'), again.tradeoffs.join(' | '));
  assert.equal(again.overlayMessage, null);
});

test('a plan with changes keeps asking for its review (proposalWithChangesStillAsksForReview)', () => {
  const data = emptyData();
  data.routines.push(exercise());
  const review = reviewOf(week(data, {}, MORNING));
  assert.equal(review.changesSchedule, true);
  assert.equal(review.title, '계획 제안');
  assert.equal(review.summary, '새 계획 3개와 이동 0개를 검토해 주세요.');
  assert.equal(review.overlayMessage, '제안 3개는 아직 적용되지 않았어요. 변경 내용을 먼저 확인해 주세요.');
});

test('routines with the same title keep their own left-out lines (sameTitledRoutinesKeepTheirOwnLines)', () => {
  const gap = [660, 705];
  const data = leavingFree(emptyData(), { friday: [[540, 600], gap], saturday: [gap], sunday: [gap] });
  for (const key of ['r1', 'r2', 'r3']) data.routines.push(routine(key, { title: '운동', minutes: 60, weeklyTarget: 1 }));
  const review = reviewOf(week(data));
  assert.deepEqual(review.tradeoffs.filter((t) => t.endsWith('못 넣음')), ['운동 1회 못 넣음', '운동 1회 못 넣음']);
});

/**
 * openDisplacedSaturday: Saturday 14:30. 직접 일정 from 16:00 to 20:00 covers 독서, 서예 and 뜨개질 of the afternoon.
 * Today only 15:20–16:00 is free and Sunday already holds a 독서, so only 독서 has no place left.
 */
function displacedSaturday(readingMinimum = null) {
  const data = emptyData();
  denseRoutines(data, [['knit', '뜨개질 연습', 60, 2], ['read', '독서 연습', 60, 7], ['brush', '서예 연습', 60, 1],
    ['yoga', '요가 연습', 90, 3], ['gym', '헬스/샤워', 110, 6], ['draw', '드로잉', 90, 3]]);
  const SAT = 5, SUN = 6;
  const frames = [['수면', [SAT, SUN], 0, 480], ['아침', [SAT, SUN], 480, 510], ['청소', [SAT], 600, 660], ['점심', [SAT], 660, 720],
    ['점심 ', [SUN], 780, 840], ['프로젝트 풀', [SUN], 1020, 1140], ['저녁', [SAT, SUN], 1200, 1230], ['주간 정리', [SUN], 1320, 1410],
    ['자기 전', [SAT, SUN], 1410, 1440]];
  for (const [id, days, start, end] of frames) data.life.push(life(id, days, start, end));
  data.life.push(life('하루 약속', [SAT], 1260, 1410, { from: '2026-12-12', to: '2026-12-12' }));
  const sat = (h, m = 0) => at(12, h, m), sun = (h, m = 0) => at(13, h, m);
  const block = (id, key, start, minutes) => planOf(id, key, start, new Date(start.getTime() + minutes * 60000));
  data.weeks.push(weekDoc([block('yoga1', 'yoga', sat(8, 30), 90), block('gym1', 'gym', sat(12), 110),
    block('draw1', 'draw', sat(13, 50), 90), block('read1', 'read', sat(15, 20), 60), block('brush1', 'brush', sat(16, 20), 60),
    block('knit1', 'knit', sat(17, 20), 60), block('gym2', 'gym', sun(8, 30), 110), block('yoga2', 'yoga', sun(10, 20), 90),
    block('read2', 'read', sun(11, 50), 60), block('draw2', 'draw', sun(14), 90)]));
  data.events.push(event('direct1', sat(16), sat(20), { title: '직접 일정' }), event('direct2', sat(20, 30), sat(21), { title: '직접 일정' }));
  return [data, readingMinimum ? band('read', readingMinimum, 7) : {}];
}
const DISPLACED_NOW = at(12, 14, 30);

test('a new block moves what can move and rests only the occurrence with no place left (onlyTheOccurrenceWithNoPlaceIsCancelled)', () => {
  const [data, values] = displacedSaturday();
  const review = reviewOf(week(data, values, DISPLACED_NOW));
  assert.deepEqual(review.changes.cancels.map((c) => c.plan), [`${MONDAY}:read1`]);
  assert.deepEqual(review.changes.moves.map((m) => [m.plan, m.to.date, m.to.start, m.to.end]).sort(),
    [[`${MONDAY}:brush1`, '2026-12-13', 930, 990], [`${MONDAY}:knit1`, '2026-12-13', 1140, 1200]]);
  assert.equal(review.summary, '새 계획 0개, 이동 2개, 쉬는 회차 1개를 검토해 주세요.');
  // Sunday's 독서 is the only one of seven this week that stays.
  assert.ok(review.tradeoffs.includes('독서 연습 6회 못 넣음'), review.tradeoffs.join(' | '));
  assert.deepEqual(review.rows.filter((r) => r.kind === 'draftCancelled').map((r) => [r.title, r.word]), [['독서 연습', '쉼']]);
});

test('once applied, nothing is left to change and the rested occurrence does not come back (approvingCancelsAndKeepsHistory)', () => {
  const [data, values] = displacedSaturday();
  const applied = applyWeek(data, reviewOf(week(data, values, DISPLACED_NOW)), DISPLACED_NOW);
  const [doc] = applied.patch.put.weeks;
  assert.equal(doc.plans.find((p) => p.id === `${MONDAY}:read1`).state, 'removed');
  const again = reviewOf(week({ ...data, weeks: applied.patch.put.weeks }, values, DISPLACED_NOW));
  assert.deepEqual([again.changes.moves.length, again.changes.cancels.length], [0, 0]);
});

test('an occurrence its minimum still needs never rests, so the plan still stops (aMinimumOccurrenceIsNeverCancelled)', () => {
  const [data, values] = displacedSaturday(2);
  assert.equal(week(data, values, DISPLACED_NOW).kind, 'resolutions');
});

// ---- TaskPiecesJourneyTests, RemainingTimeJourneyTests, WakeForTheWeekJourneyTests, and the 반드시 task that has begun

const WEEKDAYS = { monday: 0, tuesday: 1, wednesday: 2, thursday: 3, friday: 4, saturday: 5, sunday: 6 };
/** TaskPiecesJourneyTests.monday(leavingFree:): Monday 08:00, every other minute of the week a 보호 일정. */
const MONDAY_MORNING = at(7, 8);
const mondayLeavingFree = (windows) => leavingFree(emptyData(), windows, WEEKDAYS);
const piecesOf = (review, key) => review.changes.adds.filter((a) => a.item === key);
/** Two free hours on Monday, one on Tuesday, and Wednesday's day after the deadline of Tuesday. */
const shortBeforeTuesday = () => mondayLeavingFree({ monday: [[540, 660]], tuesday: [[540, 600]], wednesday: [[540, 1020]] });

test('a 4-hour task due Friday goes in pieces of at least 30 minutes on different days when no day has 4 free hours (TaskPiecesJourneyTests.aLongTaskGoesInPieces)', () => {
  const twoHours = [[540, 660]];
  const data = mondayLeavingFree({ monday: twoHours, tuesday: twoHours, wednesday: twoHours, thursday: twoHours });
  data.tasks.push(task('report', { title: '보고서', estimate: 240, due: dueOn(6) }));
  const review = reviewOf(week(data, {}, MONDAY_MORNING));
  const pieces = piecesOf(review, 'report');
  assert.ok(pieces.length >= 2, JSON.stringify(pieces));
  assert.equal(pieces.reduce((n, p) => n + p.end - p.start, 0), 240);
  assert.ok(pieces.every((p) => p.end - p.start >= 30 && (p.end - p.start) % 15 === 0));
  assert.equal(new Set(pieces.map((p) => p.date)).size, pieces.length);
  assert.ok(pieces.every((p) => p.date <= dueOn(6)));
  assert.ok(!review.tradeoffs.some((t) => t.startsWith('보고서')), review.tradeoffs.join(' | '));
});

test('when only part of a task fits before its deadline, the task is left out and named (TaskPiecesJourneyTests.onlyPartFitsBeforeTheDeadline)', () => {
  const data = shortBeforeTuesday();
  data.tasks.push(task('report', { title: '보고서', estimate: 240, due: dueOn(3) }));
  // Wednesday's time is after the deadline; a walk takes some of it.
  data.routines.push(routine('walk', { title: '산책', minutes: 30, weeklyTarget: 1 }));
  const review = reviewOf(week(data, {}, MONDAY_MORNING));
  assert.deepEqual([count(review, 'walk'), count(review, 'report')], [1, 0]);
  assert.ok(review.tradeoffs.includes('보고서 4시간 못 넣음'), review.tradeoffs.join(' | '));
});

test('a 반드시 task that cannot be placed whole before its deadline stops the plan (TaskPiecesJourneyTests.aRequiredTaskThatCannotFitStopsThePlan)', () => {
  const data = capstone(shortBeforeTuesday(), { status: 'focus', level: 'required' });
  data.tasks.push(task('report', { title: '보고서', estimate: 240, project: 'cap', due: dueOn(3) }));
  const out = week(data, {}, MONDAY_MORNING);
  assert.equal(out.kind, 'resolutions');
  assert.ok(out.options.some((o) => o.id.includes('project-step:report')), out.options.map((o) => o.id).join(' | '));
});

test('a 진행 중 task with 남은 시간 2시간 is planned for two hours (RemainingTimeJourneyTests.remainingTimeIsPlanned)', () => {
  const data = capstone(emptyData());
  data.tasks.push(task('report', { title: '보고서', estimate: 60, project: 'cap', status: 'doing' }));
  const values = { tasks: { report: { remaining: 120, setAt: MORNING.toISOString() } } };
  assert.deepEqual(piecesOf(reviewOf(week(data, values, MORNING)), 'report').map((p) => p.end - p.start), [120]);
});

test("a 반드시 project's 진행 중 task stops the plan, and the screen names it and why (PersonalMVPJourneyTests.aRequiredInProgressTaskStopsThePlan)", () => {
  const data = capstone(emptyData(), { status: 'focus', level: 'required', due: '2026-12-25' });
  data.routines.push(routine('run', { title: '운동', minutes: 60, weeklyTarget: 3 }));
  data.tasks.push(task('report', { title: '보고서', estimate: 60, project: 'cap', status: 'doing' }));
  const out = week(data, {}, MORNING);
  assert.equal(out.kind, 'resolutions', JSON.stringify(out).slice(0, 300));
  const row = out.options.find((o) => o.title === '필요한 정보 입력');
  assert.equal(row.detail, '보고서 · 남은 시간을 적지 않았어요.\n반드시 지킬 할 일은 남은 시간을 알아야 계획할 수 있어요.');
  assert.ok(weekAttention({ data, now: MORNING, values: {} }).some((a) => a.id === 'incomplete-evidence'));
});

test('a 쉬는 중 routine set to 유지 · 2회 this week is planned twice and rests again next Monday (WakeForTheWeekJourneyTests.aRestingRoutineWokenForTheWeek)', () => {
  const data = emptyData();
  data.routines.push(routine('run', { title: '운동', minutes: 60, weeklyTarget: 1, order: 0 }),
    routine('read', { title: '독서', minutes: 30, weeklyTarget: 3, level: 'rest', order: 1 }));
  const review = reviewOf(week(data, { routines: { read: { level: 'maintain', count: 2 } } }, MORNING));
  assert.deepEqual([count(review, 'read'), count(review, 'run')], [2, 1]);
  // The proposal names it as the routine it is.
  assert.equal(review.rows.filter((r) => r.kind === 'draftAdded' && r.title === '독서').length, 2);
  const applied = applyWeek(data, review, MORNING);
  assert.equal(applied.patch.put.weeks[0].plans.length, 3);
  // Next Monday its value has expired: it rests again, and nothing plans it.
  const next = reviewOf(week({ ...data, weeks: applied.patch.put.weeks }, {}, at(14, 9)));
  assert.deepEqual([count(next, 'read'), count(next, 'run'), next.changes.cancels.length], [0, 1, 0]);
});
