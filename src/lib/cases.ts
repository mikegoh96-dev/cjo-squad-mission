// Case counts move in steps of half a case (owner's request, 2026-12-20): every
// - / + tap is 0.5, so a full case is two taps. Counts are 0..1000 in steps of
// 0.5; monthly targets and milestone thresholds stay whole numbers. Halves are
// exact in binary floating point, so sums and differences never drift; values
// are still snapped to the half grid wherever they are computed. Pure, unit tested.

/** One tap on a member card. */
export const CASE_STEP = 0.5;

/** Snaps to the nearest half (2.4999999 -> 2.5, -0 -> 0). */
export function roundHalf(n: number): number {
  return Math.round(n * 2) / 2 + 0;
}

/** True for a whole or half number (…, -1, -0.5, 0, 0.5, 1, …). */
export function isHalfStep(n: unknown): n is number {
  return typeof n === "number" && Number.isFinite(n) && Number.isInteger(n * 2);
}

/** "a case" (1), "half a case" (0.5), "2.5 cases": for "Claire added …". */
export function addedPhrase(n: number): string {
  if (n === 1) return "a case";
  if (n === 0.5) return "half a case";
  return `${n} ${casesWord(n)}`;
}

/** "case" for exactly 1, "cases" otherwise ("0.5 cases", "2.5 cases"). */
export function casesWord(n: number): "case" | "cases" {
  return Math.abs(n) === 1 ? "case" : "cases";
}

/**
 * A count while it animates towards `to`: whole steps between whole numbers,
 * half steps when either end is a half (so 0 -> 14.5 ends exactly on 14.5).
 */
export function animatedCount(from: number, to: number, progress: number): number {
  const x = from + (to - from) * progress;
  return Number.isInteger(from) && Number.isInteger(to) ? Math.round(x) : roundHalf(x);
}
