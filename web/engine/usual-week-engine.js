// Marune's replanning engine (USUAL_WEEK_PLAN §1.2, §1.3, §2.4), ported line by line from the app's
// UsualWeekEngine.swift, which ports the approved Python model (U0 final.py over model.py). It keeps their order,
// tie-breaks and floating-point arithmetic, so the same input gives the same proposal; tests/engine-*.test.mjs
// check that against outputs of both. All times are minutes: a block's start and end from its day's 00:00
// (Monday is day 0), `now` and dues from Monday 00:00.

import { FLIPS } from './apple-pow-flips.js';

export const AWAKE = [450, 1380]; // 07:30 to 23:00: from 23:00 comes getting ready for bed, then sleep
export const PIECE_LENGTHS = [30, 60, 90, 120, 150, 180];
export const DEADLINE_CAP = 8;
export const BALANCE_LIMIT = 3;
export const BALANCE_MIN_GAIN = 0.05;
export const EPS = 1e-4;

// The ratios whose square Apple's pow() rounds one unit in the last place away from x * x (see apple-pow-flips.c).
const FLIP = new Set(FLIPS.split(' ').map((f) => {
  const [p, q] = f.split('/').map((v) => parseInt(v, 36));
  return Math.abs(p / q);
}));
const F64 = new Float64Array(1);
const U64 = new BigUint64Array(F64.buffer);
const SPLIT = 134217729; // 2^27 + 1, Dekker's split

/** x ** 2 as Apple's libm pow(|x|, 2) computes it, which the Python model and the Swift app both call. */
export function square(x) {
  const a = Math.abs(x);
  const r = a * a;
  if (!FLIP.has(a)) return r;
  let t = SPLIT * a;
  const hi = t - (t - a), lo = a - hi;
  const err = ((hi * hi - r) + 2 * hi * lo) + lo * lo; // exact a * a - r
  F64[0] = r;
  U64[0] += err > 0 ? 1n : -1n;
  return F64[0];
}

export function ceil15(t) {
  return (Math.trunc(t / 15) + (t % 15 > 0 ? 1 : 0)) * 15;
}

/** A block of the week. kind: item, free, buffer, life, event, missed, empty. source: other, deadline, balance. */
export function makeBlock({ id = -1, day, start, end, kind, key, source = 'other', protected: isProtected = false }) {
  return { id, day, start, end, kind, key, source, protected: isProtected };
}

export class WeekState {
  constructor(blocks, tasks, now = 0) {
    this.blocks = blocks.map((b) => ({ ...b }));
    this.tasks = tasks.map((t) => ({ ...t }));
    this.now = now;
    this.nextID = blocks.reduce((m, b) => Math.max(m, b.id), -1) + 1;
  }

  clone() {
    const s = new WeekState(this.blocks, this.tasks, this.now);
    s.nextID = this.nextID;
    return s;
  }

  add(b) {
    this.blocks.push({ ...b, id: this.nextID++ });
  }

  take(id) {
    return this.blocks.splice(this.blocks.findIndex((b) => b.id === id), 1)[0];
  }

  /** Blocks meeting the span keep their parts outside it, under new ids and in their place, since list order settles exact ties. */
  carve(day, start, end) {
    const keep = [];
    for (const x of this.blocks) {
      if (!(x.day === day && x.end > start && x.start < end)) { keep.push(x); continue; }
      if (x.start < start) keep.push({ ...x, end: start, id: this.nextID++ });
      if (x.end > end) keep.push({ ...x, start: end, id: this.nextID++ });
    }
    this.blocks = keep;
  }
}

