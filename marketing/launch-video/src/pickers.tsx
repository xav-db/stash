import React from "react";
import { interpolate, useCurrentFrame } from "remotion";
import { f, rise } from "./anim";
import { blue, font, glass, mono } from "./ui";

export type IconName = "pin" | "link" | "text" | "search" | "key" | "person" | "clock" | "lock" | "note" | "fridge";

/** Tiny line icons standing in for the SF Symbols Stash uses. */
export const Icon: React.FC<{ name: IconName; color: string; size?: number }> = ({ name, color, size = 15 }) => {
  const p = { fill: "none", stroke: color, strokeWidth: 1.8, strokeLinecap: "round", strokeLinejoin: "round" } as const;
  const paths: Record<IconName, React.ReactNode> = {
    pin: <path {...p} fill={color} d="M9 2h6l-1 6 3 3v2H7v-2l3-3-1-6Zm3 11v8" />,
    link: <path {...p} d="M10 14a4 4 0 0 0 6 0l3-3a4 4 0 0 0-6-6l-1 1m2 4a4 4 0 0 0-6 0l-3 3a4 4 0 0 0 6 6l1-1" />,
    text: <path {...p} d="M4 6h16M4 11h16M4 16h10" />,
    search: <path {...p} d="M11 4a7 7 0 1 1 0 14 7 7 0 0 1 0-14Zm5 12 4 4" />,
    key: <path {...p} d="M14 4a5 5 0 1 1-4.6 7L4 16v4h4v-2h2v-2h2l1-1A5 5 0 0 1 14 4Zm1 3h.01" />,
    person: <path {...p} d="M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8Zm-7 8a7 7 0 0 1 14 0" />,
    clock: <path {...p} d="M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18Zm0 4v5l3 2" />,
    lock: <path {...p} d="M6 11h12v9H6zM8 11V8a4 4 0 0 1 8 0v3" />,
    note: <path {...p} d="M6 3h9l4 4v14H6zM9 12h7M9 16h5" />,
    fridge: <path {...p} d="M6 2h12v20H6zM6 10h12M9 5v2M9 13v3" />,
  };
  return (
    <svg width={size} height={size} viewBox="0 0 24 24">
      {paths[name]}
    </svg>
  );
};

export const SymbolTile: React.FC<{ icon: IconName; tint: string; size: number }> = ({ icon, tint, size }) => (
  <div
    style={{
      width: size, height: size, borderRadius: size * 0.3, background: `${tint}29`, display: "flex",
      alignItems: "center", justifyContent: "center", flexShrink: 0,
    }}
  >
    <Icon name={icon} color={tint} size={size * 0.5} />
  </div>
);

export const Keycap: React.FC<{ k: string }> = ({ k }) => (
  <span
    style={{
      fontSize: 11, fontWeight: 600, padding: "2px 6px", borderRadius: 5, background: "rgba(255,255,255,0.12)",
      color: "rgba(255,255,255,0.75)", fontFamily: font,
    }}
  >
    {k}
  </span>
);

export type Row = {
  id: string;
  icon: IconName;
  tint: string;
  title: string;
  subtitle?: string;
  accessory?: string;
  /** Seconds at which the row slides in (for "copied over time" beats). */
  enter?: number;
};

const ROW = 52;

/**
 * Stash's picker: a floating glass search capsule over a glass card holding the result list,
 * a detail pane and a hint bar. Authored at the real app's point size and scaled up.
 */
