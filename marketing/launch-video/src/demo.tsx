import React from "react";
import { AbsoluteFill, Img, interpolate, random, staticFile, useCurrentFrame } from "remotion";
import { between, f, rise, typing, visible } from "./anim";
import { Chat, Message } from "./chat";
import { ClipDetail, IconName, Keycap, Row, StashPanel, SymbolTile } from "./pickers";
import { blue, font, glass, mono, Toast, Window } from "./ui";

const orange = "#ff9f0a";
const teal = "#2ac3b0";
const gray = "#9aa3b5";
const purple = "#bf5af2";
const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;
const clipHints: [string, string][] = [
  ["⏎", "paste"], ["⇧⏎", "copy"], ["⌘P", "pin"], ["⌘R", "name"], ["⌥⌘↑↓", "reorder"], ["⌘⌫", "delete"],
];

// MARK: Clipboard content

const review: Row = { id: "review", icon: "pin", tint: orange, title: "Design review", subtitle: "meet.example.com/design-review" };
const figma: Row = { id: "figma", icon: "link", tint: blue, title: "figma.com/file/stash-ui", subtitle: "2 min ago" };
const brew: Row = { id: "brew", icon: "text", tint: gray, title: "brew install --cask xav-db/tap/stash", subtitle: "11 min ago" };
const commit: Row = { id: "commit", icon: "text", tint: gray, title: "git commit -m \"glass picker\"", subtitle: "24 min ago" };
const sql: Row = { id: "sql", icon: "text", tint: gray, title: "SELECT * FROM users WHERE plan = 'pro'", subtitle: "1 hr ago" };
const thanks: Row = { id: "thanks", icon: "text", tint: gray, title: "Thanks — shipping today 🚀", subtitle: "yesterday" };
// A copied API key: Stash recognises it and shows it masked, like the real app.
const apiKey: Row = { id: "key", icon: "lock", tint: purple, title: "OpenAI key", subtitle: "••••••••3f9a · 8 min ago" };
const sync: Row = { id: "sync", icon: "link", tint: blue, title: "zoom.us/j/88120451377", subtitle: "5 min ago" };

const numbered = (rows: Row[]) => rows.map((r, i) => ({ ...r, accessory: i < 9 ? `⌘${i + 1}` : undefined }));

// MARK: Intro

export const Intro: React.FC = () => {
  const frame = useCurrentFrame();
  if (frame > f(4.2)) return null;
  const icon = rise(frame, 0.3, 0.7);
  const name = rise(frame, 0.9, 0.5);
  const tag = rise(frame, 1.4, 0.5);
  const out = rise(frame, 3.5, 0.6);
  return (
    <AbsoluteFill
      style={{
        background: "radial-gradient(900px 520px at 50% 10%, #16203a, #050608 70%)", alignItems: "center",
        justifyContent: "center", fontFamily: font, color: "white", opacity: 1 - out,
      }}
    >
      <div style={{ transform: `scale(${1 + out * 0.15})`, display: "flex", flexDirection: "column", alignItems: "center" }}>
        <Img src={staticFile("icon.png")} style={{ width: 200, height: 200, opacity: icon, transform: `translateY(${(1 - icon) * 30}px) scale(${0.8 + 0.2 * icon})` }} />
        <div style={{ fontSize: 96, fontWeight: 700, letterSpacing: -3, marginTop: 6, opacity: name }}>Stash</div>
        <div style={{ fontSize: 34, opacity: 0.65 * tag, marginTop: 2 }}>Your clipboard, remembered.</div>
      </div>
    </AbsoluteFill>
  );
};

// MARK: History, search, pins (one continuous desktop)

const chatMessages: Message[] = [
  { from: "Priya", text: "can someone drop the Figma + how to install Stash?", at: 0 },
  { from: "Sam", text: "figma.com/file/stash-ui", at: 8.4, me: true },
  { from: "Sam", text: "brew install --cask xav-db/tap/stash", at: 13.0, me: true },
  { from: "Leo", text: "and the weekly sync link? 🙏", at: 13.6 },
  { from: "Sam", text: "zoom.us/j/88120451377", at: 21.6, me: true },
];

