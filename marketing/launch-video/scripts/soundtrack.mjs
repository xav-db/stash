// Synthesizes public/soundtrack.wav from src/timeline.json. Deterministic: same timeline, same audio.
//
// Music: a warm filtered-saw pad, sub bass, an FM electric-piano arpeggio and soft drums in D major at
// 100 bpm, arranged around the video's sections (intro → demo → breakdown → outro). Effects: soft key
// ticks for every keystroke on screen (typing in step with the text), whooshes on scene changes and
// bell chimes on moments. Everything goes through a stereo reverb, then a high-pass, loudness
// normalisation and a look-ahead peak limiter, so nothing is harsh, clicks or clips.
import { readFileSync, writeFileSync } from "node:fs";

const timeline = JSON.parse(readFileSync(new URL("../src/timeline.json", import.meta.url)));
const RATE = 48000;
const DURATION = timeline.durationSeconds;
const N = Math.ceil(DURATION * RATE);
const TAU = Math.PI * 2;

// Section boundaries, in seconds (see src/demo.tsx).
const DEMO = 3.6;
const BREAKDOWN = 34;
const OUTRO = 45;

const bus = () => ({ L: new Float32Array(N), R: new Float32Array(N) });
const dry = bus();
const send = bus(); // reverb send

let seed = 0x2f7dff;
const noise = () => ((seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0) / 2 ** 32) * 2 - 1;
const midi = (m) => 440 * 2 ** ((m - 69) / 12);
const at = (t) => Math.round(t * RATE);
const smooth = (x) => (x <= 0 ? 0 : x >= 1 ? 1 : x * x * (3 - 2 * x));
const db = (d) => 10 ** (d / 20);

/** Piecewise-smooth automation through [seconds, value] points. */
const automation = (points) => (t) => {
  if (t <= points[0][0]) return points[0][1];
  for (let k = 1; k < points.length; k++) {
    const [t1, v1] = points[k];
    const [t0, v0] = points[k - 1];
    if (t <= t1) return v0 + (v1 - v0) * smooth((t - t0) / (t1 - t0));
  }
  return points.at(-1)[1];
};

/** Adds a mono sample to a bus with equal-power pan (-1 left … 1 right) and an optional reverb send. */
const mix = (i, s, pan = 0, reverb = 0) => {
  if (i < 0 || i >= N) return;
  const l = Math.cos((pan + 1) * Math.PI / 4);
  const r = Math.sin((pan + 1) * Math.PI / 4);
  dry.L[i] += s * l;
  dry.R[i] += s * r;
  send.L[i] += s * l * reverb;
  send.R[i] += s * r * reverb;
};

/** Topology-preserving state-variable filter (Zavalishin); stable under fast cutoff changes. */
const svf = () => {
  let ic1 = 0;
  let ic2 = 0;
  return (x, cutoff, q = 0.707) => {
    const g = Math.tan(Math.PI * Math.min(cutoff, RATE * 0.45) / RATE);
    const k = 1 / q;
    const a1 = 1 / (1 + g * (g + k));
    const a2 = g * a1;
    const a3 = g * a2;
    const v3 = x - ic2;
    const v1 = a1 * ic1 + a2 * v3;
    const v2 = ic2 + a2 * ic1 + a3 * v3;
    ic1 = 2 * v1 - ic1;
    ic2 = 2 * v2 - ic2;
    return { low: v2, band: v1, high: x - k * v1 - v2 };
  };
};

/** Band-limited sawtooth (PolyBLEP), so high notes don't alias into harsh tones. */
const saw = (phase, dt) => {
  let v = 2 * phase - 1;
  if (phase < dt) {
    const x = phase / dt;
    v -= x + x - x * x - 1;
  } else if (phase > 1 - dt) {
    const x = (phase - 1) / dt;
    v -= x * x + x + x + 1;
  }
  return v;
};

// MARK: Harmony

const BEAT = 60 / 100;
const BAR = BEAT * 4;
const CHORD = BAR * 2;
const progression = [
  [50, 57, 61, 64, 66], // Dmaj9
  [45, 52, 57, 59, 61], // Aadd9
  [47, 54, 57, 62, 66], // Bm7
  [43, 50, 54, 57, 62], // Gmaj9 (no 3rd in the bass register, so it stays open)
];
const chordAt = (t) => progression[Math.floor(Math.max(0, t) / CHORD) % progression.length];

// MARK: Pad — three detuned saws per note, crossfaded between chords, through a breathing low-pass.

