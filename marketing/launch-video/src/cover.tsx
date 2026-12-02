import React from "react";
import { AbsoluteFill, Img, staticFile } from "remotion";
import { ClipDetail, Row, StashPanel } from "./pickers";
import { blue, font, Wallpaper } from "./ui";

const orange = "#ff9f0a";
const gray = "#9aa3b5";
const purple = "#bf5af2";

const rows: Row[] = ([
  { id: "sync", icon: "pin", tint: orange, title: "Weekly sync", subtitle: "zoom.us/j/88120451377" },
  { id: "review", icon: "pin", tint: orange, title: "Design review", subtitle: "meet.example.com/design-review" },
  { id: "figma", icon: "link", tint: blue, title: "figma.com/file/stash-ui", subtitle: "2 min ago" },
  { id: "key", icon: "lock", tint: purple, title: "OpenAI key", subtitle: "••••••••3f9a · 8 min ago" },
  { id: "brew", icon: "text", tint: gray, title: "brew install --cask xav-db/tap/stash", subtitle: "11 min ago" },
  { id: "commit", icon: "text", tint: gray, title: "git commit -m \"glass picker\"", subtitle: "24 min ago" },
] satisfies Row[]).map((r, i) => ({ ...r, accessory: `⌘${i + 1}` }));

/** Product shot: the picker on its own, used as the video's first frame and as a still. */
export const Cover: React.FC = () => (
  <AbsoluteFill style={{ background: "black" }}>
    <Wallpaper />
    {/* Soft light behind the panel so it lifts off the wallpaper. */}
    <AbsoluteFill style={{ background: "radial-gradient(760px 420px at 50% 60%, rgba(47,125,255,0.28), transparent 70%)" }} />
    <div
      style={{
        position: "absolute", top: 92, left: 0, right: 0, display: "flex", alignItems: "center", justifyContent: "center",
        gap: 18, fontFamily: font, color: "white",
      }}
    >
      <Img src={staticFile("icon.png")} style={{ width: 76, height: 76 }} />
      <div style={{ fontSize: 60, fontWeight: 700, letterSpacing: -1.5 }}>Stash</div>
      <div style={{ width: 1, height: 40, background: "rgba(255,255,255,0.25)", margin: "0 8px" }} />
      <div style={{ fontSize: 30, opacity: 0.7 }}>Your clipboard, remembered.</div>
    </div>
    <StashPanel
      open={-10} close={10_000} top="56%" scale={1.42} searchIcon="search" searchTint={gray} query=""
      placeholder="Search clipboard" rows={rows} selected={0}
      detail={<ClipDetail badge="Pinned" tint={orange} label="Weekly sync" text="https://zoom.us/j/88120451377" meta="pinned · kept until you remove it" />}
      hints={[["⏎", "paste"], ["⇧⏎", "copy"], ["⌘P", "pin"], ["⌘R", "name"], ["⌘L", "mark secret"], ["⌘⌫", "delete"]]}
    />
  </AbsoluteFill>
);
