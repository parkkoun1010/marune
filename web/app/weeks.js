// Stamping on open: a week gets its plans from the 보통 주 the first time it is opened (this week at every start,
// a later week when Today shows it). Past weeks are never stamped after the fact.

import { mondayOf } from '../core/time.js';
import { stampWeek } from '../core/week.js';
import { now } from './clock.js';
import { store } from './store.js';

/** The stored week, stamped now if it is this week or later and has not been stamped; null for an unstamped past week. */
export async function ensureWeek(week, { onStamped } = {}) {
  const scope = store.scope;
  while (scope === store.scope) {
    const data = store.data;
    const have = store.find('weeks', week);
    if (have) return have;
    if (week < mondayOf(now()) || !data.slots.length) return null;
    const doc = stampWeek(data, week);
    await store.write({ put: { weeks: [doc] } }, { expectedData: data });
    // A concurrent first visit may already have stamped and edited this week.
    if (store.find('weeks', week) === doc) {
      onStamped?.();
      return doc;
    }
  }
  return null;
}