const padLevel = automation([[0, 0], [2.5, 0.05], [DEMO, 0.055], [BREAKDOWN - 0.5, 0.055], [BREAKDOWN + 1, 0.07],
  [OUTRO - 0.5, 0.07], [OUTRO + 1, 0.085], [DURATION - 1.5, 0.06], [DURATION, 0]]);
const padCutoff = automation([[0, 500], [DEMO, 1400], [BREAKDOWN - 1, 1800], [BREAKDOWN + 1, 900], [OUTRO, 1100],
  [OUTRO + 2, 2400], [DURATION, 700]]);
{
  const pad = { L: new Float32Array(N), R: new Float32Array(N) };
  const fade = 1.2; // chord crossfade
  for (let slot = 0; slot * CHORD < DURATION; slot++) {
    const start = slot * CHORD - fade / 2;
    const end = (slot + 1) * CHORD + fade / 2;
    progression[slot % progression.length].forEach((note, v) => {
      const detunes = [-0.09, 0, 0.11]; // semitones
      const phases = detunes.map((_, d) => (v * 0.37 + d * 0.29) % 1);
      for (let i = Math.max(0, at(start)); i < Math.min(N, at(end)); i++) {
        const t = i / RATE;
        const env = smooth((t - start) / fade) * smooth((end - t) / fade);
        let s = 0;
        detunes.forEach((d, k) => {
          const dt = midi(note + d) / RATE;
          s += saw(phases[k], dt);
          phases[k] = (phases[k] + dt) % 1;
        });
        s *= env / 3;
        const pan = (v / 4 - 0.5) * 0.8;
        pad.L[i] += s * (1 - pan);
        pad.R[i] += s * (1 + pan);
      }
    });
  }
  const fl = svf();
  const fr = svf();
  for (let i = 0; i < N; i++) {
    const t = i / RATE;
    const cutoff = padCutoff(t) * (1 + 0.18 * Math.sin(TAU * t / (BAR * 2)));
    const g = padLevel(t);
    const l = fl(pad.L[i], cutoff, 0.8).low * g;
    const r = fr(pad.R[i], cutoff, 0.8).low * g;
    dry.L[i] += l;
    dry.R[i] += r;
    send.L[i] += l * 0.35;
    send.R[i] += r * 0.35;
  }
}

// MARK: Sub bass — root on every half bar with a soft attack.

const bassLevel = automation([[0, 0], [DEMO - 0.4, 0], [DEMO + 0.6, 0.16], [BREAKDOWN - 0.4, 0.16], [BREAKDOWN + 0.4, 0.06],
  [OUTRO - 0.5, 0.08], [OUTRO + 0.5, 0.13], [DURATION - 1.5, 0.08], [DURATION, 0]]);
{
  let phase = 0;
  for (let i = 0; i < N; i++) {
    const t = i / RATE;
    const pos = (t % (BAR / 2)) / (BAR / 2);
    const env = smooth(pos / 0.04) * (0.65 + 0.35 * Math.exp(-pos * 3));
    const fq = midi(chordAt(t)[0] - 12);
    phase = (phase + fq / RATE) % 1;
    const s = (Math.sin(TAU * phase) + 0.18 * Math.sin(2 * TAU * phase)) * env * bassLevel(t);
    mix(i, s);
  }
}

// MARK: Electric-piano arpeggio (two-operator FM) on eighth notes.

const keys = (t0, note, gain, pan) => {
  const fq = midi(note);
  const len = at(1.6);
  const start = at(t0);
  for (let j = 0; j < len; j++) {
    const t = j / RATE;
    const index = 1.2 * Math.exp(-t * 7) + 0.25;
    const tine = 0.08 * Math.sin(TAU * fq * 7 * t) * Math.exp(-t * 40);
    const body = Math.sin(TAU * fq * t + index * Math.sin(TAU * fq * t));
    const env = smooth(t / 0.004) * Math.exp(-t * 2.6) * smooth((1.6 - t) / 0.2);
    mix(start + j, (body + tine) * env * gain, pan, 0.45);
  }
};
const arpLevel = automation([[DEMO, 0], [DEMO + 1.2, 0.05], [BREAKDOWN - 0.3, 0.05], [BREAKDOWN, 0.035],
  [OUTRO - 0.4, 0.03], [OUTRO, 0]]);
{
  const pattern = [2, 3, 4, 3, 1, 4, 3, 2]; // chord-tone indices
  const accents = [1, 0.55, 0.8, 0.5, 0.9, 0.55, 0.75, 0.5];
  for (let k = 0, t = DEMO; t < OUTRO; k++, t = DEMO + k * BEAT / 2) {
    const level = arpLevel(t);
    if (level <= 0) continue;
    const humanize = noise() * 0.004;
    keys(t + humanize, chordAt(t)[pattern[k % 8]] + 12, level * accents[k % 8], k % 2 ? 0.35 : -0.35);
  }
}

