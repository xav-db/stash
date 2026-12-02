import React from "react";
import { AbsoluteFill, Img, interpolate, random, staticFile, useCurrentFrame } from "remotion";
import { between, f, rise, typed, visible } from "./anim";
import { Chat, Message, usePush } from "./chat";
import { ClipDetail, Keycap, Row, StashPanel, SymbolTile } from "./pickers";
import { blue, font, mono, Toast, Window } from "./ui";

const orange = "#ff9f0a";
const teal = "#2ac3b0";
const gray = "#9aa3b5";
const clipHints: [string, string][] = [
  ["⏎", "paste"], ["⇧⏎", "copy"], ["⌘P", "pin"], ["⌘R", "name"], ["⌥⌘↑↓", "reorder"], ["⌘⌫", "delete"],
];

// MARK: Shared story content

const standup: Row = { id: "standup", icon: "pin", tint: orange, title: "Standup", subtitle: "meet.example.com/standup-sam" };
const history = {
  burrito: { id: "burrito", icon: "text", tint: gray, title: "how long does a burrito stay warm", subtitle: "2 min ago" },
  stairs: { id: "stairs", icon: "text", tint: gray, title: "Stairwell B → kitchen: 38 steps, no cameras", subtitle: "6 min ago" },
  manual: { id: "manual", icon: "link", tint: blue, title: "KX-4471 smart lock — admin manual.pdf", subtitle: "docs.example.com/kx-4471" },
  shelf: { id: "shelf", icon: "text", tint: gray, title: "Kitchen 3F → Fridge B → shelf 2", subtitle: "21 min ago" },
  gary: { id: "gary", icon: "text", tint: gray, title: "Gary · Lunch 12:04–12:30, every day", subtitle: "34 min ago" },
  weird: { id: "weird", icon: "text", tint: gray, title: "weird 🙂", subtitle: "yesterday" },
} satisfies Record<string, Row>;

const mondayMessages: Message[] = [
  { from: "Facilities", text: "Reminder: label your food 🙏 Fridge B is cleared Fridays.", at: 0 },
  { from: "Priya", text: "standup in 2 — anyone got the link?", at: 4.5 },
  { from: "Sam", text: "meet.example.com/standup-sam", at: 8.3, me: true },
  { from: "Sam", text: "my lunch vanished. again.", at: 11.0, me: true },
  { from: "Gary", text: "weird 🙂", at: 12.0, copiedAt: 13.0 },
];

// MARK: Scenes

export const Monday: React.FC = () => {
  const frame = useCurrentFrame();
  // Hooks first: an early return before a hook changes the hook count between frames.
  const push = usePush(3, 14, 0.035);
  if (!between(frame, 3, 14.2)) return null;
  return (
    <AbsoluteFill style={{ opacity: rise(frame, 3, 0.6), transform: `scale(${push})` }}>
      <Window x={1060} y={150} w={700} h={520} title="Notes — Lunch log">
        <div style={{ padding: 30, fontSize: 20, lineHeight: 1.9 }}>
          <div style={{ fontSize: 28, fontWeight: 700, marginBottom: 8 }}>Lunch log</div>
          <div>Mon — burrito. <b>gone.</b></div>
          <div>Tue — leftover curry. <b>gone.</b></div>
          <div>Wed — pasta, labelled. <b>gone.</b></div>
          <div style={{ opacity: 0.5 }}>Thu — ?</div>
        </div>
      </Window>
      <Chat
        x={150} y={110} w={860} h={930} messages={mondayMessages}
        draft={{ text: "my lunch vanished. again.", from: 9.4, sent: 11.0 }}
      />
      <StashPanel
        open={6.1} close={7.6} searchIcon="search" searchTint={gray} query="" placeholder="Search clipboard"
        rows={[
          { ...standup, accessory: "⌘1" },
          { id: "pr", icon: "text", tint: gray, title: "PR #482 — lgtm, ship it", subtitle: "9 min ago", accessory: "⌘2" },
          { id: "milk", icon: "text", tint: gray, title: "oat milk, eggs, coffee", subtitle: "1 hr ago", accessory: "⌘3" },
          { id: "q3", icon: "link", tint: blue, title: "docs.example.com/q3-plan", subtitle: "yesterday", accessory: "⌘4" },
        ]}
        selected={0}
        detail={<ClipDetail badge="Pinned" tint={orange} label="Standup" text="https://meet.example.com/standup-sam" meta="36 characters · 1 line" />}
        hints={clipHints}
      />
    </AbsoluteFill>
  );
};