export const Clipboard: React.FC = () => {
  const frame = useCurrentFrame();
  if (!between(frame, 3.5, 22.4)) return null;

  // Beat 1 (5.7–7.8): history, ↓ to the Figma link, ⏎ paste.
  // Beat 2 (9.3–12.6): search "brew", ⏎ paste.
  // Beat 3 (14.3–20.8): pin + name the sync link, reorder it to the top, ⌘1.
  const beat = frame < f(9.0) ? 1 : frame < f(14.0) ? 2 : 3;
  const query = beat === 2 ? typing("brew", frame) : "";
  const pinned = frame >= f(15.2);
  const naming = frame >= f(16.0) && frame < f(17.6);
  const named = frame >= f(17.6);
  const onTop = frame >= f(18.4);

  const syncPin: Row = { ...sync, icon: "pin", tint: orange, title: named ? "Weekly sync" : sync.title, subtitle: named ? sync.title : "just now" };
  const historyRows = [figma, brew, apiKey, commit, sql, thanks];
  const rows: Row[] =
    beat === 1 ? [review, ...historyRows]
    : beat === 2 ? (query.length > 0 ? [brew].filter((r) => r.title.includes(query)) : [review, ...historyRows])
    : pinned ? (onTop ? [syncPin, review, figma, brew, apiKey, commit] : [review, syncPin, figma, brew, apiKey, commit])
    : [review, figma, sync, brew, apiKey, commit];

  const selected =
    beat === 1 ? interpolate(frame, [f(6.8), f(7.0)], [0, 1], clamp)
    : beat === 2 ? 0
    : frame < f(15.2) ? 2
    : frame < f(18.4) ? 1
    : interpolate(frame, [f(18.4), f(18.6)], [1, 0], clamp);

  const draft =
    beat === 1 ? { text: figma.title, from: 7.9, paste: true, sent: 8.4 }
    : beat === 2 ? { text: brew.title, from: 12.7, paste: true, sent: 13.0 }
    : { text: sync.title, from: 21.0, paste: true, sent: 21.6 };

  const detail =
    beat === 1 ? (selected < 0.5
      ? <ClipDetail badge="Pinned" tint={orange} label="Design review" text="https://meet.example.com/design-review" meta="38 characters · 1 line" />
      : <ClipDetail badge="Link" tint={blue} text="https://figma.com/file/stash-ui" meta="31 characters · copied 2 min ago" />)
    : beat === 2 ? (query.length > 0
      ? <ClipDetail badge="Text" tint={gray} text="brew install --cask xav-db/tap/stash" meta="36 characters · copied 11 min ago" />
      : <ClipDetail badge="Pinned" tint={orange} label="Design review" text="https://meet.example.com/design-review" meta="38 characters · 1 line" />)
    : <ClipDetail badge={pinned ? "Pinned" : "Link"} tint={pinned ? orange : blue} label={named ? "Weekly sync" : undefined} text="https://zoom.us/j/88120451377" meta={pinned ? "pinned · kept until you remove it" : "copied 5 min ago"} />;

  return (
    <AbsoluteFill style={{ opacity: rise(frame, 3.6, 0.6) }}>
      <Window x={1090} y={160} w={680} h={560} title="Notes — Launch checklist">
        <div style={{ padding: 30, fontSize: 20, lineHeight: 2 }}>
          <div style={{ fontSize: 28, fontWeight: 700, marginBottom: 6 }}>Launch checklist</div>
          {["✓ Notarized DMG", "✓ Homebrew cask", "✓ Launch video", "◻︎ Tell the team"].map((l) => (
            <div key={l} style={{ opacity: l.startsWith("✓") ? 0.6 : 1 }}>{l}</div>
          ))}
        </div>
      </Window>
      <Chat x={150} y={110} w={880} h={940} messages={chatMessages} draft={draft} />
      <StashPanel open={5.7} close={7.8} searchIcon="search" searchTint={gray} query="" placeholder="Search clipboard"
        rows={numbered(rows)} selected={selected} detail={detail} hints={clipHints} />
      <StashPanel open={9.3} close={12.6} searchIcon="search" searchTint={gray} query={query} placeholder="Search clipboard"
        rows={numbered(rows)} selected={selected} detail={detail} hints={clipHints} />
      <StashPanel open={14.3} close={20.8} searchIcon={naming ? "pin" : "search"} searchTint={naming ? orange : gray}
        query={naming ? typing("Weekly sync", frame) : ""} placeholder={naming ? "Name this pin" : "Search clipboard"}
        rows={numbered(rows)} selected={selected} detail={detail}
        hints={naming ? [["⏎", "save name"], ["esc", "cancel"]] : clipHints} />
    </AbsoluteFill>
  );
};

