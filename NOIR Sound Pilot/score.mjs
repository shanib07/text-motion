import { writeFileSync } from 'node:fs';

const sampleRate = 48_000;
const duration = 10;
const length = sampleRate * duration;
const output = process.argv[2] ?? 'NOIR score.wav';

const stereo = () => [new Float64Array(length), new Float64Array(length)];
const music = stereo();
const effects = stereo();
const ambience = stereo();
const tau = 2 * Math.PI;
const clamp = (x, low = 0, high = 1) => Math.min(high, Math.max(low, x));
const smooth = x => clamp(x) ** 2 * (3 - 2 * clamp(x));
const hz = note => 440 * 2 ** ((note - 69) / 12);

let seed = 0x70657266;
function noise() {
  seed ^= seed << 13;
  seed ^= seed >>> 17;
  seed ^= seed << 5;
  return (seed >>> 0) / 2 ** 31 - 1;
}

// Mixer time is in seconds. Each voice starts at the closest 48 kHz sample.
function place(bus, start, seconds, voice, level, pan = 0) {
  const first = Math.round(start * sampleRate);
  const end = Math.min(Math.round(seconds * sampleRate), length - first);
  for (let i = Math.max(0, -first); i < end; i++) {
    const t = i / sampleRate;
    const sample = voice(t, t / seconds);
    const p = typeof pan === 'function' ? pan(t / seconds) : pan;
    const angle = (clamp(p, -1, 1) + 1) * Math.PI / 4;
    bus[0][first + i] += Math.cos(angle) * level * sample;
    bus[1][first + i] += Math.sin(angle) * level * sample;
  }
}

function pad(start, seconds, notes, volume, attack, release) {
  for (const [index, note] of notes.entries()) {
    const f = hz(note);
    for (const side of [-1, 1]) {
      const detune = (1 + side * (index + 2) * 0.00035);
      place(music, start, seconds, t => {
        const envelope = smooth(t / attack) * smooth((seconds - t) / release);
        const phase = tau * f * detune * t + index * 0.51 + 0.07 * Math.sin(tau * (0.22 + index * 0.07) * t);
        const bow = Math.sin(phase) + 0.23 * Math.sin(2 * phase + 0.2) + 0.085 * Math.sin(3 * phase + 0.6);
        return envelope * bow * (0.86 + 0.14 * Math.sin(tau * 0.56 * t + index + side));
      }, volume / Math.sqrt(notes.length), side * (0.26 + index * 0.09));
    }
  }
}

// Damped resonances shape the glass, metal, wood and tuned instrument sounds.
function strike(bus, start, frequency, level, seconds, pan, modes) {
  place(bus, start, seconds, t => {
    const attack = smooth(t / 0.0025);
    const release = smooth((seconds - t) / 0.06);
    let sample = 0;
    for (const [ratio, gain, decay] of modes) {
      sample += gain * Math.sin(tau * frequency * ratio * t) * Math.exp(-t / decay);
    }
    return sample * attack * release;
  }, level, pan);
}

const felt = [[1, 0.91, 0.28], [2.002, 0.32, 0.14], [3.005, 0.12, 0.065],
  [4.02, 0.05, 0.032], [6.05, 0.025, 0.016]];
const glass = [[1, 0.82, 0.27], [2.006, 0.31, 0.15], [2.73, 0.20, 0.087],
  [4.14, 0.11, 0.038], [5.68, 0.05, 0.025]];
const metal = [[1, 0.75, 0.032], [1.47, 0.27, 0.016], [2.18, 0.18, 0.013], [3.11, 0.11, 0.007]];

function bandNoise(start, seconds, level, pan, center, envelope, bus = effects) {
  let low = 0;
  let band = 0;
  place(bus, start, seconds, (_, u) => {
    const f = 2 * Math.sin(Math.PI * clamp(center(u), 80, 6_000) / sampleRate);
    low += f * band;
    const high = noise() - low - 0.73 * band;
    band += f * high;
    return band * envelope(u);
  }, level, pan);
}

function sweep(start, seconds, level, from, to, pan, peak = 0.68) {
  bandNoise(start, seconds, level, pan, u => from * (to / from) ** smooth(u),
    u => u < peak ? smooth(u / peak) ** 1.3 : smooth((1 - u) / (1 - peak)));
}

function transient(start, level, frequency, pan) {
  bandNoise(start, 0.065, level, pan, u => frequency * (0.66 ** u),
    u => smooth(u / 0.06) * Math.exp(-u * 6.8) * (1 - u));
}