// MARK: Drums — soft kick on 1 and 3, closed hats on the off-beats. Out for the breakdown.

const kick = (t0, gain) => {
  let phase = 0;
  const start = at(t0);
  for (let j = 0; j < at(0.4); j++) {
    const t = j / RATE;
    phase += (48 + 90 * Math.exp(-t * 28)) / RATE;
    const env = smooth(t / 0.002) * Math.exp(-t * 9);
    mix(start + j, Math.sin(TAU * phase) * env * gain);
  }
};
const hat = (t0, gain, pan) => {
  const hp = svf();
  const start = at(t0);
  for (let j = 0; j < at(0.12); j++) {
    const t = j / RATE;
    const s = hp(noise(), 7500, 0.9).high * smooth(t / 0.001) * Math.exp(-t * 55);
    mix(start + j, s * gain, pan, 0.15);
  }
};
const drumsOn = (t) => (t >= 5.6 && t < BREAKDOWN - 0.2) || (t >= 40 && t < OUTRO - 0.2);
for (let k = 0, t = 0; t < OUTRO; k++, t = k * BEAT / 2) {
  if (!drumsOn(t)) continue;
  const fullGroove = t < BREAKDOWN;
  if (k % 4 === 0 && fullGroove) kick(t, 0.32);
  if (k % 2 === 1) hat(t, fullGroove ? 0.05 : 0.035, 0.3);
}

// MARK: Sound effects from the timeline.

/** A soft, woody keyboard tick: band-passed noise plus a short low body. */
const tick = (t0, gain) => {
  const bp = svf();
  const start = at(t0);
  const tone = 1700 + noise() * 250;
  for (let j = 0; j < at(0.05); j++) {
    const t = j / RATE;
    const click = bp(noise(), tone, 1.6).band * Math.exp(-t * 180);
    const body = Math.sin(TAU * 220 * t) * Math.exp(-t * 90) * 0.5;
    mix(start + j, (click + body) * smooth(t / 0.0008) * gain, 0.1, 0.08);
  }
};
for (const press of timeline.keys) {
  if (press.cps === undefined) {
    // A chord of keys pressed together: a slightly heavier single tick.
    tick(press.at, 0.42);
  } else {
    press.keys.forEach((_, n) => tick(press.at + n / press.cps, 0.3 + noise() * 0.05));
  }
}

/** Filtered air rising then falling, centred on t0. */
const whoosh = (t0, gain = 0.22) => {
  const bp = svf();
  const len = 1.0;
  const start = at(t0 - len / 2);
  for (let j = 0; j < at(len); j++) {
    const x = j / at(len);
    const cutoff = 350 * 2 ** (x * 3.4);
    const env = Math.sin(Math.PI * x) ** 2;
    mix(start + j, bp(noise(), cutoff, 0.9).band * env * gain, (x - 0.5) * 0.8, 0.4);
  }
};

/** Bell: sine partials with a soft attack, sent to the reverb. */
const bell = (t0, note, gain, pan = 0, decay = 2.4) => {
  const fq = midi(note);
  const start = at(t0);
  for (let j = 0; j < at(3); j++) {
    const t = j / RATE;
    const s = Math.sin(TAU * fq * t) + 0.3 * Math.sin(TAU * fq * 2.76 * t) * Math.exp(-t * 4) +
      0.12 * Math.sin(TAU * fq * 5.4 * t) * Math.exp(-t * 9);
    const env = smooth(t / 0.006) * Math.exp(-t * decay) * smooth((3 - t) / 0.3);
    mix(start + j, s * env * gain, pan, 0.6);
  }
};

for (const cue of timeline.cues) {
  if (cue.kind === "whoosh") whoosh(cue.at);
  if (cue.kind === "pop") [81, 86].forEach((m, k) => bell(cue.at + k * 0.07, m, 0.05, k ? 0.3 : -0.3, 5));
  if (cue.kind === "success") [74, 78, 81, 86].forEach((m, k) => bell(cue.at + k * 0.08, m, 0.055, (k - 1.5) * 0.25, 3));
  if (cue.kind === "intro") [62, 69, 74, 78, 81].forEach((m, k) => bell(cue.at + k * 0.16, m, 0.05, (k - 2) * 0.2, 1.4));
  if (cue.kind === "outro") {
    whoosh(cue.at, 0.18);
    [74, 78, 81, 85, 86, 90].forEach((m, k) => bell(cue.at + 0.3 + k * 0.11, m, 0.045, (k - 2.5) * 0.2, 1.2));
    kick(cue.at + 0.3, 0.3);
  }
}

