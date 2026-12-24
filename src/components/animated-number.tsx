"use client";

import { useEffect, useLayoutEffect, useRef } from "react";
import {
  ROLL_REST,
  canRoll,
  introLaps,
  introPositions,
  nextPosition,
  onStrip,
  restPosition,
  rollParts,
} from "@/lib/roll";

const useIsoLayoutEffect = typeof window === "undefined" ? useEffect : useLayoutEffect;

const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

/** Strip rows at least this far apart (em), so a neighbouring digit never peeks in. */
const PITCH_EM = 1.2;

/**
 * Spaces the strip rows (the numbers sit on tight line heights, e.g. 0.9) and
 * shifts the strip so its resting row lines up with the real digit: a row's
 * glyph sits half the extra height lower than in the real line.
 */
function setPitch(el: HTMLElement) {
  const style = getComputedStyle(el);
  const line = parseFloat(style.lineHeight);
  const size = parseFloat(style.fontSize);
  if (!Number.isFinite(line) || !Number.isFinite(size)) return; // "normal": keep the line height
  const pitch = Math.max(line, PITCH_EM * size);
  el.style.setProperty("--roll-pitch", `${pitch}px`);
  el.style.setProperty("--roll-top", `${(line - pitch) / 2}px`);
}

/** Moves a column's strip; `still` jumps there without a transition. */
function place(col: HTMLElement, position: number, still: boolean) {
  if (still) col.setAttribute("data-still", "");
  col.style.setProperty("--p", String(position));
  if (still) {
    void col.offsetWidth; // commit the jump before transitions come back on
    col.removeAttribute("data-still");
  }
}

/**
 * A number that rolls like an odometer: every digit slides on its own strip
 * (one CSS transition per digit, no per-frame renders), forward when the
 * number goes up and backward when it goes down. On first show it rolls up
 * from 0. The text in the DOM is always the final value (copy, screen readers,
 * tests); the moving digits are drawn by CSS (`.roll-col::after` in
 * globals.css). Reduced motion: no movement.
 */
export function AnimatedNumber({ value, duration = 700 }: { value: number; duration?: number }) {
  const root = useRef<HTMLSpanElement>(null);
  const previous = useRef<number | null>(null);
  const positions = useRef(new Map<string, number>());
  const rolls = canRoll(value);

  useIsoLayoutEffect(() => {
    const el = root.current;
    if (!el || !rolls) return;
    const still = reducedMotion();
    setPitch(el);
    const before = previous.current;
    previous.current = value;
    const direction = before === null || value > before ? "up" : value < before ? "down" : "none";
    const seen = new Set<string>();
    let index = 0;
    for (const col of el.querySelectorAll<HTMLElement>("[data-roll]")) {
      const key = col.dataset.roll ?? "";
      const digit = Number(col.dataset.d);
      const current = positions.current.get(key);
      seen.add(key);
      let target: number;
      if (still) {
        target = ROLL_REST + digit;
      } else if (current === undefined) {
        // First roll from 0; a column that joins later (9.5 -> 10) rolls straight in.
        const { from, to } = introPositions(digit, before === null ? introLaps(index) : 0);
        place(col, from, true);
        target = to;
      } else {
        target = nextPosition(current, digit, direction);
        if (!onStrip(target)) {
          // Only after many changes in flight: re-centre (same digit), then roll.
          place(col, restPosition(current), true);
          target = nextPosition(restPosition(current), digit, direction);
        }
      }
      positions.current.set(key, target);
      place(col, target, still);
      index++;
    }
    for (const key of positions.current.keys()) if (!seen.has(key)) positions.current.delete(key);
  }, [value, rolls]);

  // Once a digit has settled, move its strip back to the middle lap (same digit,
  // same spot: invisible) so it can keep rolling either way.
  useEffect(() => {
    const el = root.current;
    if (!el) return;
    const settle = (event: TransitionEvent) => {
      const col = (event.target as HTMLElement).closest<HTMLElement>("[data-roll]");
      if (!col || event.propertyName !== "transform") return;
      const key = col.dataset.roll ?? "";
      const at = positions.current.get(key);
      if (at === undefined || at === restPosition(at)) return;
      positions.current.set(key, restPosition(at));
      place(col, restPosition(at), true);
    };
    el.addEventListener("transitionend", settle);
    return () => el.removeEventListener("transitionend", settle);
  }, []);

  if (!rolls) return <>{value}</>;
  return (
    <span ref={root} className="roll" style={{ "--roll-ms": `${duration}ms` } as React.CSSProperties}>
      {rollParts(value).map((part) =>
        part.kind === "digit" ? (
          <span key={part.key} className="roll-col" data-roll={part.key} data-d={part.digit}>
            <span className="roll-ghost">{part.char}</span>
          </span>
        ) : (
          <span key={part.key}>{part.char}</span>
        ),
      )}
    </span>
  );
}
