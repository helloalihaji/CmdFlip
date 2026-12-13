import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { THEMES, themes } from "../node_modules/cuelume/dist/sounds/themes.js";
import { contextFrom, resolveEmphasis, shapeFor } from "../node_modules/cuelume/dist/sounds/context.js";
import { FLAT_Q } from "../node_modules/cuelume/dist/sounds/layers.js";
import { layersFor, fallTime, SOURCE_STOP_PADDING } from "../node_modules/cuelume/dist/audio/render.js";
import {
  OUTPUT_GAIN,
  CLIP_KNEE,
  SUBSONIC_HZ,
  NOISE_SECONDS,
  ROOM_SECONDS,
  ROOM_LOWPASS,
  ROOM_SEND,
  ROOM_SEEDS,
  fillNoise,
  fillRoom,
} from "../node_modules/cuelume/dist/audio/output.js";

const SAMPLE_RATE = 48000;
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const OUT_DIR = path.resolve(__dirname, "../Resources/Sounds");

function softClip(level) {
  const over = Math.abs(level) - CLIP_KNEE;
  if (over <= 0) return level;
  const shoulder = 1 - CLIP_KNEE;
  return Math.sign(level) * (CLIP_KNEE + over - (over * over) / (2 * shoulder));
}

function biquadCoeffs(type, freq, Q) {
  const f0 = Math.min(SAMPLE_RATE * 0.495, Math.max(10, freq));
  const w0 = (2 * Math.PI * f0) / SAMPLE_RATE;
  const cosw0 = Math.cos(w0);
  const sinw0 = Math.sin(w0);

  let b0, b1, b2, a0, a1, a2;
  if (type === "lowpass") {
    const qDb = Q ?? FLAT_Q;
    const alpha = (sinw0 / 2) * Math.pow(10, -qDb / 20);
    b0 = (1 - cosw0) / 2;
    b1 = 1 - cosw0;
    b2 = (1 - cosw0) / 2;
    a0 = 1 + alpha;
    a1 = -2 * cosw0;
    a2 = 1 - alpha;
  } else if (type === "highpass") {
    const qDb = Q ?? FLAT_Q;
    const alpha = (sinw0 / 2) * Math.pow(10, -qDb / 20);
    b0 = (1 + cosw0) / 2;
    b1 = -(1 + cosw0);
    b2 = (1 + cosw0) / 2;
    a0 = 1 + alpha;
    a1 = -2 * cosw0;
    a2 = 1 - alpha;
  } else {
    const qLin = Math.max(0.0001, Q ?? 1);
    const alpha = sinw0 / (2 * qLin);
    b0 = alpha;
    b1 = 0;
    b2 = -alpha;
    a0 = 1 + alpha;
    a1 = -2 * cosw0;
    a2 = 1 - alpha;
  }
  return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0];
}

function filterStatic(input, type, freq, Q) {
  const [b0, b1, b2, a1, a2] = biquadCoeffs(type, freq, Q);
  const out = new Float64Array(input.length);
  let z1 = 0;
  let z2 = 0;
  for (let i = 0; i < input.length; i++) {
    const x = input[i];
    const y = b0 * x + z1;
    z1 = b1 * x - a1 * y + z2;
    z2 = b2 * x - a2 * y;
    out[i] = y;
  }
  return out;
}

function glideValue(from, layer, localTime) {
  if (layer.glideTo === undefined) return from;
  const dur = layer.glideTime ?? layer.attack + layer.decay;
  if (dur <= 0 || localTime >= dur) return layer.glideTo;
  if (localTime <= 0) return from;
  return from * Math.pow(layer.glideTo / from, localTime / dur);
}

function envelopeValue(layer, localTime) {
  if (localTime < 0) return 0;
  if (layer.attack > 0 && localTime < layer.attack) {
    return layer.peak * (localTime / layer.attack);
  }
  const tau = fallTime(layer.decay);
  if (tau <= 0) return 0;
  return layer.peak * Math.exp(-(localTime - layer.attack) / tau);
}

const sharedNoise = new Float32Array(Math.floor(NOISE_SECONDS * SAMPLE_RATE));
fillNoise(sharedNoise);

const roomLength = Math.floor(ROOM_SECONDS * SAMPLE_RATE);
const roomIR = ROOM_SEEDS.map((seed) => {
  const buf = new Float32Array(roomLength);
  fillRoom(buf, SAMPLE_RATE, seed);
  return buf;
});

