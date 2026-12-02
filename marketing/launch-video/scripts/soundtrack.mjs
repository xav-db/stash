// Synthesizes public/soundtrack.wav from src/timeline.json: a light, warm bed (soft chord
// progression + pluck pulse) with key clicks, whooshes, pops and chimes on the timeline's
// moments. Deterministic: same timeline, same audio.
import { readFileSync, writeFileSync } from "node:fs";

const timeline = JSON.parse(readFileSync(new URL("../src/timeline.json", import.meta.url)));
const RATE = 48000;
const seconds = timeline.durationSeconds;
const n = Math.ceil(seconds * RATE);
const L = new Float32Array(n);
const R = new Float32Array(n);

let seed = 1234567;
const noise = () => ((seed = (seed * 1103515245 + 12345) >>> 0) / 0xffffffff) * 2 - 1;
const at = (t) => Math.floor(t * RATE);
const smooth = (x) => x * x * (3 - 2 * x);
const add = (i, l, r = l) => {
  if (i >= 0 && i < n) { L[i] += l; R[i] += r; }
};
const envelope = (points) => (t) => {
  if (t <= points[0][0]) return points[0][1];
  for (let k = 1; k < points.length; k++) {
    const [t1, v1] = points[k];
    const [t0, v0] = points[k - 1];
    if (t <= t1) return v0 + (v1 - v0) * smooth((t - t0) / (t1 - t0));
  }
  return points[points.length - 1][1];
};
const midi = (m) => 440 * 2 ** ((m - 69) / 12);

// 1. Chord bed: I–V–vi–IV in D major, two bars each at 100 bpm (4.8 s per chord).
const BPM = 100;
const beat = 60 / BPM;
const chords = [
  [50, 57, 62, 66, 69], // D
  [45, 52, 57, 61, 64], // A
  [47, 54, 59, 62, 66], // Bm
  [43, 50, 55, 59, 62], // G
];
const bedLevel = envelope([[0, 0], [1, 0.05], [3.6, 0.07], [33.5, 0.07], [34, 0.05], [44.6, 0.05], [45, 0], [52, 0]]);
for (let i = 0; i < n; i++) {
  const t = i / RATE;
  const level = bedLevel(t);
  if (level === 0) continue;
  const chord = chords[Math.floor(t / (beat * 8)) % chords.length];
  const pos = (t % (beat * 8)) / (beat * 8);
  const swell = 0.75 + 0.25 * Math.sin(Math.PI * pos);
  let s = 0;
  chord.forEach((m, k) => {
    const fr = midi(m);
    s += (Math.sin(2 * Math.PI * fr * t) + 0.3 * Math.sin(2 * Math.PI * fr * 1.003 * t + k)) / (k + 2);
  });
  add(i, s * level * swell, s * level * swell * 0.96);
}

// 2. Pluck pulse on eighth notes (chord tones, gently), during the demo sections.
const pluck = (t0, fr, gain, pan) => {
  const len = at(0.6);
  for (let j = 0; j < len; j++) {
    const t = j / RATE;
    const s = (Math.sin(2 * Math.PI * fr * t) + 0.4 * Math.sin(4 * Math.PI * fr * t)) * Math.exp(-t * 9) * Math.min(1, t * 400) * gain;
    add(at(t0) + j, s * (1 - pan), s * (1 + pan));
  }
};
for (let k = 0, t = 3.6; t < 44.6; k++, t = 3.6 + k * beat / 2) {
  const chord = chords[Math.floor(t / (beat * 8)) % chords.length];
  const tone = chord[[2, 3, 4, 3, 2, 4, 3, 4][k % 8]];
  pluck(t, midi(tone + 12), k % 2 ? 0.035 : 0.05, k % 2 ? 0.25 : -0.25);
}

// 3. Key clicks.
const click = (t0, gain = 0.2) => {
  const len = at(0.03);
  let lp = 0;
  for (let j = 0; j < len; j++) {
    lp += 0.5 * (noise() - lp);
    const s = (noise() - lp) * Math.exp(-j / (RATE * 0.004)) * gain;
    add(at(t0) + j, s, s * 0.9);
  }
};
for (const k of timeline.keys) {
  if (k.typing) k.keys.forEach((_, i) => click(k.at + i * 0.1, 0.14));
  else click(k.at, 0.22);
}

// 4. Cues.
const chime = (t0, freqs, gain, decay = 3, spread = 0.04) => {
  freqs.forEach((fr, k) => {
    const start = at(t0 + k * spread);
    const len = at(2.5);
    for (let j = 0; j < len; j++) {
      const t = j / RATE;
      const s = Math.sin(2 * Math.PI * fr * t) * Math.exp(-t * decay) * Math.min(1, t * 300) * gain;
      add(start + j, s * (k % 2 ? 0.8 : 1), s * (k % 2 ? 1 : 0.8));
    }
  });
};
const whoosh = (t0) => {
  const len = at(0.9);
  let lp = 0;
  for (let j = 0; j < len; j++) {
    const t = j / RATE;
    const shape = Math.sin(Math.PI * Math.min(1, t / 0.9)) ** 2;
    const cutoff = 0.02 + 0.25 * (t / 0.9);
    lp += cutoff * (noise() - lp);
    add(at(t0 - 0.45) + j, lp * shape * 0.35, lp * shape * 0.3);
  }
};
for (const c of timeline.cues) {
  if (c.kind === "whoosh") whoosh(c.at);
  if (c.kind === "pop") chime(c.at, [midi(81), midi(88)], 0.06, 7, 0.05);
  if (c.kind === "success") chime(c.at, [midi(74), midi(78), midi(81), midi(86)], 0.08, 3.5, 0.07);
  if (c.kind === "intro") chime(c.at, [midi(62), midi(69), midi(74), midi(78)], 0.07, 1.6, 0.18);
  if (c.kind === "outro") {
    const pad = envelope([[c.at, 0], [c.at + 1.2, 0.09], [seconds - 2, 0.08], [seconds, 0]]);
    for (let i = at(c.at); i < n; i++) {
      const t = i / RATE;
      const v = pad(t);
      const p = [50, 57, 62, 66, 69, 74].reduce((acc, m, k) => acc + Math.sin(2 * Math.PI * midi(m) * t + k) / (k + 1.5), 0);
      add(i, p * v, p * v * 0.95);
    }
    [74, 78, 81, 86, 90].forEach((m, k) => chime(c.at + 0.4 + k * 0.12, [midi(m)], 0.05, 3.2));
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