export const Investigation: React.FC = () => {
  const frame = useCurrentFrame();
  const push = usePush(15.5, 29, 0.03);
  if (!between(frame, 15.3, 29.2)) return null;

  // Rows accumulate bottom-up (newest copies land on top), then search, pin, name.
  const query = frame >= f(20.5) && frame < f(22.4) ? typed("gary", frame, 20.5, 6) : "";
  const pinnedPlan = frame >= f(23.0);
  const pinnedWeird = frame >= f(25.8);
  const naming = frame >= f(23.8) && frame < f(25.2) ? "plan" : frame >= f(26.4) && frame < f(27.8) ? "weird" : null;
  const planLabel = frame >= f(25.2) ? "THE PLAN" : null;
  const weirdLabel = frame >= f(27.8) ? "for later" : null;

  const pins: Row[] = [standup];
  if (pinnedPlan) pins.push({ ...history.gary, icon: "pin", tint: orange, title: planLabel ?? history.gary.title, subtitle: planLabel ? history.gary.title : "just now" });
  if (pinnedWeird) pins.push({ ...history.weird, icon: "pin", tint: orange, title: weirdLabel ?? history.weird.title, subtitle: weirdLabel ? "weird 🙂" : "just now" });

  const staggered: Row[] = [
    { ...history.burrito, enter: 18.7 }, { ...history.stairs, enter: 18.2 }, { ...history.manual, enter: 17.7 },
    { ...history.shelf, enter: 17.2 }, { ...history.gary, enter: 16.7 }, { ...history.weird, enter: 16.2 },
  ].filter((r) => !(pinnedPlan && r.id === "gary") && !(pinnedWeird && r.id === "weird"));

  const rows = query ? [history.gary].filter(() => "gary".startsWith(query)) : [...pins, ...staggered];

  // Selection: newest item, then the search hit, then the new pins.
  const selected = query
    ? 0
    : interpolate(frame, [f(22.4), f(22.7), f(23.0), f(23.2), f(25.4), f(25.7), f(25.8), f(26.0)], [5, 5, 5, 1, 1, 6, 6, 2], {
        extrapolateLeft: "clamp", extrapolateRight: "clamp",
      }) * Number(frame >= f(22.4)) + Number(frame < f(22.4)) * 1;

  const draftLabel = naming === "plan" ? typed("THE PLAN", frame, 23.95, 9) : naming === "weird" ? typed("for later", frame, 26.55, 9) : "";
  const focus = query || naming === "plan" || selected < 1.5 && frame >= f(23) && frame < f(25.5) ? "gary" : frame >= f(25.5) ? "weird" : "burrito";
  const detail =
    focus === "gary" ? (
      <ClipDetail badge={pinnedPlan ? "Pinned" : "Text"} tint={pinnedPlan ? orange : gray} label={planLabel ?? undefined}
        text={"Gary — Lunch\nEvery weekday 12:04 – 12:30\nKitchen 3F · usually Fridge B"} meta="58 characters · 3 lines" />
    ) : focus === "weird" ? (
      <ClipDetail badge={pinnedWeird ? "Pinned" : "Text"} tint={pinnedWeird ? orange : gray} label={weirdLabel ?? undefined}
        text="weird 🙂" meta="copied from Gary · yesterday" />
    ) : (
      <ClipDetail badge="Text" tint={gray} text="how long does a burrito stay warm" meta="33 characters · 1 line" />
    );

  return (
    <AbsoluteFill style={{ opacity: rise(frame, 15.5, 0.4), transform: `scale(${push})` }}>
      <Window x={170} y={130} w={760} h={640} title="Calendar — Gary (shared)">
        <div style={{ padding: 28, fontSize: 19, lineHeight: 2.1 }}>
          {["09:30  Standup", "11:00  1:1 with Priya", "12:04  Lunch ← every day", "14:00  Planning"].map((l) => (
            <div key={l} style={{ fontFamily: mono, opacity: l.includes("Lunch") ? 1 : 0.55, color: l.includes("Lunch") ? orange : undefined }}>{l}</div>
          ))}
        </div>
      </Window>
      <Window x={990} y={330} w={780} h={600} title="Floor 3 — kitchen.png">
        <svg viewBox="0 0 780 556" width="780" height="556">
          <rect width="780" height="556" fill="#14171e" />
          <g stroke="#4a5266" strokeWidth="3" fill="none">
            <rect x="60" y="60" width="660" height="430" />
            <path d="M60 280h260M420 60v180M420 340v150" />
          </g>
          <rect x="540" y="90" width="120" height="70" fill={`${blue}55`} stroke={blue} strokeWidth="3" />
          <text x="600" y="132" fill="white" fontSize="20" textAnchor="middle" fontFamily="-apple-system">FRIDGE B</text>
          <path d="M90 470 C 250 420, 380 380, 560 170" stroke={orange} strokeWidth="5" fill="none" strokeDasharray="14 10" />
          <text x="100" y="455" fill={orange} fontSize="18" fontFamily="-apple-system">stairwell B</text>
        </svg>
      </Window>
      <StashPanel
        open={16.0} close={28.5} searchIcon={naming ? "pin" : "search"} searchTint={naming ? orange : gray}
        query={naming ? draftLabel : query} placeholder={naming ? "Name this pin" : "Search clipboard"}
        rows={rows.map((r, i) => ({ ...r, accessory: i < 9 ? `⌘${i + 1}` : undefined }))}
        selected={selected} detail={detail}
        hints={naming ? [["⏎", "save name"], ["esc", "cancel"]] : clipHints}
      />
    </AbsoluteFill>
  );
};