/** Minutes each task with a due still misses; each slot minute of its pool serves one task, the one due first. */
export function shortages(blocks, tasks, from = 0) {
  const pools = [];
  for (const t of tasks) if (!pools.includes(t.pool)) pools.push(t.pool);
  const out = [];
  for (const pool of pools) {
    const rem = tasks.map((task, i) => ({ task, i })).filter((r) => r.task.pool === pool)
      .sort((a, b) => cmp(a.task.due ?? Infinity, b.task.due ?? Infinity) || a.i - b.i)
      .map((r) => ({ task: r.task, left: r.task.estimate }));
    const segs = blocks.filter((x) => x.kind === 'item' && x.key === pool)
      .map((x) => [Math.max(x.day * 1440 + x.start, from), x.day * 1440 + x.end])
      .filter(([a, z]) => a < z)
      .sort((p, q) => p[0] - q[0] || p[1] - q[1]);
    for (const [a, z] of segs) {
      let t = a;
      for (const r of rem) {
        if (t >= z) break;
        const due = r.task.due ?? Infinity;
        if (r.left <= 0 || t >= due) continue;
        const g = Math.min(r.left, Math.min(z, due) - t);
        r.left -= g;
        t += g;
      }
    }
    for (const r of rem) {
      if (r.task.due != null) out.push({ pool, task: r.task.name, due: r.task.due, minutes: r.left });
    }
  }
  return out;
}

export const total = (s) => s.reduce((a, x) => a + x.minutes, 0);

function cmp(a, b) {
  return a < b ? -1 : a > b ? 1 : 0;
}

function precedes(a, b) {
  for (let i = 0; i < a.length; i++) {
    if (a[i] < b[i]) return true;
    if (b[i] < a[i]) return false;
  }
  return false;
}

function strideThrough(from, through, by) {
  const out = [];
  for (let v = from; v <= through; v += by) out.push(v);
  return out;
}

const BLOCKED = 0, BUFFER = 1, EMPTY = 2, FREE = 3, EARLIER = 4, CUT = 5;

function emptyMove(phase, day, start, end, cut) {
  return { phase, day, item: null, start, end, travel: 0, cut, removed: [], buffer: 0, empty: 0, free: 0, gain: 0 };
}

/** Touching pieces of one item in one phase and day make one row; a merged cut keeps the first piece's length. */
export function proposalRows(moves) {
  const out = [];
  for (const p of moves) {
    const q = out[out.length - 1];
    if (!(q && p.item != null && q.item === p.item && q.phase === p.phase && q.day === p.day
      && (q.end === p.start || p.end === q.start))) { out.push({ ...p, removed: [...p.removed] }); continue; }
    if (p.cut) {
      const first = q.cut ?? p.cut;
      q.cut = { block: p.cut.block, item: p.cut.item, start: Math.min(p.cut.start, first.start), end: Math.max(p.cut.end, first.end), length: first.length };
    }
    q.start = Math.min(q.start, p.start);
    q.end = Math.max(q.end, p.end);
    q.buffer += p.buffer;
    q.empty += p.empty;
    q.free += p.free;
    q.removed = q.removed.concat(p.removed);
  }
  return out;
}

export class UsualWeekEngine {
  /**
   * items: [{ key, category, target: 'routine'|'project'|'task', shortenable, availability, travelAfter }], where
   * availability is { kind: 'usualSlots' } (only its own slots' times on the same kind of day), { kind: 'anytime' },
   * or { kind: 'windows', byDay: { 0: [[start, end], ...], ... } }.
   * deadlinesFromNow counts deadline progress only from `now` on; coverOnce offers each quarter hour of 꼭 쉬는 시간
   * once, to the task due first. Both off is U0's counting; the app turns both on.
   */
  constructor({ items, categories, usualWeek, deadlinesFromNow = false, coverOnce = false }) {
    this.items = items;
    this.deadlinesFromNow = deadlinesFromNow;
    this.coverOnce = coverOnce;
    this.index = new Map(items.map((it, i) => [it.key, i]));
    if (this.index.size !== items.length) throw new Error('item keys must be unique');
    // categories as given, items in list order, 자유 last: the float sums follow this order
    this.groups = categories.map((c) => items.map((_, i) => i).filter((i) => items[i].category === c)).concat([[items.length]]);
    const slots = items.map((it) => usualWeek.filter((b) => b.kind === 'item' && b.key === it.key));
    this.base = slots.map((ss) => ss.reduce((a, b) => a + b.end - b.start, 0))
      .concat([usualWeek.filter((b) => b.kind === 'free').reduce((a, b) => a + b.end - b.start, 0)]);
    this.lengths = items.map((it, i) => (it.target === 'routine'
      ? [...new Set(slots[i].map((b) => b.end - b.start))].sort((a, b) => a - b) : PIECE_LENGTHS));
    this.usualStarts = slots.map((ss) => ss.map((b) => b.start));
    this.slotWindows = slots.map((ss) => [ss.filter((b) => b.day < 5), ss.filter((b) => b.day >= 5)]
      .map((l) => l.map((b) => [b.start, b.end])));
  }