// MARK: 1Password sign-in

const githubFields: { label: string; preview: string; icon: IconName; tint: string }[] = [
  { label: "username", preview: "sam@example.com", icon: "person", tint: teal },
  { label: "password", preview: "••••••••••", icon: "key", tint: orange },
  { label: "one-time password", preview: "One-time code", icon: "clock", tint: orange },
  { label: "website", preview: "github.com", icon: "link", tint: teal },
];

const OnePasswordDetail: React.FC<{
  title: string; vault: string; icon: IconName; fields: typeof githubFields; fieldSelected?: number; buttons: string[];
}> = ({ title, vault, icon, fields, fieldSelected, buttons }) => (
  <div style={{ display: "flex", flexDirection: "column", gap: 14, height: "100%" }}>
    <div style={{ display: "flex", gap: 14, alignItems: "center" }}>
      <SymbolTile icon={icon} tint={blue} size={44} />
      <div>
        <div style={{ fontSize: 17, fontWeight: 600 }}>{title}</div>
        <div style={{ fontSize: 12, opacity: 0.6 }}>{vault}</div>
      </div>
    </div>
    <div style={{ position: "relative", flex: 1 }}>
      {fieldSelected !== undefined && (
        <div style={{ position: "absolute", left: -6, right: -6, top: fieldSelected * 50, height: 48, borderRadius: 12, background: `${blue}3d` }} />
      )}
      {fields.map((fld, i) => (
        <div key={fld.label} style={{ position: "relative", height: 50, display: "flex", alignItems: "center", gap: 12 }}>
          <SymbolTile icon={fld.icon} tint={fld.tint} size={30} />
          <div style={{ flex: 1 }}>
            <div style={{ fontSize: 14, fontWeight: 500 }}>{fld.label}</div>
            <div style={{ fontSize: 12, opacity: 0.6 }}>{fld.preview}</div>
          </div>
          {fieldSelected !== undefined && Math.round(fieldSelected) === i && <Keycap k="⏎" />}
        </div>
      ))}
    </div>
    <div style={{ display: "flex", gap: 8 }}>
      {buttons.map((b, i) => (
        <span key={b} style={{ padding: "9px 16px", borderRadius: 999, background: i === 0 ? blue : "rgba(255,255,255,0.12)", fontSize: 14, fontWeight: 600 }}>{b}</span>
      ))}
    </div>
  </div>
);

