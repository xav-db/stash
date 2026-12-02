import React from "react";
import { interpolate, useCurrentFrame } from "remotion";
import { f, rise, typed } from "./anim";
import { blue, font, Window } from "./ui";

export type Message = { from: string; text: string; at: number; me?: boolean; copiedAt?: number };

const avatarColor: Record<string, string> = {
  Priya: "#c86bff", Leo: "#ff8a3d", Sam: blue,
};

/** A fictional team chat window ("Huddle"). Messages appear at their `at` second. */
export const Chat: React.FC<{
  x: number; y: number; w: number; h: number; messages: Message[]; title?: string;
  draft?: { text: string; from: number; paste?: boolean; sent: number };
}> = ({ x, y, w, h, messages, draft, title = "Huddle — #design" }) => {
  const frame = useCurrentFrame();
  const shown = messages.filter((m) => frame >= f(m.at));
  const draftText =
    draft && frame >= f(draft.from) && frame < f(draft.sent)
      ? draft.paste ? draft.text : typed(draft.text, frame, draft.from, 20)
      : "";
  return (
    <Window x={x} y={y} w={w} h={h} title={title}>
      <div style={{ position: "absolute", inset: "0 0 76px 0", display: "flex", flexDirection: "column", justifyContent: "flex-end", padding: "0 26px 10px", gap: 16, overflow: "hidden" }}>
        {shown.map((m) => {
          const enter = rise(frame, m.at, 0.3);
          const copied = m.copiedAt !== undefined ? rise(frame, m.copiedAt, 0.2) * (1 - rise(frame, m.copiedAt + 1.2, 0.3)) : 0;
          return (
            <div key={m.at + m.text} style={{ display: "flex", gap: 14, opacity: enter, transform: `translateY(${(1 - enter) * 14}px)` }}>
              <div style={{ width: 40, height: 40, borderRadius: 12, background: avatarColor[m.from] ?? "#777", flexShrink: 0, display: "flex", alignItems: "center", justifyContent: "center", fontWeight: 700, fontSize: 17, color: "white" }}>
                {m.from[0]}
              </div>
              <div style={{ minWidth: 0 }}>
                <div style={{ fontSize: 15, fontWeight: 700 }}>
                  {m.from}
                  {m.me && <span style={{ fontWeight: 400, opacity: 0.5 }}> (you)</span>}
                </div>
                <div
                  style={{
                    fontSize: 19, marginTop: 3, lineHeight: 1.35, padding: "2px 6px", marginLeft: -6, borderRadius: 8,
                    background: `rgba(47,125,255,${0.28 * copied})`, outline: copied > 0 ? `2px solid rgba(47,125,255,${copied})` : "none",
                  }}
                >
                  {m.text}
                </div>
              </div>
              {copied > 0 && (
                <span style={{ alignSelf: "center", fontSize: 13, fontWeight: 600, color: blue, opacity: copied }}>Copied</span>
              )}
            </div>
          );
        })}
      </div>
      <div
        style={{
          position: "absolute", left: 22, right: 22, bottom: 18, height: 50, borderRadius: 14, background: "#2a2e38",
          display: "flex", alignItems: "center", padding: "0 16px", fontSize: 18, fontFamily: font,
          color: draftText ? "white" : "rgba(255,255,255,0.35)",
        }}
      >
        {draftText || `Message ${title.split(" — ")[1] ?? ""}`}
        {draftText && Math.floor(frame / 15) % 2 === 0 && <span style={{ width: 2, height: 22, background: "white", marginLeft: 2 }} />}
      </div>
    </Window>
  );
};

/** Slow push-in on a window group for cinematic movement. */
export const usePush = (from: number, to: number, amount = 0.04) => {
  const frame = useCurrentFrame();
  return interpolate(frame, [f(from), f(to)], [1, 1 + amount], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
};