  keyIndex(key) {
    const k = this.index.get(key);
    if (k === undefined) throw new Error(`unknown item ${key}`);
    return k;
  }

  // ---- deadlines

  shortagesOf(s, blocks) {
    return shortages(blocks, s.tasks, this.deadlinesFromNow ? s.now : 0);
  }

  /** This week's target: a deadline adds only what it needs beyond the slots already lost, so a lost slot counts once. */
  target(n, short) {
    const b = this.base.slice();
    this.items.forEach((it, k) => {
      if (it.target === 'routine') return;
      const need = total(short.filter((x) => x.pool === it.key));
      b[k] += Math.max(0, need - Math.max(0, this.base[k] - n[k]));
    });
    return b;
  }

  // ---- measure C

  amounts(blocks) {
    const n = new Array(this.items.length + 1).fill(0);
    for (const x of blocks) {
      if (x.kind === 'item') n[this.keyIndex(x.key)] += x.end - x.start;
      else if (x.kind === 'free') n[this.items.length] += x.end - x.start;
    }
    return n;
  }

  /** Weighted by each item's share of its category, so splitting an activity does not make its category weigh more. */
  activityLoss(n, b) {
    let g = 0;
    for (const ks of this.groups) {
      const live = ks.filter((k) => b[k] !== 0);
      const bc = live.reduce((a, k) => a + b[k], 0);
      for (const k of live) g += b[k] / bc * square((b[k] - n[k]) / b[k]);
    }
    return g;
  }

  categoryLoss(n, b) {
    let g = 0;
    for (const ks of this.groups) {
      const bc = ks.reduce((a, k) => a + b[k], 0);
      if (bc === 0) continue;
      g += square((bc - ks.reduce((a, k) => a + n[k], 0)) / bc);
    }
    return g;
  }

  measure(n, b, z) {
    return 0.5 * (this.activityLoss(n, b) / Math.max(z[0], EPS) + this.categoryLoss(n, b) / Math.max(z[1], EPS));
  }

  /** 자유 an event took cannot be given back, so the values C divides by leave 자유 out. */
  startingLoss(n, b) {
    const bf = b.slice();
    bf[this.items.length] = 0;
    return [this.activityLoss(n, bf), this.categoryLoss(n, bf)];
  }

  // ---- candidates

  windows(k, d) {
    const av = this.items[k].availability ?? { kind: 'usualSlots' };
    if (av.kind === 'anytime') return [AWAKE];
    if (av.kind === 'windows') return av.byDay[d] ?? [];
    return this.slotWindows[k][d < 5 ? 0 : 1];
  }

  available(k, d, s, e) {
    return AWAKE[0] <= s && e + (this.items[k].travelAfter ?? 0) <= AWAKE[1]
      && this.windows(k, d).some(([a, z]) => a <= s && e <= z);
  }

