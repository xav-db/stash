// Synthesizes public/soundtrack.wav from src/timeline.json, so every key click and stinger
// lands exactly on its on-screen moment. Deterministic: same timeline, same audio.
import { readFileSync, writeFileSync } from "node:fs";

const timeline = JSON.parse(readFileSync(new URL("../src/timeline.json", import.meta.url)));
const RATE = 48000;
const seconds = timeline.durationSeconds;
const n = Math.ceil(seconds * RATE);
const L = new Float32Array(n);
const R = new Float32Array(n);

// Deterministic noise.
let seed = 1234567;
const noise = () => ((seed = (seed * 1103515245 + 12345) >>> 0) / 0xffffffff) * 2 - 1;
const at = (t) => Math.floor(t * RATE);
const smooth = (x) => x * x * (3 - 2 * x);
const add = (i, l, r = l) => {
  if (i >= 0 && i < n) { L[i] += l; R[i] += r; }
};

/** Piecewise-linear envelope over [[t, value], ...]. */
const envelope = (points) => (t) => {
  if (t <= points[0][0]) return points[0][1];
  for (let k = 1; k < points.length; k++) {
    const [t1, v1] = points[k];
    const [t0, v0] = points[k - 1];
    if (t <= t1) return v0 + (v1 - v0) * smooth((t - t0) / (t1 - t0));
  }
  return points[points.length - 1][1];
};

// 1. Drone: low A with a fifth, slowly swelling; a dissonant minor second creeps in near 12:04.
const droneLevel = envelope([[0, 0], [3, 0.05], [14, 0.07], [15.5, 0.08], [29, 0.1], [36, 0.13], [43.8, 0.17], [44, 0], [45, 0.06], [49, 0.05], [54.6, 0.04], [55, 0]]);
const dissonance = envelope([[0, 0], [33, 0], [43.8, 0.6], [44, 0], [62, 0]]);
for (let i = 0; i < n; i++) {
  const t = i / RATE;
  const level = droneLevel(t);
  if (level === 0) continue;
  const wobble = 1 + 0.003 * Math.sin(2 * Math.PI * 0.13 * t);
  let s = 0;
  for (const [freq, amp] of [[55, 1], [82.41, 0.55], [110, 0.35], [164.8, 0.12]]) {
    s += amp * Math.sin(2 * Math.PI * freq * wobble * t) + 0.25 * amp * Math.sin(4 * Math.PI * freq * t + 0.3);
  }
  s += dissonance(t) * 0.5 * Math.sin(2 * Math.PI * 116.54 * t);
  add(i, s * level * 0.55, s * level * 0.5);
}

// 2. Heartbeat pulse: from the investigation to the twist, speeding up.
const thump = (t0, gain) => {
  const len = at(0.18);
  for (let j = 0; j < len; j++) {
    const t = j / RATE;
    const freq = 70 - 30 * (t / 0.18);
    const s = Math.sin(2 * Math.PI * freq * t) * Math.exp(-t * 22) * gain;
    add(at(t0) + j, s);
  }
};
for (let t = 15.5, interval = 0.9; t < 43.9; t += interval) {
  thump(t, 0.32);
  thump(t + 0.22, 0.2);
  interval = t < 29 ? 0.9 : Math.max(0.42, 0.9 - (t - 29) * 0.035);
}

// 3. Clock ticks on Wednesday, accelerating into 12:04.
for (let t = 30.5, interval = 1; t < 43.9; t += interval) {
  const len = at(0.02);
  for (let j = 0; j < len; j++) add(at(t) + j, noise() * Math.exp(-j / (RATE * 0.003)) * 0.12, noise() * Math.exp(-j / (RATE * 0.003)) * 0.09);
  interval = Math.max(0.25, 1 - (t - 30.5) * 0.06);
}