const fridgeFields = [
  { label: "Combination", preview: "••••••••", icon: "key" as const, tint: orange },
  { label: "Admin PIN", preview: "••••", icon: "key" as const, tint: orange },
  { label: "One-time code", preview: "One-time code", icon: "clock" as const, tint: orange },
  { label: "website", preview: "lock.example.com", icon: "link" as const, tint: teal },
];

export const OnePassword: React.FC = () => {
  const frame = useCurrentFrame();
  const push = usePush(30.5, 44, 0.03);
  if (!between(frame, 30.3, 44.2)) return null;
  const query = frame >= f(32.3) ? typed("fridge", frame, 32.3, 9) : "";
  const filtered = query.length >= 2;
  const rows: Row[] = filtered
    ? [
        { id: "fridge", icon: "fridge", tint: blue, title: "Kitchen Fridge B", subtitle: "facilities@office · Office" },
        { id: "warranty", icon: "note", tint: blue, title: "Fridge B — warranty", subtitle: "Office" },
      ]
    : [
        { id: "gh", icon: "person", tint: blue, title: "GitHub", subtitle: "sam · Work" },
        { id: "aws", icon: "key", tint: blue, title: "AWS (prod)", subtitle: "root · Work" },
        { id: "fridge", icon: "fridge", tint: blue, title: "Kitchen Fridge B", subtitle: "facilities@office · Office" },
        { id: "wifi", icon: "key", tint: blue, title: "Office Wi-Fi", subtitle: "Office" },
      ];
  const inFields = frame >= f(34.0);
  const stage = frame < f(35.2) ? "combo" : frame < f(36.0) ? "comboFilled" : frame < f(37.6) ? "code" : frame < f(38.3) ? "codeFilled" : "open";

  return (
    <AbsoluteFill style={{ opacity: rise(frame, 30.5, 0.4), transform: `scale(${push})` }}>
      <Window x={210} y={170} w={1000} h={760} title="lock.example.com — Fridge B" light>
        <div style={{ padding: "70px 110px", fontFamily: font }}>
          <div style={{ display: "flex", gap: 16, alignItems: "center" }}>
            <SymbolTile icon={stage === "open" ? "fridge" : "lock"} tint={stage === "open" ? "#1f9d55" : blue} size={64} />
            <div>
              <div style={{ fontSize: 34, fontWeight: 700 }}>KX-4471 Smart Lock</div>
              <div style={{ fontSize: 18, color: "#667" }}>Kitchen 3F · Fridge B</div>
            </div>
          </div>
          {stage === "open" ? (
            <div style={{ marginTop: 60, fontSize: 56, fontWeight: 800, color: "#1f9d55", opacity: rise(frame, 38.3, 0.3) }}>Unlocked ✓</div>
          ) : (
            <div style={{ marginTop: 50 }}>
              <div style={{ fontSize: 18, fontWeight: 600, marginBottom: 10 }}>{stage.startsWith("combo") ? "Combination" : "One-time code"}</div>
              <div style={{ height: 64, borderRadius: 14, border: `2px solid ${blue}`, background: "white", display: "flex", alignItems: "center", padding: "0 20px", fontSize: 30, letterSpacing: 4, fontFamily: mono }}>
                {stage === "comboFilled" ? "••••••••" : stage === "codeFilled" ? "482 913" : ""}
              </div>
              <div style={{ marginTop: 26, display: "inline-block", padding: "16px 34px", borderRadius: 14, background: blue, color: "white", fontSize: 20, fontWeight: 700, transform: `scale(${stage === "comboFilled" ? 0.96 : 1})` }}>
                {stage.startsWith("combo") ? "Unlock" : "Verify"}
              </div>
            </div>
          )}
        </div>
      </Window>
      {frame >= f(41) && (
        <div style={{ opacity: rise(frame, 41, 0.4) }}>
          <Chat x={1240} y={420} w={600} h={520} messages={[{ from: "Gary", text: "brb lunch 🍔", at: 41.5 }]} />
        </div>
      )}
      <StashPanel
        open={31.6} close={35.0} searchIcon="key" searchTint={blue} query={query} placeholder="Search 1Password"
        rows={rows} selected={filtered ? 0 : 2} dimList={inFields}
        detail={
          <div style={{ display: "flex", flexDirection: "column", gap: 14, height: "100%" }}>
            <div style={{ display: "flex", gap: 14, alignItems: "center" }}>
              <SymbolTile icon="fridge" tint={blue} size={44} />
              <div>
                <div style={{ fontSize: 17, fontWeight: 600 }}>Kitchen Fridge B</div>
                <div style={{ fontSize: 12, opacity: 0.6 }}>Office</div>
              </div>
            </div>
            <div style={{ position: "relative", flex: 1 }}>
              {inFields && <div style={{ position: "absolute", left: -6, right: -6, top: 0, height: 48, borderRadius: 12, background: `${blue}3d` }} />}
              {fridgeFields.map((fld, i) => (
                <div key={fld.label} style={{ position: "relative", height: 50, display: "flex", alignItems: "center", gap: 12 }}>
                  <SymbolTile icon={fld.icon} tint={fld.tint} size={30} />
                  <div style={{ flex: 1 }}>
                    <div style={{ fontSize: 14, fontWeight: 500 }}>{fld.label}</div>
                    <div style={{ fontSize: 12, opacity: 0.6 }}>{fld.preview}</div>
                  </div>
                  {inFields && i === 0 && <Keycap k="⏎" />}
                </div>
              ))}
            </div>
            <div style={{ display: "flex", gap: 8 }}>
              <span style={{ padding: "9px 16px", borderRadius: 999, background: blue, fontSize: 14, fontWeight: 600 }}>🔑 Password</span>
              <span style={{ padding: "9px 16px", borderRadius: 999, background: "rgba(255,255,255,0.12)", fontSize: 14, fontWeight: 600 }}>⏱ Code</span>
            </div>
          </div>
        }
        hints={inFields ? [["↑↓", "choose field"], ["⏎", "paste"], ["⇧⏎", "copy"], ["esc", "back to items"]]
          : [["⏎", "password"], ["⌘O", "code"], ["⇥", "all fields"], ["⇧", "copy only"], ["⌘R", "refresh"]]}
      />
      <Toast from={36.3} to={38.6} icon="⏱" title="One-time code ready" detail="Kitchen Fridge B · paste with ⌘V" />
      <Toast from={38.8} to={42.6} icon="🔒" title="Kept secret" detail="Not in history · clears in 30 s · this Mac only" />
    </AbsoluteFill>
  );
};