function impact(start, level, from, to, decay) {
  let phase = 0;
  const seconds = decay * 4.5;
  place(effects, start, seconds, t => {
    phase += tau * (to + (from - to) * Math.exp(-t / 0.032)) / sampleRate;
    const wave = Math.sin(phase) + 0.31 * Math.sin(2 * phase) + 0.08 * Math.sin(3 * phase);
    return wave * smooth(t / 0.003) * Math.exp(-t / decay) * smooth((seconds - t) / 0.045);
  }, level);
}

function pulse(start, level, f) {
  strike(music, start, f, level, 0.31, 0, [[1, 1, 0.083], [2, 0.40, 0.050], [3, 0.12, 0.027]]);
}

// Music follows the dark-to-ivory change in the picture. F sharp minor opens
// into A major at the wordmark, with a brief breath before the bottle lands.
pad(0.06, 2.61, [54, 61, 64, 69], 0.034, 1.38, 0.64);
pad(1.56, 2.96, [54, 57, 61, 68], 0.049, 0.25, 0.68);
pad(3.30, 2.91, [50, 57, 61, 64, 66], 0.039, 0.50, 0.61);
pad(4.82, 2.28, [52, 59, 64, 66, 69], 0.037, 0.57, 0.78);
pad(7.16, 1.45, [52, 57, 59, 64], 0.040, 0.25, 0.62);
pad(7.88, 2.12, [57, 64, 68, 71, 73], 0.053, 0.54, 0.45);
pad(8.27, 1.73, [57, 64, 69, 71, 76], 0.035, 0.20, 0.42);

for (const [t, note, gain, pan] of [
  [1.62, 61, 0.073, -0.12], [2.15, 64, 0.050, 0.27], [2.69, 66, 0.047, -0.23],
  [3.00, 69, 0.061, 0.12], [3.62, 68, 0.032, 0.32], [4.10, 64, 0.038, -0.26],
  [4.62, 62, 0.058, -0.15], [5.05, 66, 0.034, 0.21], [5.50, 69, 0.042, 0.35],
  [6.00, 71, 0.037, -0.18], [6.49, 68, 0.029, 0.22],
  [7.16, 57, 0.12, 0], [7.64, 64, 0.031, -0.10], [8.28, 69, 0.083, 0],
  [8.52, 73, 0.049, 0.23], [8.73, 76, 0.053, -0.23], [9.20, 81, 0.042, 0.13],
]) {
  strike(music, t, hz(note), gain, 1.02, pan, felt);
}

for (const [t, amp, f] of [[1.62, 0.070, 92.5], [3, 0.090, 92.5],
  [3.55, 0.046, 92.5], [4.10, 0.056, 110], [4.62, 0.065, 110],
  [5.16, 0.043, 123.5], [5.70, 0.048, 123.5], [6.24, 0.035, 123.5], [8.28, 0.077, 110]]) {
  pulse(t, amp, f);
}

// Opening rim light and bottle resolve.
sweep(0.0, 1.52, 0.080, 440, 2_230, p => -0.56 + 1.05 * p);
sweep(1.36, 0.45, 0.178, 750, 5_250, p => -0.38 + 0.76 * p, 0.52);
impact(1.62, 0.168, 145, 67, 0.105);
transient(1.62, 0.156, 3_450, -0.08);
strike(effects, 1.62, hz(73), 0.059, 0.98, 0.31, glass);
strike(ambience, 1.64, hz(68), 0.038, 0.9, -0.30, glass);

// Cap wipe and camera rotation. The speed curve is the derivative of the
// smootherstep used by the HTML's bottle rotation from 3.00 to 4.60 seconds.
sweep(2.80, 0.28, 0.132, 640, 2_650, p => 0.46 - 0.89 * p, 0.70);
strike(effects, 3.00, 716, 0.063, 0.17, -0.34, metal);
const speed = u => 16 * u ** 2 * (1 - u) ** 2;
bandNoise(3.00, 1.60, 0.094, u => -0.45 + 0.9 * smooth(u),
  u => 650 + 3_200 * speed(u), u => speed(u) * (0.88 + 0.12 * Math.cos(6 * Math.PI * u)));

for (const [t, pan, f, amp] of [[3.62, -0.52, 1_100, 0.045], [4.10, 0.42, 1_420, 0.053],
  [5.05, -0.24, 1_695, 0.069], [5.50, 0.33, 2_160, 0.047]]) {
  transient(t, amp * 0.7, f * 1.9, pan);
  strike(effects, t, f, amp, 0.16, pan, metal);
}

sweep(4.39, 0.36, 0.154, 510, 3_790, p => -0.6 + 0.78 * p);
strike(effects, 4.62, 945, 0.068, 0.21, -0.19, metal);
strike(ambience, 4.62, hz(78), 0.038, 0.77, 0.37, glass);
sweep(5.78, 0.35, 0.091, 2_850, 450, p => 0.46 - 0.85 * p);