// 4. Key clicks.
const click = (t0, gain = 0.22) => {
  const len = at(0.03);
  let lp = 0;
  for (let j = 0; j < len; j++) {
    lp += 0.5 * (noise() - lp);
    const s = (noise() - lp) * Math.exp(-j / (RATE * 0.004)) * gain;
    add(at(t0) + j, s, s * 0.9);
  }
};
for (const k of timeline.keys) {
  if (k.typing) k.keys.forEach((_, i) => click(k.at + i * 0.1, 0.16));
  else click(k.at, 0.24);
}
// Chat typing on Monday.
for (let t = 9.4; t < 10.9; t += 0.06) click(t, 0.08);

// 5. Stingers.
const boom = (t0, gain) => {
  const len = at(1.6);
  for (let j = 0; j < len; j++) {
    const t = j / RATE;
    const s = (Math.sin(2 * Math.PI * (48 - 18 * t) * t) * 0.9 + noise() * 0.15 * Math.exp(-t * 8)) * Math.exp(-t * 2.6) * gain;
    add(at(t0) + j, s);
  }
};
const chime = (t0, freqs, gain, decay = 2.5, spread = 0.03) => {
  freqs.forEach((freq, k) => {
    const start = at(t0 + k * spread);
    const len = at(2.5);
    for (let j = 0; j < len; j++) {
      const t = j / RATE;
      const s = Math.sin(2 * Math.PI * freq * t) * Math.exp(-t * decay) * Math.min(1, t * 200) * gain;
      add(start + j, s * (k % 2 ? 0.8 : 1), s * (k % 2 ? 1 : 0.8));
    }
  });
};
for (const s of timeline.stingers) {
  if (s.kind === "card") boom(s.at, 0.5);
  if (s.kind === "unlock") chime(s.at, [880, 1318.5, 1760], 0.12, 3);
  if (s.kind === "twist") boom(s.at, 0.8);
  if (s.kind === "punch") chime(s.at, [659.3, 987.8], 0.14, 5, 0.08);
  if (s.kind === "outro") {
    // Warm A major pad with a sparkle arpeggio.
    const pad = envelope([[s.at, 0], [s.at + 1.5, 0.09], [seconds - 2, 0.08], [seconds, 0]]);
    for (let i = at(s.at); i < n; i++) {
      const t = i / RATE;
      const v = pad(t);
      const p = [220, 277.18, 329.63, 440, 554.37].reduce((acc, fr, k) => acc + Math.sin(2 * Math.PI * fr * t + k) / (k + 1.5), 0);
      add(i, p * v, p * v * 0.95);
    }
    [880, 1108.7, 1318.5, 1760, 2217.5].forEach((fr, k) => chime(s.at + 0.3 + k * 0.12, [fr], 0.05, 3.5));
  }
}

// Normalize with headroom and write 16-bit stereo PCM.
let peak = 0;
for (let i = 0; i < n; i++) peak = Math.max(peak, Math.abs(L[i]), Math.abs(R[i]));
const scale = peak > 0 ? 0.89 / peak : 1;
const data = Buffer.alloc(n * 4);
for (let i = 0; i < n; i++) {
  data.writeInt16LE(Math.round(Math.tanh(L[i] * scale) * 32767), i * 4);
  data.writeInt16LE(Math.round(Math.tanh(R[i] * scale) * 32767), i * 4 + 2);
}
const header = Buffer.alloc(44);
header.write("RIFF", 0);
header.writeUInt32LE(36 + data.length, 4);
header.write("WAVEfmt ", 8);
header.writeUInt32LE(16, 16);
header.writeUInt16LE(1, 20);
header.writeUInt16LE(2, 22);
header.writeUInt32LE(RATE, 24);
header.writeUInt32LE(RATE * 4, 28);
header.writeUInt16LE(4, 32);
header.writeUInt16LE(16, 34);
header.write("data", 36);
header.writeUInt32LE(data.length, 40);
writeFileSync(new URL("../public/soundtrack.wav", import.meta.url), Buffer.concat([header, data]));
console.log(`soundtrack.wav: ${seconds}s, peak normalized from ${peak.toFixed(2)}`);
