// Stamping, as iOS's stampUsualWeek: this week gets the stamps it lacks from the 보통 주 in force each day at every
// start and every return to the app. No other week is stamped by being looked at.

import { mondayOf } from '../core/time.js';
import { thisWeekDoc } from '../core/week.js';
import { now } from './clock.js';
import { store } from './store.js';

/** The stored week `week`, or null; this week is first given the stamps it lacks. */
export async function ensureWeek(week) {
  const scope = store.scope;
  // The store takes no change while a restore waits or in 안전 모드.
  while (week === mondayOf(now()) && scope === store.scope && !store.restorePending && !store.safeMode) {
    const data = store.data;
    const doc = thisWeekDoc(data, week, now());
    if (!doc) break;
    await store.write({ put: { weeks: [doc] } }, { expectedData: data });
    // Another write may have come first; then the week is read again.
    if (store.find('weeks', week) === doc) return doc;
  }
  return scope === store.scope ? store.find('weeks', week) ?? null : null;
}
