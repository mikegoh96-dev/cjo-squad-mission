import assert from "node:assert/strict";
import { test } from "node:test";
import { ROLL_REST, ROLL_ROWS, canRoll, introLaps, introPositions, nextPosition, onStrip, restPosition, rollParts } from "./roll.ts";

const keys = (v: number) => rollParts(v).map((p) => p.key).join(",");
const chars = (v: number) => rollParts(v).map((p) => p.char).join("");

test("columns are keyed by place value, so they survive digit-count changes", () => {
  assert.equal(chars(14.5), "14.5");
  assert.equal(keys(14.5), "i1,i0,dot,f1");
  assert.equal(keys(15), "i1,i0", "14.5 -> 15 keeps the tens and units columns");
  assert.equal(keys(9.5), "i0,dot,f1");
  assert.equal(keys(10), "i1,i0", "9.5 -> 10: the units column keeps rolling, a tens column joins");
  assert.equal(chars(0), "0");
  assert.equal(chars(101), "101");
  assert.deepEqual(rollParts(7)[0], { kind: "digit", key: "i0", digit: 7, char: "7" });
});

test("only plain non-negative numbers roll", () => {
  for (const ok of [0, 0.5, 14.5, 101, 120000]) assert.ok(canRoll(ok), String(ok));
  for (const bad of [-1, Number.NaN, Number.POSITIVE_INFINITY, 1e21]) assert.ok(!canRoll(bad), String(bad));
});

test("intro: the leading digit ticks straight in, later digits spin more laps (max 2)", () => {
  assert.deepEqual([0, 1, 2, 3, 4].map(introLaps), [0, 1, 2, 2, 2]);
  assert.deepEqual(introPositions(2, 0), { from: ROLL_REST, to: ROLL_REST + 2 });
  assert.deepEqual(introPositions(0, 1), { from: ROLL_REST, to: ROLL_REST + 10 });
  assert.deepEqual(introPositions(5, 2), { from: ROLL_REST, to: ROLL_REST + 25 });
  assert.deepEqual(introPositions(5, 9), { from: ROLL_REST, to: ROLL_REST + 25 }, "laps are capped");
});

test("changes roll the short way in the direction the number moved", () => {
  const at = (d: number) => ROLL_REST + d;
  assert.equal(nextPosition(at(4), 5, "up"), at(5), "4 -> 5 rolls one row forward");
  assert.equal(nextPosition(at(9), 0, "up"), at(10), "9 -> 0 going up rolls forward through the wrap");
  assert.equal(nextPosition(at(5), 4, "down"), at(4), "5 -> 4 rolls one row back");
  assert.equal(nextPosition(at(0), 9, "down"), at(-1), "0 -> 9 going down rolls backward through the wrap");
  assert.equal(nextPosition(at(3), 3, "up"), at(3), "an unchanged digit stays put");
  assert.equal(nextPosition(at(2), 7, "none"), at(7));
});

test("a column always stays on the strip, even when changes arrive mid-roll", () => {
  // Worst case: the longest intro (rest + 29), then two more forward changes before it settles,
  // or three backward changes from rest.
  for (let d = 0; d < 10; d++) {
    const intro = introPositions(d, 2).to;
    for (let a = 0; a < 10; a++) {
      for (let b = 0; b < 10; b++) {
        const up = nextPosition(nextPosition(intro, a, "up"), b, "up");
        assert.ok(onStrip(up), `up ${d}->${a}->${b}: ${up}`);
        const down = nextPosition(nextPosition(nextPosition(ROLL_REST + d, a, "down"), b, "down"), d, "down");
        assert.ok(onStrip(down), `down ${d}->${a}->${b}: ${down}`);
      }
    }
  }
  assert.ok(!onStrip(-1) && !onStrip(ROLL_ROWS));
});

test("after rolling, a column snaps back to the middle lap showing the same digit", () => {
  assert.equal(restPosition(ROLL_REST + 27), ROLL_REST + 7);
  assert.equal(restPosition(ROLL_REST - 1), ROLL_REST + 9);
  assert.equal(restPosition(ROLL_REST + 4), ROLL_REST + 4);
});
