import assert from "node:assert/strict";
import { test } from "node:test";
import { applyTap, rebaseTaps, withLocalChanges } from "./board.ts";
import { CASE_STEP, addedPhrase, animatedCount, casesWord, isHalfStep, roundHalf } from "./cases.ts";
import { crossedMilestone, formatDelta, heroMessage, missionProgress, pluralCases, unlockMessage, monthMilestones, nextMilestone } from "./mission.ts";

test("every tap is half a case", () => {
  assert.equal(CASE_STEP, 0.5);
  assert.equal(applyTap(0, CASE_STEP), 0.5);
  assert.equal(applyTap(applyTap(0, CASE_STEP), CASE_STEP), 1);
  assert.equal(applyTap(2.5, -CASE_STEP), 2);
  assert.equal(applyTap(0, -CASE_STEP), 0, "never below zero");
  assert.equal(applyTap(1000, CASE_STEP), 1000, "never above the maximum");
  assert.equal(applyTap(999.5, CASE_STEP), 1000);
});

test("ten thousand taps stay exactly on the half grid", () => {
  let n = 0;
  for (let i = 0; i < 2000; i++) n = applyTap(n, CASE_STEP);
  assert.equal(n, 1000);
  for (let i = 0; i < 1999; i++) n = applyTap(n, -CASE_STEP);
  assert.equal(n, 0.5);
});

test("conflict rebase keeps unsaved half taps on top of the newer total", () => {
  // This phone showed 2 (confirmed 1); another phone saved 3.5 meanwhile.
  assert.equal(rebaseTaps(2, 1, 3.5), 4.5);
  assert.deepEqual(withLocalChanges({ a: 1, b: 2.5 }, { a: 1.5 }), { counts: { a: 1.5, b: 2.5 }, delta: 0.5, total: 4 });
});

test("helpers", () => {
  assert.equal(roundHalf(2.4999999), 2.5);
  assert.equal(roundHalf(-0.2), 0);
  assert.ok(Object.is(roundHalf(-0.2), 0), "no negative zero");
  for (const ok of [0, 0.5, 1, 2.5, 1000, -1.5]) assert.ok(isHalfStep(ok), String(ok));
  for (const bad of [0.3, 2.25, Number.NaN, Number.POSITIVE_INFINITY, "1", null]) assert.ok(!isHalfStep(bad), String(bad));
  assert.equal(casesWord(1), "case");
  assert.equal(casesWord(0.5), "cases");
  assert.equal(casesWord(2.5), "cases");
  assert.equal(addedPhrase(0.5), "half a case");
  assert.equal(addedPhrase(1), "a case");
  assert.equal(addedPhrase(1.5), "1.5 cases");
});

test("count-ups end exactly on halves and keep whole steps for whole numbers", () => {
  assert.equal(animatedCount(0, 14.5, 1), 14.5);
  assert.equal(animatedCount(0, 14.5, 0.5), 7.5);
  assert.ok(isHalfStep(animatedCount(0, 14.5, 0.37)));
  assert.equal(animatedCount(0, 30, 0.5), 15);
  assert.ok(Number.isInteger(animatedCount(0, 182972, 0.37)), "PC$ amounts and whole counts stay whole");
});

test("wording with halves", () => {
  assert.equal(pluralCases(0.5), "0.5 cases");
  assert.equal(pluralCases(1), "1 case");
  assert.equal(pluralCases(15.5), "15.5 cases");
  assert.equal(formatDelta(0.5), "+0.5");
  assert.equal(formatDelta(-1.5), "−1.5");
  assert.throws(() => formatDelta(0.3), RangeError);
  assert.equal(heroMessage(missionProgress(14.5, 30), "current", "December"), "We're 15.5 cases away");
  assert.equal(heroMessage(missionProgress(30.5, 30), "current", "December"), "December cleared · 0.5 cases above target");
  const p = missionProgress(14.5, 30);
  assert.equal(unlockMessage(p, nextMilestone(monthMilestones(p, "December"))), "0.5 more cases to unlock Halfway there");
});

test("milestones: whole thresholds, reached by halves", () => {
  assert.equal(crossedMilestone(0, 0.5, 30, "December"), null, "half a case does not start the mission");
  assert.equal(crossedMilestone(0.5, 1, 30, "December")?.key, "started");
  assert.equal(crossedMilestone(14.5, 15, 30, "December")?.key, "halfway");
  assert.equal(crossedMilestone(29.5, 30, 30, "December")?.key, "cleared");
});

test("notifications with half cases", async () => {
  const { renderJob } = await import("./push/jobs.ts");
  const { casesAddedMessage } = await import("./push/message.ts");
  const activity = renderJob("activity", { month: "2026-12-01", total: 14.5, target: 40, names: ["Claire"] });
  assert.match(activity.body, /Squad: 14\.5 \/ 40 for December · 25\.5 cases to go/);
  const recap = renderJob("recap", { month: "2026-12-01", net: 1.5, total: 14.5, target: 40, milestones: [] });
  assert.match(recap.body, /\+1\.5 cases last week\./);
  assert.match(recap.body, /December: 14\.5 \/ 40 · 25\.5 cases to go/);
  const rally = renderJob("rally", { month: "2026-12-01", total: 36.5, target: 40 });
  assert.match(rally.body, /3\.5 cases away from clearing December/);
  assert.throws(() => renderJob("activity", { month: "2026-12-01", total: 14.3, target: 40, names: [] }), TypeError);
  assert.throws(() => renderJob("activity", { month: "2026-12-01", total: 14, target: 40.5, names: [] }), TypeError, "targets stay whole");
  const legacy = casesAddedMessage({ squadMemberId: "a", name: "Claire", added: 0.5, squadTotal: 14.5, target: 40, monthLabel: "December" });
  assert.match(legacy.title, /Claire added half a case/);
  assert.equal(legacy.body, "Squad: 14.5 / 40 for December · 25.5 cases to go");
});