  candidates(s, n, b, deadline) {
    const phase = deadline ? 'deadline' : 'balance';
    const nowDay = Math.trunc(s.now / 1440), nowTime = s.now % 1440;
    const before = total(this.shortagesOf(s, s.blocks));
    const daysOf = this.items.map(() => new Set());
    for (const x of s.blocks) if (x.kind === 'item') daysOf[this.keyIndex(x.key)].add(x.day);
    const out = [];
    for (let d = nowDay; d < 7; d++) {
      const lo = ceil15(Math.max(AWAKE[0], d === nowDay ? nowTime : 0));
      const cells = new Array(288).fill(BLOCKED);
      const owner = new Array(288).fill(-1);
      for (const x of s.blocks) {
        if (x.day !== d) continue;
        let t = BLOCKED;
        if (x.kind === 'buffer') t = BUFFER;
        else if (x.kind === 'empty') t = EMPTY;
        else if (x.kind === 'free') { if (!x.protected) t = FREE; }
        else if (x.kind === 'item' || x.kind === 'life') { if (deadline && x.source === 'balance') t = EARLIER; }
        for (let c = Math.trunc(x.start / 5); c < Math.trunc(x.end / 5); c++) { cells[c] = t; owner[c] = x.id; }
      }
      for (let c = 0; c < Math.trunc(lo / 5); c++) cells[c] = BLOCKED;
      for (let c = Math.trunc(AWAKE[1] / 5); c < 288; c++) cells[c] = BLOCKED;
      const onDay = new Set(s.blocks.filter((x) => x.day === d && x.kind === 'item').map((x) => x.key));

      // Rule 10 spreads an item's days, then the earlier day, the usual start, list order, the earlier start.
      const tie = (m) => {
        if (m.item == null) return [0, d, 0, -1, m.start];
        const k = this.keyIndex(m.item);
        const spread = daysOf[k].size ? Math.min(...[...daysOf[k]].map((o) => Math.abs(d - o))) : 7;
        const starts = this.usualStarts[k];
        const dev = starts.length ? Math.min(...starts.map((u) => Math.abs(m.start - u))) : 0;
        return [-spread, d, dev, k, m.start];
      };

      const scan = (cl, cut) => {
        const need = cut ? Math.trunc((cut.end - cut.start) / 5) : 0;
        const skip = cut ? this.keyIndex(cut.item) : -1;
        for (let k = 0; k < this.items.length; k++) {
          if (k === skip || (this.items[k].target === 'routine' && onDay.has(this.items[k].key))) continue;
          const tr = this.items[k].travelAfter ?? 0;
          for (const len of this.lengths[k]) {
            if (len < need * 5) continue;
            const s0 = cut ? Math.max(lo, ceil15(cut.end - len)) : lo;
            const s1 = Math.min(cut ? cut.start : Infinity, AWAKE[1] - len - tr);
            for (let st = s0; st <= s1; st += 15) {
              if (!this.available(k, d, st, st + len)) continue;
              const a = Math.trunc(st / 5), z = Math.trunc((st + len + tr) / 5);
              let blocked = false, cutCells = 0, buffer = 0, empty = 0, free = 0;
              const removed = new Set();
              for (let c = a; c < z; c++) {
                const v = cl[c];
                if (v === BLOCKED) { blocked = true; break; }
                if (v === CUT) cutCells++;
                else if (v === BUFFER) buffer++;
                else if (v === EMPTY) empty++;
                else if (v === FREE) free++;
                else if (v === EARLIER) removed.add(owner[c]);
              }
              if (blocked || cutCells !== need) continue;
              const m = {
                phase, day: d, item: this.items[k].key, start: st, end: st + len, travel: tr, cut: cut ?? null,
                removed: [...removed].sort((x, y) => x - y), buffer: buffer * 5, empty: empty * 5, free: free * 5, gain: 0,
              };
              out.push({ move: m, tie: tie(m) });
            }
          }
        }
      };

      scan(cells, null);
      // Room from a cut: a shortenable block, or a project or task block over its target, if no deadline gets worse.
      for (const x of s.blocks) {
        if (!(x.day === d && x.kind === 'item' && x.start >= lo && x.source === 'other')) continue;
        const k0 = this.keyIndex(x.key), len0 = x.end - x.start, over = n[k0] - b[k0];
        const pool = this.items[k0].target !== 'routine';
        const shrink = this.items[k0].shortenable ? strideThrough(30, len0 - 60, 30) : [];
        const release = over > 0 && pool ? strideThrough(30, Math.min(len0, over), 30).filter((c) => len0 - c >= 60 || c === len0) : [];
        for (const c of [...new Set([...shrink, ...release])].sort((p, q) => p - q)) {
          for (const isRelease of [true, false]) {
            if (!(isRelease ? release.includes(c) : shrink.includes(c))) continue;
            for (const tail of [true, false]) {
              if (!(tail || c !== len0)) continue;
              const [cs, ce] = tail ? [x.end - c, x.end] : [x.start, x.start + c];
              const cut = { block: x.id, item: x.key, start: cs, end: ce, length: len0 };
              const freed = emptyMove(phase, d, cs, ce, cut);
              if (pool && total(this.shortagesOf(s, this.blocksAfter(s.blocks, freed))) > before) continue;
              if (isRelease) out.push({ move: freed, tie: tie(freed) });
              const cutCells = cells.slice();
              for (let cc = Math.trunc(cs / 5); cc < Math.trunc(ce / 5); cc++) cutCells[cc] = CUT;
              scan(cutCells, cut);
            }
          }
        }
      }
    }
    return out;
  }

