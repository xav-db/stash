import { Easing, interpolate } from "remotion";
import timeline from "./timeline.json";

export const FPS = timeline.fps;

/** Seconds → frames. Every timing in the video is written in seconds from the start. */
export const f = (seconds: number) => Math.round(seconds * FPS);

/** Seconds since the start for a frame. */
export const sec = (frame: number) => frame / FPS;

const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;
const ease = Easing.bezier(0.22, 1, 0.36, 1);

/** 0 → 1 over [start, start + duration] seconds, eased. */
export const rise = (frame: number, start: number, duration = 0.35) =>
  interpolate(frame, [f(start), f(start + duration)], [0, 1], { ...clamp, easing: ease });

/** Visible window: fades in at `from`, out at `to`. */
export const visible = (frame: number, from: number, to: number, fade = 0.3) =>
  Math.min(rise(frame, from, fade), 1 - rise(frame, to - fade, fade));

/** The first characters of `text` typed from `start` at `cps` characters per second. */
export const typed = (text: string, frame: number, start: number, cps = 16) =>
  text.slice(0, Math.max(0, Math.floor((frame - f(start)) / FPS * cps)));

/** Whether the frame is within [from, to) seconds. */
export const between = (frame: number, from: number, to: number) => frame >= f(from) && frame < f(to);

/**
 * A typed query from the timeline (`keys` with `cps`), so the screen, the key HUD and the key clicks in
 * the soundtrack share one source of timing.
 */
export const typing = (text: string, frame: number) => {
  const entry = timeline.keys.find((k) => k.cps !== undefined && k.keys.join("") === text);
  if (entry?.cps === undefined) throw new Error(`No typing entry for "${text}" in timeline.json`);
  return typed(text, frame, entry.at, entry.cps);
};
