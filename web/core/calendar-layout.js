// Where a day's blocks sit side by side, as iOS's CalendarLayoutEngine (T24). Blocks are taken in time order and
// grouped while one still runs on screen; each takes the lowest free column of its group, and every block of a group
// is as wide as the group's columns allow. A block covers at least its drawn height on screen, so blocks that would
// collide only because of that height still take separate columns; blocks that merely touch share one. Pure.

/** The shortest a block is drawn, in pixels, before its inset. */
export const MIN_HEIGHT = 12;
/** Every block is drawn this far in from the top and the bottom of its frame, so blocks that touch still show a gap. */
export const INSET = 1;

/** The minutes a block of MIN_HEIGHT spans at `hour` pixels an hour: the least time any block takes on screen. */
export const minDisplayMinutes = (hour) => MIN_HEIGHT / hour * 60;

/** iOS's CalendarGridZoom: the grid's zoom, 0.55 to 1.8 times its hour, 1 when none is kept. */
export const clampZoom = (zoom) => (Number.isFinite(zoom) ? Math.min(1.8, Math.max(0.55, zoom)) : 1);

const byTime = (a, b) => a.start - b.start || a.end - b.end || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);

/**
 * The column of each block of one day ({ id, start, end } in minutes of that day), with the number of columns its
 * group shares: [{ id, start, end, column, columns }] in time order. A block is kept inside the day and lasts at least
 * a minute; one with no time in the day is left out.
 */
export function layoutColumns(items, minDisplay = 0) {
  const normalized = items
    .map(({ id, start, end }) => ({ id, start: Math.max(0, start), end: Math.min(1440, end) }))
    .filter((x) => x.start < x.end)
    .map((x) => ({ ...x, end: Math.min(Math.max(x.start + 1, x.end), 1440) }))
    .sort(byTime);
  const out = [];
  let group = [], active = [], free = [], next = 0, count = 0;
  const flush = () => { for (const g of group) out.push({ ...g, columns: Math.max(count, 1) }); };
  for (const item of normalized) {
    for (const a of active) if (a.end <= item.start) free.push(a.column);
    active = active.filter((a) => a.end > item.start);
    if (!active.length && group.length) {
      flush();
      group = []; free = []; next = 0; count = 0;
    }
    let column;
    if (free.length) {
      column = Math.min(...free);
      free.splice(free.indexOf(column), 1);
    } else column = next++;
    count = Math.max(count, column + 1);
    group.push({ ...item, column });
    active.push({ end: Math.max(item.end, item.start + minDisplay), column });
  }
  flush();
  return out.sort(byTime);
}