  amountsAfter(n, m) {
    const n2 = n.slice();
    if (m.item != null) n2[this.keyIndex(m.item)] += m.end - m.start;
    n2[this.items.length] -= m.free;
    if (m.cut) n2[this.keyIndex(m.cut.item)] -= m.cut.end - m.cut.start;
    return n2;
  }

  blocksAfter(blocks, m) {
    const bl = blocks.slice();
    if (m.cut) {
      const x = bl.splice(bl.findIndex((y) => y.id === m.cut.block), 1)[0];
      if (m.cut.start > x.start) bl.push({ ...x, end: m.cut.start });
      if (m.cut.end < x.end) bl.push({ ...x, start: m.cut.end });
    }
    if (m.item != null) bl.push(makeBlock({ day: m.day, start: m.start, end: m.end, kind: 'item', key: m.item }));
    return m.removed.length ? bl.filter((y) => !m.removed.includes(y.id)) : bl;
  }

  apply(m, s) {
    for (const id of m.removed) {
      const x = s.take(id);
      s.add(makeBlock({ day: x.day, start: x.start, end: x.end, kind: 'empty', key: '빈 시간' }));
    }
    if (m.cut) {
      const x = s.take(m.cut.block);
      if (m.cut.start > x.start) s.add({ ...x, end: m.cut.start });
      if (m.cut.end < x.end) s.add({ ...x, start: m.cut.end });
      if (m.item == null) s.add(makeBlock({ day: m.day, start: m.cut.start, end: m.cut.end, kind: 'empty', key: '빈 시간' }));
    }
    if (m.item == null) return;
    s.carve(m.day, m.start, m.end);
    s.add(makeBlock({ day: m.day, start: m.start, end: m.end, kind: 'item', key: m.item, source: m.phase }));
    if (m.travel > 0) {
      s.carve(m.day, m.end, m.end + m.travel);
      s.add(makeBlock({ day: m.day, start: m.end, end: m.end + m.travel, kind: 'life', key: '이동', source: m.phase }));
    }
  }

  // ---- proposing

  /** What a deadline still short could take from 꼭 쉬는 시간 before its due; shown, never used. */
  protectedCover(s) {
    const short = this.shortagesOf(s, s.blocks).filter((t) => t.minutes > 0);
    if (!this.coverOnce) {
      return short.map((t) => {
        let mins = 0;
        for (const x of s.blocks) {
          if (!(x.protected && x.kind === 'free')) continue;
          const a = Math.max(x.start, s.now - x.day * 1440), z = Math.min(x.end, t.due - x.day * 1440);
          for (const [wa, wz] of this.windows(this.keyIndex(t.pool), x.day)) mins += Math.max(0, Math.min(z, wz) - Math.max(a, wa));
        }
        return { pool: t.pool, task: t.task, short: t.minutes, protected: Math.max(0, mins) };
      });
    }
    // Whole quarter hours from Monday 00:00, each given once, in deadline order, up to what the task is short.
    const rest = new Set();
    for (const x of s.blocks) {
      if (!(x.protected && x.kind === 'free')) continue;
      for (let m = ceil15(x.start); m <= x.end - 15; m += 15) rest.add(x.day * 96 + m / 15);
    }
    const order = (t) => {
      const i = s.tasks.findIndex((u) => u.pool === t.pool && u.name === t.task);
      return [t.due, i < 0 ? Infinity : i];
    };
    const given = short.map(() => 0);
    const byOrder = short.map((_, i) => i).sort((i, j) => {
      const a = order(short[i]), b = order(short[j]);
      return cmp(a[0], b[0]) || cmp(a[1], b[1]);
    });
    for (const i of byOrder) {
      const t = short[i];
      for (let q = ceil15(s.now) / 15; q < Math.trunc(t.due / 15); q++) {
        if (!(given[i] < t.minutes && rest.has(q))) continue;
        const d = Math.trunc(q / 96), m = (q % 96) * 15;
        if (!(AWAKE[0] <= m && m + 15 <= AWAKE[1]
          && this.windows(this.keyIndex(t.pool), d).some(([a, z]) => a <= m && m + 15 <= z))) continue;
        rest.delete(q);
        given[i] += 15;
      }
    }
    return short.map((t, i) => ({ pool: t.pool, task: t.task, short: t.minutes, protected: given[i] }));
  }