export const Fridge: React.FC = () => {
  const frame = useCurrentFrame();
  if (!between(frame, 44.9, 49.2)) return null;
  const taken = interpolate(rise(frame, 46.4, 1.0), [0, 1], [0, 1300]);
  const zoom = interpolate(frame, [f(45), f(49)], [1.0, 1.1]);
  const flicker = 0.92 + 0.08 * Math.sin(frame * 1.7) * Math.sin(frame * 0.37);
  const label = { fontFamily: font, fontWeight: 800 } as const;
  return (
    <AbsoluteFill style={{ background: "#07090d", opacity: visible(frame, 45, 49.2, 0.3), alignItems: "center", justifyContent: "center" }}>
      <svg viewBox="0 0 1600 1000" width="1920" height="1200" style={{ transform: `scale(${zoom})` }}>
        <defs>
          <radialGradient id="glow" cx="0.5" cy="0.05" r="0.9">
            <stop offset="0" stopColor="#eaf2ff" stopOpacity={0.55 * flicker} />
            <stop offset="0.6" stopColor="#7f9ccc" stopOpacity="0.18" />
            <stop offset="1" stopColor="#0b0f18" stopOpacity="0" />
          </radialGradient>
          <linearGradient id="shelf" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0" stopColor="#d9e6ff" stopOpacity="0.55" />
            <stop offset="1" stopColor="#9fb3d6" stopOpacity="0.15" />
          </linearGradient>
          <linearGradient id="foil" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0" stopColor="#f2f4f8" />
            <stop offset="0.5" stopColor="#b9bfca" />
            <stop offset="1" stopColor="#e3e7ee" />
          </linearGradient>
        </defs>
        {/* Fridge interior */}
        <rect x="200" y="60" width="1200" height="900" rx="40" fill="#121722" stroke="#2a3346" strokeWidth="6" />
        <rect x="200" y="60" width="1200" height="900" rx="40" fill="url(#glow)" />
        {[380, 640].map((y) => (
          <g key={y}>
            <rect x="230" y={y} width="1140" height="18" rx="6" fill="url(#shelf)" />
            <rect x="230" y={y + 18} width="1140" height="40" fill="#000" opacity="0.25" />
          </g>
        ))}
        {/* Top shelf: milk and a jar */}
        <g transform="translate(330 170)">
          <path d="M0 210V60l40-60h80l40 60v150z" fill="#eef3fb" />
          <rect x="18" y="100" width="124" height="60" rx="6" fill={blue} />
          <text x="80" y="140" textAnchor="middle" fontSize="30" fill="white" style={label}>MILK</text>
        </g>
        <g transform="translate(560 250)">
          <rect width="150" height="130" rx="24" fill="#c4502e" opacity="0.85" />
          <rect x="-6" y="-26" width="162" height="34" rx="10" fill="#8f949e" />
        </g>
        {/* Shelf 2: Sam's labelled lunchbox, and Gary's burrito leaving */}
        <g transform="translate(300 450)">
          <rect width="380" height="190" rx="28" fill={blue} />
          <rect width="380" height="58" rx="28" fill="#6aa3ff" />
          <g transform="rotate(-3 190 122)">
            <rect x="65" y="88" width="250" height="66" rx="6" fill="#f3e7c4" />
            <text x="190" y="134" textAnchor="middle" fontSize="32" fill="#1b1b1b" style={label}>SAM — MINE</text>
          </g>
        </g>
        <g transform={`translate(${820 + taken} 470) rotate(${taken / 60} 200 80)`}>
          <rect width="420" height="160" rx="80" fill="url(#foil)" />
          {[40, 80, 120].map((y) => (
            <path key={y} d={`M50 ${y} Q 210 ${y - 14} 370 ${y}`} stroke="#ffffff" strokeOpacity="0.6" strokeWidth="5" fill="none" />
          ))}
          <g transform="rotate(4 210 80)">
            <rect x="120" y="50" width="180" height="60" rx="6" fill="#f3e7c4" />
            <text x="210" y="92" textAnchor="middle" fontSize="32" fill="#1b1b1b" style={label}>GARY</text>
          </g>
        </g>
        {/* Bottom drawer */}
        <rect x="260" y="720" width="1080" height="200" rx="26" fill="#1a2130" stroke="#2d374c" strokeWidth="4" />
      </svg>
      <AbsoluteFill style={{ background: "radial-gradient(ellipse at center, transparent 55%, rgba(0,0,0,0.75) 100%)" }} />
      <div style={{ position: "absolute", bottom: 54, width: "100%", textAlign: "center", fontFamily: mono, color: "#c3cbe0", fontSize: 26, letterSpacing: 6, textShadow: "0 2px 12px black" }}>
        FRIDGE B · SHELF 2 · 12:04:17
      </div>
    </AbsoluteFill>
  );
};