// The bed recedes into the approach. At 7.16s a short low body, tactile
// contact, and a longer glass resonance read as one physical landing.
sweep(6.34, 0.77, 0.113, 1_850, 330, p => 0.34 - 0.42 * p, 0.74);
impact(7.16, 0.36, 128, 53, 0.205);
transient(7.16, 0.245, 3_100, 0);
strike(effects, 7.16, 286, 0.181, 0.41, 0.04, [[1, 1, 0.052], [1.59, 0.31, 0.038], [2.11, 0.20, 0.018]]);
strike(ambience, 7.172, hz(76), 0.064, 1.03, -0.38, glass);
strike(ambience, 7.182, hz(81), 0.039, 0.91, 0.40, glass);

// Ivory wipe, letter accents, and the final highlight across the wordmark.
sweep(7.78, 0.54, 0.139, 620, 5_250, p => -0.68 + 1.36 * p, 0.61);
for (const [t, note, pan, gain] of [[8.28, 76, -0.34, 0.053], [8.52, 78, -0.16, 0.025],
  [8.59, 81, 0.06, 0.039], [8.66, 83, 0.23, 0.025], [8.73, 85, 0.40, 0.032]]) {
  strike(effects, t, hz(note), gain, 0.62, pan, glass);
}
bandNoise(9.02, 0.53, 0.074, u => -0.67 + 1.34 * smooth(u),
  u => 2_450 + 2_650 * smooth(u), u => Math.sin(Math.PI * u) ** 2);
strike(effects, 9.20, hz(81), 0.071, 0.75, 0.26, glass);
strike(ambience, 9.23, hz(88), 0.028, 0.70, -0.35, glass);

// Frequency-dependent feedback creates a quiet stereo tail without an
// imported impulse response. The landing gets room without smearing clicks.
const delays = [0.031, 0.043, 0.057, 0.069].map(t => Math.round(t * sampleRate));
const tails = stereo();
const wet = stereo();
for (let channel = 0; channel < 2; channel++) {
  const rings = delays.map((d, index) => new Float64Array(d + channel * (52 + index * 17)));
  const damping = rings.map(() => 0);
  let dc = 0;
  for (let i = 0; i < length; i++) {
    const input = ambience[channel][i] * 0.42 + effects[channel][i] * 0.11 + music[channel][i] * 0.14;
    dc += 0.042 * (input - dc);
    let sum = 0;
    for (const [index, ring] of rings.entries()) {
      const cursor = i % ring.length;
      const delayed = ring[cursor];
      damping[index] += 0.29 * (delayed - damping[index]);
      ring[cursor] = input - dc + damping[index] * (0.69 + 0.025 * index);
      sum += delayed;
    }
    wet[channel][i] = sum / rings.length;
  }
}

const duckPoints = [[0, 1], [1.52, 1], [1.62, 0.78], [1.86, 1], [6.52, 0.90],
  [7.07, 0.44], [7.16, 0.41], [7.55, 1], [10, 1]];
let duckIndex = 0;
for (let i = 0; i < length; i++) {
  const t = i / sampleRate;
  while (t > duckPoints[duckIndex + 1][0]) duckIndex++;
  const [from, fromGain] = duckPoints[duckIndex];
  const [to, toGain] = duckPoints[duckIndex + 1];
  const duck = fromGain + (toGain - fromGain) * smooth((t - from) / (to - from));
  const fade = smooth(t / 0.06) * smooth((duration - t) / 0.46);
  for (let c = 0; c < 2; c++) {
    const sum = music[c][i] * duck + effects[c][i] + ambience[c][i] + 0.39 * wet[c][i] + 0.09 * wet[1 - c][i];
    tails[c][i] = Math.tanh(sum * 1.12) * fade;
  }
}

const header = Buffer.alloc(44);
const dataLength = 6 * length;
header.write('RIFF', 0);
header.writeUInt32LE(dataLength + 36, 4);
header.write('WAVEfmt ', 8);
header.writeUInt32LE(16, 16);
header.writeUInt16LE(1, 20);
header.writeUInt16LE(2, 22);
header.writeUInt32LE(sampleRate, 24);
header.writeUInt32LE(sampleRate * 6, 28);
header.writeUInt16LE(6, 32);
header.writeUInt16LE(24, 34);
header.write('data', 36);
header.writeUInt32LE(dataLength, 40);
const wav = Buffer.allocUnsafe(dataLength);
for (let i = 0; i < length; i++) {
  for (let c = 0; c < 2; c++) {
    wav.writeIntLE(Math.round(clamp(tails[c][i], -1, 1) * 0x7fffff), i * 6 + c * 3, 3);
  }
}
writeFileSync(output, Buffer.concat([header, wav]));