// MARK: Reverb (Freeverb: 8 damped combs + 4 all-passes per channel).

const reverb = (input, spread) => {
  const scale = RATE / 44100;
  const combs = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617].map((d) => ({
    buf: new Float32Array(Math.round((d + spread) * scale)), i: 0, store: 0,
  }));
  const passes = [556, 441, 341, 225].map((d) => ({ buf: new Float32Array(Math.round((d + spread) * scale)), i: 0 }));
  const out = new Float32Array(N);
  const feedback = 0.86;
  const damp = 0.3;
  for (let n = 0; n < N; n++) {
    const x = input[n] * 0.015;
    let y = 0;
    for (const c of combs) {
      const o = c.buf[c.i];
      c.store = o * (1 - damp) + c.store * damp;
      c.buf[c.i] = x + c.store * feedback;
      c.i = (c.i + 1) % c.buf.length;
      y += o;
    }
    for (const a of passes) {
      const o = a.buf[a.i];
      a.buf[a.i] = y + o * 0.5;
      a.i = (a.i + 1) % a.buf.length;
      y = o - y;
    }
    out[n] = y;
  }
  return out;
};
const wetL = reverb(send.L, 0);
const wetR = reverb(send.R, 23);

// MARK: Master — high-pass, loudness, look-ahead limiter, fades, dither.

const L = new Float32Array(N);
const R = new Float32Array(N);
{
  const hl = svf();
  const hr = svf();
  for (let i = 0; i < N; i++) {
    L[i] = hl(dry.L[i] + wetL[i] * 3, 30).high;
    R[i] = hr(dry.R[i] + wetR[i] * 3, 30).high;
  }
}
// Loudness: target -17 dBFS RMS over the body of the track (social-video level with headroom).
let energy = 0;
let counted = 0;
for (let i = at(DEMO); i < at(OUTRO); i++) {
  energy += (L[i] * L[i] + R[i] * R[i]) / 2;
  counted++;
}
const gain = db(-17) / Math.sqrt(energy / counted);
// Limiter: per-sample gain needed to stay under -1 dBFS, held over a 5 ms look-ahead window, released
// over 120 ms, then averaged over the look-ahead so gain changes are smooth and land before each peak.
const ceiling = db(-1);
const lookahead = at(0.005);
const need = new Float32Array(N);
for (let i = 0; i < N; i++) need[i] = Math.min(1, ceiling / Math.max(1e-9, Math.abs(L[i] * gain), Math.abs(R[i] * gain)));
const held = new Float32Array(N);
{
  // Sliding-window minimum over [i, i + lookahead] with a monotonic deque: O(N).
  const dq = new Int32Array(N);
  let head = 0;
  let tail = 0;
  for (let i = N - 1; i >= 0; i--) {
    while (tail > head && need[dq[tail - 1]] >= need[i]) tail--;
    dq[tail++] = i;
    while (dq[head] > i + lookahead) head++;
    held[i] = need[dq[head]];
  }
}
const release = 1 - Math.exp(-1 / (0.12 * RATE));
let level = 1;
for (let i = 0; i < N; i++) {
  level = Math.min(held[i], level + (1 - level) * release);
  held[i] = level;
}
let reduction = 0;
const data = Buffer.alloc(N * 4);
{
  let sum = 0;
  for (let i = 0; i < N; i++) {
    sum += held[i] - (i > lookahead ? held[i - lookahead - 1] : 0);
    const g = gain * sum / Math.min(i + 1, lookahead + 1);
    const t = i / RATE;
    const fade = smooth(t / 0.02) * smooth((DURATION - t) / 1.2);
    reduction = Math.max(reduction, -20 * Math.log10(g / gain));
    const dither = () => (noise() + noise()) / 2 / 32768;
    data.writeInt16LE(Math.max(-32768, Math.min(32767, Math.round((L[i] * g * fade + dither()) * 32767))), i * 4);
    data.writeInt16LE(Math.max(-32768, Math.min(32767, Math.round((R[i] * g * fade + dither()) * 32767))), i * 4 + 2);
  }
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
console.log(`soundtrack.wav: ${DURATION}s, gain ${(20 * Math.log10(gain)).toFixed(1)} dB, max limiting ${reduction.toFixed(1)} dB`);
