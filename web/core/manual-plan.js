import { itemOf, newId, recordId } from './model.js';
import { DAY, dayKey, daysBetween, mondayOf, stamp } from './time.js';
import { eventPieces, findPlan, lifePieces, stampWeek, takesPart } from './week.js';

export function scheduleChoices(data) {
  return [...data.tasks.map((item) => ({ key: item.id, title: item.title, type: '할 일', minutes: null })),
    ...data.routines.map((item) => ({ key: item.key, title: item.title, type: '루틴', minutes: item.minutes }))]
    .filter(({ key }) => takesPart(data, key));
}

export function planCanMove(data, doc, plan, now) {
  return plan.state === 'planned' && stamp(dayKey(doc.week, plan.day), plan.start) > now
    && !data.records.some((record) => record.id === recordId({ kind: 'block', id: plan.id }));
}

/** Prepare one atomic change. Moving a baseline block to another week keeps its original slot marked as cancelled. */
export function placePlan(data, { id = null, item, date, start, end }, now) {
  if (!date || !Number.isInteger(start) || !Number.isInteger(end) || start < 0 || end > DAY || start >= end) {
    return { error: '같은 날 종료 시간을 시작보다 늦게 정해 주세요.' };
  }
  if (stamp(date, start) <= now) return { error: '앞으로의 시간을 골라 주세요.' };
  const found = id ? findPlan(data, id) : null;
  if (id && (!found || !planCanMove(data, found.doc, found.plan, now))) {
    return { error: '이미 시작했거나 바뀐 계획이에요. 달력에서 다시 열어 주세요.' };
  }
  const target = itemOf(data, found?.plan.item ?? item);
  if (!target || (!found && (target.kind === 'project' || !takesPart(data, item)))) {
    return { error: '지금 일정을 잡을 수 있는 할 일이나 루틴을 골라 주세요.' };
  }
  const duration = target.kind === 'routine' ? (found ? found.plan.end - found.plan.start : target.item.minutes) : null;
  if (duration != null && end - start !== duration) return { error: '루틴의 한 회 시간을 유지해 주세요.' };

  const week = mondayOf(date);
  const day = daysBetween(week, date);
  const doc = data.weeks.find((value) => value.week === week) ?? stampWeek(data, week);
  const overlaps = (block) => block.day === day && block.start < end && start < block.end;
  if (doc.plans.some((p) => p.id !== id && p.state === 'planned' && overlaps(p)) || eventPieces(data, week).some(overlaps)) {
    return { error: '그 시간에는 다른 계획이나 일정이 있어요.' };
  }
  if (lifePieces(data, week).some(overlaps) || doc.usual.slots.some((slot) =>
    slot.free && slot.rest > 0 && slot.days.includes(day) && start < slot.end && slot.end - slot.rest < end)) {
    return { error: '보호 일정이나 꼭 쉬는 시간과 겹쳐요.' };
  }

  const origin = found?.doc;
  const sameWeek = origin?.week === week;
  const key = found?.plan.item ?? item;
  const plan = sameWeek ? { ...found.plan, day, start, end, pinned: true } : {
    id: `${week}:${newId('p')}`, item: key, day, start, end, source: 'user', slot: null,
    task: target.kind === 'task' ? key : null, state: 'planned', by: null, pinned: true,
  };
  const newPlans = sameWeek ? doc.plans.map((p) => (p.id === id ? plan : p)) : [...doc.plans, plan];
  const weeks = [{ ...doc, plans: newPlans }];
  if (origin && !sameWeek) weeks.push({ ...origin, plans: origin.plans.map((p) =>
    (p.id === id ? { ...p, state: 'cancelled', pinned: true } : p)) });
  return { patch: { put: { weeks } }, plan };
}