export const StashPanel: React.FC<{
  open: number;
  close: number;
  searchIcon: IconName;
  searchTint: string;
  query: string;
  placeholder: string;
  rows: Row[];
  /** Fractional while the highlight glides between rows. */
  selected: number;
  dimList?: boolean;
  detail: React.ReactNode;
  hints: [string, string][];
  scale?: number;
  /** Vertical centre of the panel. */
  top?: string;
}> = ({ open, close, searchIcon, searchTint, query, placeholder, rows, selected, dimList, detail, hints, scale = 1.32, top = "47%" }) => {
  const frame = useCurrentFrame();
  if (frame < f(open) || frame > f(close) + 6) return null;
  const appear = rise(frame, open, 0.28);
  const leave = rise(frame, close, 0.18);
  const opacity = appear * (1 - leave);
  const s = scale * interpolate(appear - leave, [0, 1], [0.94, 1]);
  const caret = Math.floor(frame / 15) % 2 === 0;

  return (
    <div
      style={{
        position: "absolute", left: "50%", top, width: 860, height: 560, opacity, fontFamily: font, color: "white",
        transform: `translate(-50%, -50%) scale(${s})`, display: "flex", flexDirection: "column", gap: 12, padding: 18,
      }}
    >
      <div style={{ ...glass, height: 60, borderRadius: 30, display: "flex", alignItems: "center", gap: 12, padding: "0 22px", fontSize: 22 }}>
        <SymbolTile icon={searchIcon} tint={searchTint} size={28} />
        <span style={{ opacity: query ? 1 : 0.45 }}>{query || placeholder}</span>
        {caret && <span style={{ width: 2, height: 26, background: blue, marginLeft: -10 }} />}
      </div>
      <div style={{ ...glass, flex: 1, borderRadius: 28, display: "flex", flexDirection: "column", overflow: "hidden" }}>
        <div style={{ flex: 1, display: "flex", minHeight: 0 }}>
          <div style={{ width: 390, position: "relative", padding: 8, opacity: dimList ? 0.55 : 1 }}>
            {rows.length > 0 && selected >= 0 && (
              <div
                style={{
                  position: "absolute", left: 8, right: 8, top: 8 + selected * ROW, height: ROW - 2, borderRadius: 14,
                  background: `${blue}3d`,
                  // Appears with its row, so it never sits on an empty slot.
                  opacity: (() => {
                    const enter = rows[Math.min(rows.length - 1, Math.round(selected))]?.enter;
                    return enter === undefined ? 1 : rise(frame, enter, 0.35);
                  })(),
                }}
              />
            )}
            {rows.map((r, i) => {
              const enter = r.enter === undefined ? 1 : rise(frame, r.enter, 0.35);
              return (
                <div
                  key={r.id}
                  style={{
                    position: "absolute", left: 8, right: 8, top: 8 + i * ROW, height: ROW - 2, display: "flex", alignItems: "center",
                    gap: 12, padding: "0 10px", opacity: enter, transform: `translateX(${(1 - enter) * -24}px)`,
                  }}
                >
                  <SymbolTile icon={r.icon} tint={r.tint} size={30} />
                  <div style={{ flex: 1, minWidth: 0 }}>
                    <div style={{ fontSize: 14, fontWeight: 500, whiteSpace: "nowrap", overflow: "hidden", textOverflow: "ellipsis" }}>{r.title}</div>
                    {r.subtitle && (
                      <div style={{ fontSize: 12, opacity: 0.6, whiteSpace: "nowrap", overflow: "hidden", textOverflow: "ellipsis" }}>{r.subtitle}</div>
                    )}
                  </div>
                  {r.accessory && <Keycap k={r.accessory} />}
                </div>
              );
            })}
          </div>
          <div style={{ width: 1, background: "rgba(255,255,255,0.1)" }} />
          <div style={{ flex: 1, padding: 20, minWidth: 0 }}>{detail}</div>
        </div>
        <div style={{ height: 1, background: "rgba(255,255,255,0.1)" }} />
        <div style={{ display: "flex", gap: 14, padding: "10px 18px", fontSize: 11, color: "rgba(255,255,255,0.6)" }}>
          {hints.map(([k, label]) => (
            <span key={k + label} style={{ display: "flex", gap: 5, alignItems: "center" }}>
              <Keycap k={k} />
              {label}
            </span>
          ))}
        </div>
      </div>
    </div>
  );
};

export const Badge: React.FC<{ text: string; tint: string }> = ({ text, tint }) => (
  <span style={{ fontSize: 11, fontWeight: 600, color: tint, padding: "3px 9px", borderRadius: 999, background: `${tint}26` }}>{text}</span>
);

/** Clipboard detail pane: badge, optional pin name, full text, stats. */
export const ClipDetail: React.FC<{ badge: string; tint: string; label?: string; text: string; meta: string }> = ({
  badge, tint, label, text, meta,
}) => (
  <div style={{ display: "flex", flexDirection: "column", gap: 14, height: "100%" }}>
    <div>
      <Badge text={badge} tint={tint} />
    </div>
    {label && <div style={{ fontSize: 18, fontWeight: 600 }}>{label}</div>}
    <div style={{ fontFamily: mono, fontSize: 12.5, lineHeight: 1.5, opacity: 0.85, whiteSpace: "pre-wrap", flex: 1 }}>{text}</div>
    <div style={{ fontSize: 11, opacity: 0.4 }}>{meta}</div>
  </div>
);
