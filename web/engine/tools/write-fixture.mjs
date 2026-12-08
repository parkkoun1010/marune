// Turns an oracle's results into a test fixture: every move in full, the rest of each step and the final week as
// SHA-256 digests (tests/engine-equivalence.test.mjs rebuilds each scenario and recomputes them).
//   node write-fixture.mjs <scenarios.json> <results.json> <oracle> <source> > fixture.json
import fs from 'node:fs';
import crypto from 'node:crypto';
import { pathToFileURL } from 'node:url';

export const MOVE_FIELDS = ['phase', 'day', 'item', 'start', 'end', 'travel', 'cut', 'removed', 'buffer', 'empty', 'free', 'gain'];
export const CUT_FIELDS = ['block', 'item', 'start', 'end', 'length'];

export const sha256 = (value) => crypto.createHash('sha256').update(JSON.stringify(value)).digest('hex');

export function compactMove(m) {
  return MOVE_FIELDS.map((f) => (f === 'cut' ? (m.cut ? CUT_FIELDS.map((c) => m.cut[c]) : null) : m[f]));
}

// Key order differs between producers, so digests are taken over sorted keys.
export function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical);
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.keys(value).sort().map((k) => [k, canonical(value[k])]));
  }
  return value;
}

// A case names how to rebuild its scenario (a generator seed, or the demo week of demo-scenarios.mjs) and its digest.
export function caseOf(sc, result) {
  return {
    id: sc.id,
    ...(sc.seed !== undefined ? { seed: sc.seed } : { demo: true }),
    flags: sc.flags,
    scenarioSha256: sha256(sc),
    steps: result.steps.map((s) => ({ moves: s.moves.map(compactMove), reportSha256: sha256(canonical(s.report)) })),
    nextID: result.nextID,
    blocksSha256: sha256(result.blocks),
  };
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [scFile, resultFile, oracle, source] = process.argv.slice(2);
  const scenarios = JSON.parse(fs.readFileSync(scFile, 'utf8'));
  const results = JSON.parse(fs.readFileSync(resultFile, 'utf8'));
  if (scenarios.length !== results.length) throw new Error('scenario and result counts differ');
  const cases = scenarios.map((sc, i) => {
    if (results[i].id !== sc.id) throw new Error(`result ${i} is for ${results[i].id}, not ${sc.id}`);
    return caseOf(sc, results[i]);
  });
  process.stdout.write(JSON.stringify({ oracle, source, moveFields: MOVE_FIELDS, cutFields: CUT_FIELDS, cases }) + '\n');
}
