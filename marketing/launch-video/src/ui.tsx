import React from "react";
import { AbsoluteFill, interpolate, useCurrentFrame } from "remotion";
import { f, rise, visible } from "./anim";
import timeline from "./timeline.json";

export const font = `-apple-system, "SF Pro Text", "Helvetica Neue", sans-serif`;
export const mono = `"SF Mono", ui-monospace, Menlo, monospace`;
export const blue = "#2F7DFF";

/** Dark glass, matching Stash's Liquid Glass panels in dark mode. */
export const glass: React.CSSProperties = {
  background: "rgba(30, 34, 46, 0.66)",
  backdropFilter: "blur(30px) saturate(170%)",
  WebkitBackdropFilter: "blur(30px) saturate(170%)",
  border: "1px solid rgba(255,255,255,0.14)",
  boxShadow: "0 30px 90px rgba(0,0,0,0.5), inset 0 1px 0 rgba(255,255,255,0.14)",
};

export const Wallpaper: React.FC = () => (
  <AbsoluteFill
    style={{
      background:
        "radial-gradient(1200px 700px at 20% 15%, rgba(47,125,255,0.35), transparent 60%)," +
        "radial-gradient(900px 600px at 85% 80%, rgba(26,79,196,0.45), transparent 60%)," +
        "linear-gradient(160deg, #0a0f1c 0%, #0d1730 45%, #05070d 100%)",
    }}
  />
);

/** Stash's menu bar icon: a clipboard glyph. */
const ClipboardGlyph: React.FC<{ size?: number }> = ({ size = 16 }) => (
  <svg width={size} height={size} viewBox="0 0 16 16" fill="none" stroke="white" strokeWidth={1.4}>
    <rect x="3" y="2.5" width="10" height="12" rx="2" />
    <rect x="5.5" y="1.2" width="5" height="2.6" rx="1" fill="#0d1730" />
  </svg>
);

export const MenuBar: React.FC<{ app: string; clock: string }> = ({ app, clock }) => (
  <div
    style={{
      position: "absolute", top: 0, left: 0, right: 0, height: 34, display: "flex", alignItems: "center",
      padding: "0 18px", gap: 22, color: "white", fontFamily: font, fontSize: 15,
      background: "rgba(10,14,24,0.45)", backdropFilter: "blur(20px)",
    }}
  >
    <span style={{ fontWeight: 700 }}>{app}</span>
    {["File", "Edit", "View", "Window", "Help"].map((m) => (
      <span key={m} style={{ opacity: 0.85 }}>{m}</span>
    ))}
    <div style={{ flex: 1 }} />
    <ClipboardGlyph />
    <span style={{ opacity: 0.85 }}>⌁ 92%</span>
    <span style={{ fontVariantNumeric: "tabular-nums" }}>{clock}</span>
  </div>
);

/** A dark-mode macOS window. */
export const Window: React.FC<{
  x: number; y: number; w: number; h: number; title: string; children: React.ReactNode;
  opacity?: number; light?: boolean;
}> = ({ x, y, w, h, title, children, opacity = 1, light = false }) => (
  <div
    style={{
      position: "absolute", left: x, top: y, width: w, height: h, borderRadius: 16, overflow: "hidden",
      background: light ? "#f5f6f8" : "#1b1e26", color: light ? "#111" : "#e8eaf0", fontFamily: font,
      boxShadow: "0 30px 80px rgba(0,0,0,0.55), 0 0 0 1px rgba(255,255,255,0.08)", opacity,
    }}
  >
    <div
      style={{
        height: 44, display: "flex", alignItems: "center", padding: "0 16px", gap: 9,
        borderBottom: light ? "1px solid #e2e4e9" : "1px solid rgba(255,255,255,0.06)",
        background: light ? "#eceef2" : "#22262f",
      }}
    >
      {["#ff5f57", "#febc2e", "#28c840"].map((c) => (
        <span key={c} style={{ width: 13, height: 13, borderRadius: 7, background: c }} />
      ))}
      <span style={{ flex: 1, textAlign: "center", fontSize: 14, fontWeight: 600, opacity: 0.7, marginRight: 60 }}>
        {title}
      </span>
    </div>
    <div style={{ position: "relative", height: h - 44 }}>{children}</div>
  </div>
);