export const SignIn: React.FC = () => {
  const frame = useCurrentFrame();
  if (!between(frame, 21.8, 28.8)) return null;
  const query = typing("github", frame);
  const stage = frame < f(25.0) ? "login" : frame < f(25.6) ? "filled" : frame < f(27.1) ? "code" : frame < f(27.6) ? "codeFilled" : "done";
  const input = (label: string, value: string, focused = false) => (
    <div style={{ marginTop: 22 }}>
      <div style={{ fontSize: 17, fontWeight: 600, marginBottom: 8 }}>{label}</div>
      <div style={{ height: 56, borderRadius: 12, border: `2px solid ${focused ? blue : "#d6d9e0"}`, background: "white", display: "flex", alignItems: "center", padding: "0 18px", fontSize: 22, fontFamily: mono, letterSpacing: 2 }}>
        {value}
      </div>
    </div>
  );
  return (
    <AbsoluteFill style={{ opacity: rise(frame, 22.0, 0.5) }}>
      <Window x={460} y={150} w={1000} h={820} title="github.com — Sign in" light>
        <div style={{ padding: "60px 220px", fontFamily: font }}>
          <div style={{ display: "flex", flexDirection: "column", alignItems: "center", gap: 10 }}>
            <SymbolTile icon={stage === "done" ? "lock" : "person"} tint={stage === "done" ? "#1f9d55" : "#24292f"} size={64} />
            <div style={{ fontSize: 30, fontWeight: 700 }}>{stage.startsWith("code") ? "Two-factor authentication" : stage === "done" ? "Signed in" : "Sign in"}</div>
          </div>
          {stage === "done" ? (
            <div style={{ marginTop: 70, textAlign: "center", fontSize: 56, fontWeight: 800, color: "#1f9d55", opacity: rise(frame, 27.6, 0.3) }}>Welcome back ✓</div>
          ) : stage.startsWith("code") ? (
            input("Authentication code", stage === "codeFilled" ? "482 913" : "", true)
          ) : (
            <>
              {input("Username or email", stage === "filled" ? "sam@example.com" : "")}
              {input("Password", stage === "filled" ? "••••••••••••" : "", true)}
            </>
          )}
          {stage !== "done" && (
            <div style={{ marginTop: 30, height: 56, borderRadius: 12, background: "#1f883d", color: "white", display: "flex", alignItems: "center", justifyContent: "center", fontSize: 20, fontWeight: 700 }}>
              {stage.startsWith("code") ? "Verify" : "Sign in"}
            </div>
          )}
        </div>
      </Window>
      <StashPanel
        open={22.7} close={24.8} searchIcon="key" searchTint={blue} query={query} placeholder="Search 1Password"
        rows={query.length >= 2
          ? [{ id: "gh", icon: "person", tint: blue, title: "GitHub", subtitle: "sam@example.com · Work" }, { id: "ghk", icon: "key", tint: blue, title: "GitHub — deploy key", subtitle: "Work" }]
          : [{ id: "aws", icon: "key", tint: blue, title: "AWS (prod)", subtitle: "Work" }, { id: "gh", icon: "person", tint: blue, title: "GitHub", subtitle: "sam@example.com · Work" }, { id: "wifi", icon: "key", tint: blue, title: "Office Wi-Fi", subtitle: "Office" }]}
        selected={query.length >= 2 ? 0 : 1}
        detail={<OnePasswordDetail title="GitHub" vault="Work" icon="person" fields={githubFields} buttons={["🔑 Password", "👤 Username", "⏱ Code"]} />}
        hints={[["⏎", "password"], ["⌘U", "username"], ["⌘O", "code"], ["⇥", "all fields"], ["⇧", "copy only"]]}
      />
      <Toast from={26.1} to={27.4} icon="⏱" title="One-time code ready" detail="GitHub · paste with ⌘V" />
    </AbsoluteFill>
  );
};

// MARK: Any field → .env

const awsFields: typeof githubFields = [
  { label: "Access key ID", preview: "AKIAIOSFODNN7EXAMPLE", icon: "text", tint: teal },
  { label: "Console password", preview: "••••••••", icon: "key", tint: orange },
  { label: "Secret access key", preview: "••••••••••••", icon: "key", tint: orange },
  { label: "Region", preview: "eu-west-2", icon: "text", tint: teal },
];

