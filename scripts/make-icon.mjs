#!/usr/bin/env node
/**
 * Generates installer/barrelcfd.ico and installer/barrelcfd-256.png with no
 * dependencies: PNG chunks are written by hand and deflated with node:zlib.
 * Placeholder art — a suppressor cross-section — meant to be replaced by a real
 * asset before release. Run: npm run icon
 */
import { deflateSync } from 'node:zlib';
import { mkdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const OUT = path.resolve('installer');
const SIZES = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256];
const SS = 4;

const BG_TOP = [12, 24, 38];
const BG_BOT = [24, 54, 84];
const STEEL = [206, 218, 228];
const SHADE = [120, 140, 158];
const BORE = [8, 16, 26];
const HOT = [244, 146, 62];

const lerp = (a, b, t) => a + (b - a) * t;
const mix = (a, b, t) => [lerp(a[0], b[0], t), lerp(a[1], b[1], t), lerp(a[2], b[2], t)];

function sdRoundRect(x, y, cx, cy, hw, hh, r) {
  const qx = Math.abs(x - cx) - (hw - r);
  const qy = Math.abs(y - cy) - (hh - r);
  return Math.min(Math.max(qx, qy), 0) + Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) - r;
}

function sdCapsule(x, y, ax, ay, bx, by, r) {
  const dx = bx - ax, dy = by - ay;
  const t = Math.max(0, Math.min(1, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)));
  return Math.hypot(x - (ax + dx * t), y - (ay + dy * t)) - r;
}

function colorAt(x, y) {
  if (sdRoundRect(x, y, 0.5, 0.5, 0.455, 0.455, 0.19) > 0) return [0, 0, 0, 0];

  let c = mix(BG_TOP, BG_BOT, Math.min(1, Math.max(0, y)));

  if (sdCapsule(x, y, 0.30, 0.5, 0.70, 0.5, 0.19) <= 0) c = mix(STEEL, SHADE, Math.abs(y - 0.5) * 2.1);
  for (const px of [0.385, 0.525, 0.665]) {
    if (sdRoundRect(x, y, px, 0.5, 0.021, 0.145, 0.018) <= 0) c = mix(c, SHADE, 0.55);
  }
  if (sdCapsule(x, y, 0.10, 0.5, 0.90, 0.5, 0.062) <= 0) c = BORE;
  if (Math.hypot(x - 0.145, y - 0.5) < 0.085) c = mix(c, HOT, 0.85);
  if (Math.hypot(x - 0.865, y - 0.5) < 0.05) c = mix(c, HOT, 0.45);

  return [c[0], c[1], c[2], 255];
}

function render(size) {
  const big = size * SS;
  const buf = Buffer.alloc(size * size * 4);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      let r = 0, g = 0, b = 0, a = 0;
      for (let sy = 0; sy < SS; sy++) {
        for (let sx = 0; sx < SS; sx++) {
          const p = colorAt((x * SS + sx + 0.5) / big, (y * SS + sy + 0.5) / big);
          r += p[0] * p[3]; g += p[1] * p[3]; b += p[2] * p[3]; a += p[3];
        }
      }
      const n = SS * SS;
      const i = (y * size + x) * 4;
      buf[i + 3] = Math.round(a / n);
      if (a > 0) {
        buf[i] = Math.round(r / a);
        buf[i + 1] = Math.round(g / a);
        buf[i + 2] = Math.round(b / a);
      }
    }
  }
  return buf;
}

const TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (const byte of buf) c = TABLE[(c ^ byte) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function chunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type, 'latin1'), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(body));
  return Buffer.concat([len, body, crc]);
}

function png(rgba, w, h) {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(w, 0);
  ihdr.writeUInt32BE(h, 4);
  ihdr[8] = 8;
  ihdr[9] = 6;
  const stride = w * 4 + 1;
  const raw = Buffer.alloc(stride * h);
  for (let y = 0; y < h; y++) rgba.copy(raw, y * stride + 1, y * w * 4, (y + 1) * w * 4);
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(raw, { level: 9 })),
    chunk('IEND', Buffer.alloc(0)),
  ]);
}

mkdirSync(OUT, { recursive: true });

const images = SIZES.map((s) => ({ size: s, data: png(render(s), s, s) }));

const header = Buffer.alloc(6);
header.writeUInt16LE(0, 0);
header.writeUInt16LE(1, 2);
header.writeUInt16LE(images.length, 4);

let offset = 6 + images.length * 16;
const entries = [];
for (const img of images) {
  const e = Buffer.alloc(16);
  e[0] = img.size === 256 ? 0 : img.size;
  e[1] = img.size === 256 ? 0 : img.size;
  e.writeUInt16LE(1, 4);
  e.writeUInt16LE(32, 6);
  e.writeUInt32LE(img.data.length, 8);
  e.writeUInt32LE(offset, 12);
  offset += img.data.length;
  entries.push(e);
}

writeFileSync(path.join(OUT, 'barrelcfd.ico'), Buffer.concat([header, ...entries, ...images.map(i => i.data)]));
writeFileSync(path.join(OUT, 'barrelcfd-256.png'), images[images.length - 1].data);

console.log(`wrote installer/barrelcfd.ico (${SIZES.join(', ')}) and installer/barrelcfd-256.png`);