/** Bottom-centre keystroke display, like Spaceman's. Shows each press for ~0.9 s. */
export const KeyHUD: React.FC = () => {
  const frame = useCurrentFrame();
  const press = [...timeline.keys].reverse().find((k) => frame >= f(k.at) && frame < f(k.at + (k.typing ? 1.4 : 0.9)));
  if (!press) return null;
  const opacity = visible(frame, press.at, press.at + (press.typing ? 1.4 : 0.9), 0.12);
  const pop = interpolate(rise(frame, press.at, 0.18), [0, 1], [0.92, 1]);
  const shown = press.typing
    ? press.keys.slice(0, Math.min(press.keys.length, Math.floor((frame - f(press.at)) / 3) + 1))
    : press.keys;
  return (
    <div
      style={{
        position: "absolute", bottom: 46, left: "50%", transform: `translateX(-50%) scale(${pop})`, opacity,
        display: "flex", gap: 10, padding: "12px 16px", borderRadius: 22, ...glass,
        background: "rgba(14,16,22,0.72)",
      }}
    >
      {shown.map((k, i) => (
        <span
          key={i}
          style={{
            minWidth: 46, height: 46, padding: "0 12px", borderRadius: 11, display: "flex", alignItems: "center",
            justifyContent: "center", color: "white", fontFamily: font, fontSize: 24, fontWeight: 600,
            background: "linear-gradient(#3a3f4c, #262a34)", boxShadow: "inset 0 1px 0 rgba(255,255,255,0.18), 0 2px 0 #0b0d12",
          }}
        >
          {k}
        </span>
      ))}
    </div>
  );
};

/** Bottom-left feature caption that teaches the product while the story plays. */
export const Captions: React.FC = () => {
  const frame = useCurrentFrame();
  return (
    <>
      {timeline.captions.map((c) => {
        const o = visible(frame, c.from, c.to, 0.25);
        if (o <= 0) return null;
        const slide = interpolate(rise(frame, c.from, 0.4), [0, 1], [18, 0]);
        return (
          <div
            key={c.from}
            style={{
              position: "absolute", left: 64, bottom: 56, opacity: o, transform: `translateY(${slide}px)`,
              fontFamily: font, color: "white", textShadow: "0 2px 20px rgba(0,0,0,0.6)",
            }}
          >
            <div style={{ fontSize: 34, fontWeight: 700, letterSpacing: -0.5 }}>{c.title}</div>
            <div style={{ fontSize: 20, opacity: 0.75, marginTop: 4 }}>{c.detail}</div>
          </div>
        );
      })}
    </>
  );
};

/** Full-screen thriller interstitial, e.g. "TUESDAY · 11:52 AM". */
export const TimeCard: React.FC<{ from: number; to: number; day: string; time: string; red?: boolean }> = ({
  from, to, day, time, red,
}) => {
  const frame = useCurrentFrame();
  const o = visible(frame, from, to, 0.2);
  if (o <= 0) return null;
  const drift = interpolate(frame, [f(from), f(to)], [1.0, 1.06]);
  return (
    <AbsoluteFill style={{ background: "black", opacity: o, alignItems: "center", justifyContent: "center" }}>
      <div style={{ transform: `scale(${drift})`, textAlign: "center", fontFamily: font, color: "white" }}>
        <div style={{ fontSize: 26, letterSpacing: 10, opacity: 0.6 }}>{day}</div>
        <div style={{ fontSize: 120, fontWeight: 700, letterSpacing: -3, color: red ? "#ff4d4d" : "white", fontVariantNumeric: "tabular-nums" }}>
          {time}
        </div>
      </div>
    </AbsoluteFill>
  );
};

/** Small glass notification under the menu bar. */
export const Toast: React.FC<{ from: number; to: number; icon: string; title: string; detail: string }> = ({
  from, to, icon, title, detail,
}) => {
  const frame = useCurrentFrame();
  const o = visible(frame, from, to, 0.25);
  if (o <= 0) return null;
  const slide = interpolate(rise(frame, from, 0.35), [0, 1], [-30, 0]);
  return (
    <div
      style={{
        position: "absolute", right: 24, top: 50, width: 400, padding: "16px 18px", borderRadius: 22, display: "flex",
        gap: 14, alignItems: "center", opacity: o, transform: `translateY(${slide}px)`, fontFamily: font, color: "white", ...glass,
      }}
    >
      <div style={{ width: 44, height: 44, borderRadius: 12, background: `${blue}33`, display: "flex", alignItems: "center", justifyContent: "center", fontSize: 24 }}>
        {icon}
      </div>
      <div>
        <div style={{ fontSize: 17, fontWeight: 600 }}>{title}</div>
        <div style={{ fontSize: 14, opacity: 0.7, marginTop: 2 }}>{detail}</div>
      </div>
    </div>
  );
};