export const AnyField: React.FC = () => {
  const frame = useCurrentFrame();
  if (!between(frame, 28.2, 34.4)) return null;
  const inFields = frame >= f(30.4);
  const fieldSelected = interpolate(frame, [f(31.0), f(31.4)], [0, 2], clamp);
  const pasted = frame >= f(32.4);
  const lines = [
    ["# .env", "#6a7385"],
    ["AWS_REGION=eu-west-2", "#e8eaf0"],
    ["AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE", "#e8eaf0"],
    [`AWS_SECRET_ACCESS_KEY=${pasted ? "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY" : ""}`, "#e8eaf0"],
  ];
  return (
    <AbsoluteFill style={{ opacity: rise(frame, 28.4, 0.5) }}>
      <Window x={300} y={170} w={1320} h={720} title="api — .env">
        <div style={{ padding: "34px 40px", fontFamily: mono, fontSize: 26, lineHeight: 1.9 }}>
          {lines.map(([text, color], i) => (
            <div key={i} style={{ color, display: "flex" }}>
              <span style={{ width: 54, color: "#4b5263" }}>{i + 1}</span>
              <span style={{ background: i === 3 && pasted ? `rgba(47,125,255,${0.35 * (1 - rise(frame, 32.8, 0.8))})` : undefined }}>{text}</span>
              {i === 3 && Math.floor(frame / 15) % 2 === 0 && <span style={{ width: 3, height: 34, background: "white", marginTop: 8 }} />}
            </div>
          ))}
        </div>
      </Window>
      <StashPanel
        open={29.1} close={32.2} searchIcon="key" searchTint={blue} query={typing("aws", frame)} placeholder="Search 1Password"
        rows={[{ id: "aws", icon: "key", tint: blue, title: "AWS (prod)", subtitle: "Work" }, { id: "awsdev", icon: "key", tint: blue, title: "AWS (staging)", subtitle: "Work" }]}
        selected={0} dimList={inFields}
        detail={<OnePasswordDetail title="AWS (prod)" vault="Work" icon="key" fields={awsFields} fieldSelected={inFields ? fieldSelected : undefined} buttons={["🔑 Password"]} />}
        hints={inFields ? [["↑↓", "choose field"], ["⏎", "paste"], ["⇧⏎", "copy"], ["esc", "back to items"]]
          : [["⏎", "password"], ["⇥", "all fields"], ["⇧", "copy only"]]}
      />
    </AbsoluteFill>
  );
};

// MARK: Secure by default

export const Secure: React.FC = () => {
  const frame = useCurrentFrame();
  if (!between(frame, 33.8, 40.4)) return null;
  const points: [IconName, string, string][] = [
    ["lock", "Keys stay hidden", "API keys and passwords you copy show as dots. Pasting one asks for Touch ID."],
    ["link", "Kept off Universal Clipboard", "Secrets stay on this Mac, never your phone."],
    ["clock", "Cleared after 30 seconds", "Gone from the clipboard, even if you quit Stash."],
  ];
  return (
    <AbsoluteFill style={{ opacity: visible(frame, 34.0, 40.3, 0.5), alignItems: "center", justifyContent: "center", fontFamily: font, color: "white" }}>
      <div style={{ fontSize: 64, fontWeight: 700, letterSpacing: -1.5, marginBottom: 40, opacity: rise(frame, 34.2, 0.5) }}>Secure by default</div>
      <div style={{ display: "flex", gap: 28 }}>
        {points.map(([icon, title, detail], i) => {
          const r = rise(frame, 34.7 + i * 0.35, 0.5);
          return (
            <div key={title} style={{ ...glass, width: 430, padding: 32, borderRadius: 28, opacity: r, transform: `translateY(${(1 - r) * 30}px)` }}>
              <SymbolTile icon={icon} tint={blue} size={60} />
              <div style={{ fontSize: 28, fontWeight: 700, marginTop: 22 }}>{title}</div>
              <div style={{ fontSize: 19, opacity: 0.65, marginTop: 10, lineHeight: 1.45 }}>{detail}</div>
            </div>
          );
        })}
      </div>
    </AbsoluteFill>
  );
};

// MARK: Shortcut recap