  report(s, b, moves, cover) {
    const n = this.amounts(s.blocks);
    const N = this.items.length;
    const extra = {};
    this.items.forEach((it, k) => { if (it.target !== 'routine') extra[it.key] = b[k] - this.base[k]; });
    return {
      moves,
      rows: proposalRows(moves),
      extra,
      cover,
      short: this.items.map((it, k) => ({ item: it.key, minutes: b[k] - n[k] })).filter((x) => x.minutes > 0),
      deadlines: this.shortagesOf(s, s.blocks).filter((t) => t.minutes > 0),
      free: n[N],
      protectedFree: s.blocks.filter((x) => x.protected && x.kind === 'free').reduce((a, x) => a + x.end - x.start, 0),
    };
  }

  /** No proposal: what is short now. */
  assess(s) {
    return this.report(s, this.target(this.amounts(s.blocks), this.shortagesOf(s, s.blocks)), [], this.protectedCover(s));
  }

  /** Changes `s` as the proposal would and returns the proposal. */
  propose(s) {
    let n = this.amounts(s.blocks);
    const b = this.target(n, this.shortagesOf(s, s.blocks));
    const moves = [];
    let z = this.startingLoss(n, b);
    // Deadlines first, with no count limit and no 5% test; room comes in a fixed order and C only breaks ties within it.
    while (moves.length < DEADLINE_CAP) {
      const short = this.shortagesOf(s, s.blocks);
      const missing = total(short);
      if (missing <= 0) break;
      const risky = new Set(short.filter((x) => x.minutes > 0).map((x) => x.pool));
      let best = null;
      for (const { move: m, tie } of this.candidates(s, n, b, true)) {
        if (m.item == null || !risky.has(m.item)) continue;
        const reduced = missing - total(this.shortagesOf(s, this.blocksAfter(s.blocks, m)));
        if (reduced <= 0) continue;
        const room = m.removed.length ? 3 : m.cut ? 2 : m.free > 0 ? 1 : 0;
        const rank = [room, this.measure(this.amountsAfter(n, m), b, z), -reduced, ...tie];
        if (best === null || precedes(rank, best.rank)) best = { rank, move: m };
      }
      if (best === null) break;
      this.apply(best.move, s);
      moves.push(best.move);
      n = this.amounts(s.blocks);
    }
    const cover = this.protectedCover(s);
    z = this.startingLoss(n, b);
    for (let i = 0; i < BALANCE_LIMIT; i++) {
      const c0 = this.measure(n, b, z);
      let best = null;
      for (const { move: m, tie } of this.candidates(s, n, b, false)) {
        const c1 = this.measure(this.amountsAfter(n, m), b, z);
        if (c1 >= c0) continue;
        const rank = [c1, ...tie];
        if (best === null || precedes(rank, best.rank)) best = { rank, move: m };
      }
      if (best === null || !(c0 - best.rank[0] >= BALANCE_MIN_GAIN)) break;
      const m = { ...best.move, gain: c0 - best.rank[0] };
      this.apply(m, s);
      moves.push(m);
      n = this.amounts(s.blocks);
    }
    return this.report(s, b, moves, cover);
  }
}
