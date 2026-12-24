// Rolling-number maths (odometer style), pure and unit tested. Each digit of a
// number sits on its own vertical strip of 0-9 repeated ROLL_LAPS times; the
// strip slides (one CSS transform transition), so the motion is continuous
// instead of swapping whole numbers frame by frame. Positions count rows on
// the strip; a digit at rest sits in the middle lap (ROLL_REST + digit) so it
// can roll forward or backward a lap and a bit without running off the strip.

export const ROLL_LAPS = 8;
/** Rows on a strip: 0-9, ROLL_LAPS times. */
export const ROLL_ROWS = ROLL_LAPS * 10;
/** Where a digit rests: the middle lap. */
export const ROLL_REST = 30;
/** Most extra laps a column spins on its first roll. */
export const ROLL_MAX_LAPS = 2;

export type RollPart =
  | { kind: "digit"; key: string; digit: number; char: string }
  | { kind: "static"; key: string; char: string };

/**
 * The characters of a non-negative number, keyed by place value (units "i0",
 * tens "i1", the "." and the half "f1"), so a column keeps its identity when
 * the number gains or loses digits (9.5 -> 10 keeps the units column rolling).
 */
export function rollParts(value: number): RollPart[] {
  const text = String(value);
  const [whole, fraction = ""] = text.split(".");
  const parts: RollPart[] = [];
  for (let i = 0; i < whole.length; i++) {
    const char = whole[i];
    parts.push({ kind: "digit", key: `i${whole.length - 1 - i}`, digit: Number(char), char });
  }
  if (fraction) {
    parts.push({ kind: "static", key: "dot", char: "." });
    for (let i = 0; i < fraction.length; i++) {
      parts.push({ kind: "digit", key: `f${i + 1}`, digit: Number(fraction[i]), char: fraction[i] });
    }
  }
  return parts;
}

/** Only plain non-negative numbers roll; anything else is shown as text. */
export function canRoll(value: number): boolean {
  return Number.isFinite(value) && value >= 0 && !String(value).includes("e");
}

/**
 * Extra laps for a column's first roll, like a real counter: the leading digit
 * ticks straight to its value, each digit after it spins one more lap (max 2),
 * and all land together.
 */
export function introLaps(digitIndexFromLeft: number): number {
  return Math.max(0, Math.min(ROLL_MAX_LAPS, digitIndexFromLeft));
}

/** First roll of a column: from 0 to its digit, plus the given laps. */
export function introPositions(digit: number, laps: number): { from: number; to: number } {
  return { from: ROLL_REST, to: ROLL_REST + digit + 10 * Math.max(0, Math.min(ROLL_MAX_LAPS, laps)) };
}

/** True while a position is on the strip (a fallback guard; snapping keeps columns near the middle). */
export function onStrip(position: number): boolean {
  return position >= 0 && position < ROLL_ROWS;
}

/**
 * The next position for a column whose digit changes, rolling in the direction
 * the whole number moved (up: forward through 7, 8, 9, 0, 1; down: backward).
 */
export function nextPosition(current: number, digit: number, direction: "up" | "down" | "none"): number {
  const now = ((current % 10) + 10) % 10;
  if (now === digit) return current;
  if (direction === "down") return current - ((now - digit + 10) % 10);
  return current + ((digit - now + 10) % 10);
}

/** The same digit on the middle lap, where a column is snapped back after rolling. */
export function restPosition(position: number): number {
  return ROLL_REST + (((position % 10) + 10) % 10);
}