export const Shortcuts: React.FC = () => {
  const frame = useCurrentFrame();
  if (!between(frame, 39.8, 45.4)) return null;
  const rows: [string[], string][] = [
    [["⌥", "⌘", "V"], "Clipboard history"],
    [["⌥", "⌘", "P"], "1Password"],
    [["⌥", "⇧", "⌘", "S"], "Pin what you just copied"],
  ];
  return (
    <AbsoluteFill style={{ opacity: visible(frame, 40.0, 45.3, 0.5), alignItems: "center", justifyContent: "center", fontFamily: font, color: "white" }}>
      <div style={{ display: "flex", flexDirection: "column", gap: 30 }}>
        {rows.map(([keys, label], i) => {
          const r = rise(frame, 40.3 + i * 0.4, 0.5);
          return (
            <div key={label} style={{ display: "flex", alignItems: "center", gap: 40, opacity: r, transform: `translateX(${(1 - r) * -40}px)` }}>
              <div style={{ display: "flex", gap: 12, width: 420, justifyContent: "flex-end" }}>
                {keys.map((k) => (
                  <span key={k} style={{ minWidth: 84, height: 84, padding: "0 20px", borderRadius: 18, display: "flex", alignItems: "center", justifyContent: "center", fontSize: 40, fontWeight: 600, background: "linear-gradient(#3a3f4c, #262a34)", boxShadow: "inset 0 1px 0 rgba(255,255,255,0.18), 0 4px 0 #0b0d12" }}>
                    {k}
                  </span>
                ))}
              </div>
              <div style={{ fontSize: 44, fontWeight: 600 }}>{label}</div>
            </div>
          );
        })}
        <div style={{ textAlign: "center", fontSize: 24, opacity: 0.55 * rise(frame, 41.8, 0.5), marginTop: 10 }}>Every shortcut is customizable.</div>
      </div>
    </AbsoluteFill>
  );
};

// MARK: Outro

export const Outro: React.FC = () => {
  const frame = useCurrentFrame();
  if (frame < f(44.8)) return null;
  const bg = rise(frame, 45, 0.5);
  const icon = rise(frame, 45.2, 0.6);
  const text = rise(frame, 45.6, 0.5);
  const url = rise(frame, 46.0, 0.5);
  const t = (frame - f(45.5)) / 30;
  return (
    <AbsoluteFill style={{ opacity: bg, background: "radial-gradient(900px 500px at 50% 0%, #1a2233, #050608 70%)", alignItems: "center", justifyContent: "center", fontFamily: font, color: "white" }}>
      {t > 0 &&
        Array.from({ length: 260 }, (_, i) => {
          const angle = random(`a${i}`) * Math.PI * 2;
          const speed = 260 + random(`s${i}`) * 520;
          // Burst out fast, then drift down slowly like paper.
          const out = 1 - Math.exp(-t * 2.2);
          const x = Math.cos(angle) * speed * out * 1.3 + Math.sin(t * 2 + i) * 14;
          const y = Math.sin(angle) * speed * out * 0.7 + 70 * t * t;
          const colors = [blue, "#8dbbff", "#ffffff", "#5f9bff", "#d2e4ff"];
          return (
            <div
              key={i}
              style={{
                position: "absolute", left: "50%", top: "44%", width: 12, height: 6, borderRadius: 2,
                background: colors[i % colors.length], opacity: Math.max(0, Math.min(1, 1.6 - t / 4)),
                transform: `translate(${x}px, ${y}px) rotate(${random(`r${i}`) * 720 * t}deg)`,
              }}
            />
          );
        })}
      {/* Positioned above the confetti. */}
      <div style={{ position: "relative", zIndex: 1, display: "flex", flexDirection: "column", alignItems: "center" }}>
        <Img src={staticFile("icon.png")} style={{ width: 170, height: 170, opacity: icon, transform: `scale(${0.85 + 0.15 * icon})` }} />
        <div style={{ fontSize: 76, fontWeight: 700, letterSpacing: -2, marginTop: 10, opacity: text }}>Stash</div>
        <div style={{ fontSize: 28, opacity: 0.6 * text }}>Free for macOS 26 · Apple silicon & Intel</div>
        <div style={{ marginTop: 34, opacity: url, padding: "14px 26px", borderRadius: 999, background: "rgba(20,24,34,0.92)", border: "1px solid rgba(255,255,255,0.15)", fontSize: 24 }}>
          github.com/xav-db/stash
        </div>
        <div style={{ marginTop: 18, opacity: 0.5 * url, fontFamily: mono, fontSize: 20 }}>brew install --cask xav-db/tap/stash</div>
      </div>
    </AbsoluteFill>
  );
};