function renderCue(themeName, soundName, options = {}) {
  const recipe = THEMES[themeName][soundName];
  const emphasis = resolveEmphasis(options.emphasis);
  const interaction = contextFrom(options);
  const shape = shapeFor(soundName, interaction, emphasis, Infinity);
  const layers = layersFor({ recipe, emphasis, shape, step: 0 }, "both");

  const maxSourceEnd = Math.max(
    ...layers.map((l) => (l.offset ?? 0) + l.attack + l.decay + SOURCE_STOP_PADDING)
  );
  const totalDuration = maxSourceEnd + ROOM_SECONDS + 0.04;
  const totalSamples = Math.ceil(totalDuration * SAMPLE_RATE);
  const dry = new Float64Array(totalSamples);

  layers.forEach((layer, idx) => {
    const startSample = Math.floor((layer.offset ?? 0) * SAMPLE_RATE);
    const durSamples = Math.ceil((layer.attack + layer.decay + SOURCE_STOP_PADDING) * SAMPLE_RATE);
    const endSample = Math.min(totalSamples, startSample + durSamples);

    if (layer.kind === "tone") {
      let phase = 0;
      const detuneFactor = layer.detune ? Math.pow(2, layer.detune / 1200) : 1;
      for (let n = startSample; n < endSample; n++) {
        const t = (n - startSample) / SAMPLE_RATE;
        const freq = glideValue(layer.frequency, layer, t) * detuneFactor;
        const env = envelopeValue(layer, t);
        dry[n] += Math.sin(phase) * env;
        phase += (2 * Math.PI * freq) / SAMPLE_RATE;
      }
    } else {
      let z1 = 0;
      let z2 = 0;
      let noiseIdx = Math.floor(((idx * 0.6180339887) % 1) * sharedNoise.length);
      for (let n = startSample; n < endSample; n++) {
        const t = (n - startSample) / SAMPLE_RATE;
        const freq = glideValue(layer.filterFrequency, layer, t);
        const [b0, b1, b2, a1, a2] = biquadCoeffs(layer.filterType, freq, layer.filterQ);
        const x = sharedNoise[noiseIdx];
        noiseIdx = (noiseIdx + 1) % sharedNoise.length;
        const y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        dry[n] += y * envelopeValue(layer, t);
      }
    }
  });

  for (let i = 0; i < totalSamples; i++) {
    dry[i] *= recipe.masterGain;
  }

  const sendGain = ROOM_SEND * (recipe.room ?? 1);
  const roomInput = new Float64Array(totalSamples);
  for (let i = 0; i < totalSamples; i++) {
    roomInput[i] = dry[i] * sendGain;
  }
  const wallsOut = filterStatic(roomInput, "lowpass", ROOM_LOWPASS, FLAT_Q);

  const channels = [0, 1].map((ch) => {
    const ir = roomIR[ch];
    const wet = new Float64Array(totalSamples);
    for (let i = 0; i < totalSamples; i++) {
      const x = wallsOut[i];
      if (x === 0) continue;
      const maxJ = Math.min(ir.length, totalSamples - i);
      for (let j = 0; j < maxJ; j++) {
        wet[i + j] += x * ir[j];
      }
    }
    const mixed = new Float64Array(totalSamples);
    for (let i = 0; i < totalSamples; i++) {
      mixed[i] = (dry[i] + wet[i]) * OUTPUT_GAIN;
    }
    const hp = filterStatic(mixed, "highpass", SUBSONIC_HZ, FLAT_Q);
    for (let i = 0; i < totalSamples; i++) {
      hp[i] = softClip(hp[i]);
    }
    return hp;
  });

  return channels;
}

function writeWavStereo16(filePath, left, right) {
  const numFrames = left.length;
  const dataBytes = numFrames * 2 * 2;
  const buf = Buffer.alloc(44 + dataBytes);

  buf.write("RIFF", 0);
  buf.writeUInt32LE(36 + dataBytes, 4);
  buf.write("WAVE", 8);
  buf.write("fmt ", 12);
  buf.writeUInt32LE(16, 16);
  buf.writeUInt16LE(1, 20); // PCM
  buf.writeUInt16LE(2, 22); // Stereo
  buf.writeUInt32LE(SAMPLE_RATE, 24);
  buf.writeUInt32LE(SAMPLE_RATE * 4, 28);
  buf.writeUInt16LE(4, 32);
  buf.writeUInt16LE(16, 34);
  buf.write("data", 36);
  buf.writeUInt32LE(dataBytes, 40);

  let offset = 44;
  for (let i = 0; i < numFrames; i++) {
    const sL = Math.max(-1, Math.min(1, left[i]));
    const sR = Math.max(-1, Math.min(1, right[i]));
    buf.writeInt16LE(Math.round(sL * 32767), offset);
    buf.writeInt16LE(Math.round(sR * 32767), offset + 2);
    offset += 4;
  }
  fs.writeFileSync(filePath, buf);
}

fs.mkdirSync(OUT_DIR, { recursive: true });
for (const theme of themes) {
  for (const direction of ["forward", "back"]) {
    const [left, right] = renderCue(theme, "toggle", { direction, emphasis: "normal" });
    const outFile = path.join(OUT_DIR, `${theme}-toggle-${direction}.wav`);
    writeWavStereo16(outFile, left, right);
  }
}

// Distinct Persian (FA) voices so switching to Persian feels unmistakably different from English:
const distinctFaVoices = {
  glass: () => renderCue("default", "ready", { emphasis: "subtle" }),
  bubble: () => renderCue("bubble", "toggle", { direction: "forward", emphasis: "strong" }),
  ping: () => renderCue("default", "tap", { emphasis: "strong" }),
  chime: () => renderCue("default", "success", { emphasis: "subtle" }),
};

for (const [name, renderFn] of Object.entries(distinctFaVoices)) {
  const [left, right] = renderFn();
  writeWavStereo16(path.join(OUT_DIR, `fa-${name}.wav`), left, right);
}

console.log(`Rendered Cuelume cues + distinct FA voices (${Object.keys(distinctFaVoices).join(", ")})`);