export const Payoff: React.FC = () => {
  const frame = useCurrentFrame();
  if (!between(frame, 48.9, 55.2)) return null;
  const selected = interpolate(frame, [f(51.3), f(51.7)], [0, 2], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  const line = visible(frame, 53.4, 55.2, 0.4);
  return (
    <AbsoluteFill style={{ opacity: rise(frame, 49, 0.4) }}>
      <Chat
        x={480} y={110} w={960} h={960}
        messages={[
          { from: "Gary", text: "brb lunch 🍔", at: 0 },
          { from: "Gary", text: "who ate my burrito??", at: 49.3 },
          { from: "Sam", text: "weird 🙂", at: 52.3, me: true },
          { from: "Gary", text: "😐", at: 53.0 },
        ]}
        draft={{ text: "weird 🙂", from: 52.05, paste: true, sent: 52.3 }}
      />
      <StashPanel
        open={50.6} close={52.0} searchIcon="search" searchTint={gray} query="" placeholder="Search clipboard"
        rows={[
          { ...standup, accessory: "⌘1" },
          { ...history.gary, icon: "pin", tint: orange, title: "THE PLAN", subtitle: history.gary.title, accessory: "⌘2" },
          { ...history.weird, icon: "pin", tint: orange, title: "for later", subtitle: "weird 🙂", accessory: "⌘3" },
          { ...history.burrito, accessory: "⌘4" },
        ]}
        selected={selected}
        detail={<ClipDetail badge="Pinned" tint={orange} label={selected > 1.5 ? "for later" : selected > 0.5 ? "THE PLAN" : "Standup"} text={selected > 1.5 ? "weird 🙂" : selected > 0.5 ? history.gary.title : "https://meet.example.com/standup-sam"} meta="pinned · kept until you remove it" />}
        hints={clipHints}
      />
      <AbsoluteFill style={{ background: `rgba(0,0,0,${0.55 * line})`, alignItems: "center", justifyContent: "center", opacity: line }}>
        <div style={{ fontFamily: font, color: "white", fontSize: 64, fontWeight: 700, letterSpacing: -1.5, textAlign: "center" }}>
          Your clipboard, remembered.
        </div>
      </AbsoluteFill>
    </AbsoluteFill>
  );
};

export const Outro: React.FC = () => {
  const frame = useCurrentFrame();
  if (frame < f(54.8)) return null;
  const bg = rise(frame, 55, 0.5);
  const icon = rise(frame, 55.2, 0.6);
  const text = rise(frame, 55.6, 0.5);
  const url = rise(frame, 56.0, 0.5);
  const t = (frame - f(55.5)) / 30;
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
        <div style={{ fontSize: 28, opacity: 0.6 * text }}>For your clipboard.</div>
        <div style={{ marginTop: 34, opacity: url, padding: "14px 26px", borderRadius: 999, background: "rgba(20,24,34,0.92)", border: "1px solid rgba(255,255,255,0.15)", fontSize: 24 }}>
          github.com/xav-db/stash
        </div>
        <div style={{ marginTop: 18, opacity: 0.5 * url, fontFamily: mono, fontSize: 20 }}>brew install --cask xav-db/tap/stash</div>
      </div>
    </AbsoluteFill>
  );
};

