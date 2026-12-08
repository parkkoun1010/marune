// The JavaScript engine must propose exactly what the two reference implementations proposed on the same weeks:
// the approved Python model (U0 final.py) with both app flags off, and the app's UsualWeekEngine.swift with both
// on. Every move is compared field by field (the C gain as its 64-bit pattern); each step's report and the final
// week, block ids included, by digest. Regenerate the fixtures with engine/tools/regen-expected.sh.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { generateScenario } from '../engine/tools/generate-scenarios.mjs';
import { demoScenarios } from '../engine/tools/demo-scenarios.mjs';
import { runScenario } from '../engine/scenario.js';
import { MOVE_FIELDS, canonical, compactMove, sha256 } from '../engine/tools/write-fixture.mjs';

const fixture = (name) => JSON.parse(fs.readFileSync(new URL(`./fixtures/${name}`, import.meta.url), 'utf8'));

function check(fx) {
  assert.deepEqual(fx.moveFields, MOVE_FIELDS);
  const demo = Object.fromEntries(['off', 'on'].flatMap((mode) => demoScenarios(mode)).map((sc) => [`${sc.id}:${sc.flags.coverOnce}`, sc]));
  let moves = 0;
  for (const c of fx.cases) {
    const sc = c.demo ? demo[`${c.id}:${c.flags.coverOnce}`] : generateScenario(c.seed, c.flags);
    assert.equal(sha256(sc), c.scenarioSha256, `${c.id}: the scenario is not the one the oracle ran`);
    const got = runScenario(sc);
    assert.equal(got.steps.length, c.steps.length, `${c.id}: step count`);
    got.steps.forEach((s, i) => {
      assert.deepEqual(s.moves.map(compactMove), c.steps[i].moves, `${c.id} step ${i}: moves`);
      assert.equal(sha256(canonical(s.report)), c.steps[i].reportSha256, `${c.id} step ${i}: report`);
      moves += s.moves.length;
    });
    assert.equal(got.nextID, c.nextID, `${c.id}: block ids used`);
    assert.equal(sha256(got.blocks), c.blocksSha256, `${c.id}: final week`);
  }
  return moves;
}

test('flags off: the same proposals as the approved Python model (U0 final.py)', () => {
  const fx = fixture('engine-final-py.json');
  const moves = check(fx);
  assert.ok(fx.cases.length >= 500 && moves > 2000);
});

test('deadlinesFromNow and coverOnce on: the same proposals as the app engine (UsualWeekEngine.swift)', () => {
  const fx = fixture('engine-swift.json');
  const moves = check(fx);
  assert.ok(fx.cases.length >= 500 && moves > 3000);
});
