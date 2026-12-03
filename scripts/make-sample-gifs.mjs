// Generates the procedural sample GIFs in gifs/ (no dependencies, Node 18+).
// Usage: node scripts/make-sample-gifs.mjs
// The output is original work, released with this repo under the MIT licence.

import { writeFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const outDir = join(dirname(fileURLToPath(import.meta.url)), "..", "gifs");
mkdirSync(outDir, { recursive: true });

// ---------- minimal GIF89a encoder ----------

function lzw(indices, minCodeSize) {
  const clear = 1 << minCodeSize;
  const eoi = clear + 1;
  let codeSize = minCodeSize + 1;
  let next = eoi + 1;
  let dict = new Map();
  const bytes = [];
  let acc = 0;
  let nbits = 0;
  const write = (code) => {
    acc |= code << nbits;
    nbits += codeSize;
    while (nbits >= 8) {
      bytes.push(acc & 0xff);
      acc >>>= 8;
      nbits -= 8;
    }
  };
  write(clear);
  let prefix = indices[0];
  for (let i = 1; i < indices.length; i++) {
    const k = indices[i];
    const key = prefix * 256 + k;
    const hit = dict.get(key);
    if (hit !== undefined) {
      prefix = hit;
      continue;
    }
    write(prefix);
    if (next < 4096) {
      dict.set(key, next++);
      if (next > 1 << codeSize && codeSize < 12) codeSize++;
    } else {
      write(clear);
      dict = new Map();
      next = eoi + 1;
      codeSize = minCodeSize + 1;
    }
    prefix = k;
  }
  write(prefix);
  write(eoi);
  if (nbits > 0) bytes.push(acc & 0xff);
  return bytes;
}

function encodeGif(width, height, palette, frames, delayCs) {
  const out = [];
  const u16 = (v) => out.push(v & 0xff, (v >> 8) & 0xff);
  out.push(...Buffer.from("GIF89a"));
  u16(width);
  u16(height);
  out.push(0xf7, 0, 0); // global colour table, 256 entries
  for (let i = 0; i < 256; i++) {
    const [r, g, b] = palette[i] ?? [0, 0, 0];
    out.push(r, g, b);
  }
  // NETSCAPE2.0: loop forever
  out.push(0x21, 0xff, 0x0b, ...Buffer.from("NETSCAPE2.0"), 0x03, 0x01, 0, 0, 0);
  for (const frame of frames) {
    out.push(0x21, 0xf9, 0x04, 0x04); // graphic control: dispose = do not dispose
    u16(delayCs);
    out.push(0, 0);
    out.push(0x2c);
    u16(0);
    u16(0);
    u16(width);
    u16(height);
    out.push(0);
    out.push(8); // LZW minimum code size
    const data = lzw(frame, 8);
    for (let i = 0; i < data.length; i += 255) {
      const chunk = data.slice(i, i + 255);
      out.push(chunk.length, ...chunk);
    }
    out.push(0);
  }
  out.push(0x3b);
  return Buffer.from(out);
}

// ---------- palette helpers ----------

function hsv(h, s, v) {
  const i = Math.floor(h * 6);
  const f = h * 6 - i;
  const p = v * (1 - s);
  const q = v * (1 - f * s);
  const t = v * (1 - (1 - f) * s);
  const [r, g, b] = [
    [v, t, p], [q, v, p], [p, v, t], [p, q, v], [t, p, v], [v, p, q],
  ][((i % 6) + 6) % 6];
  return [Math.round(r * 255), Math.round(g * 255), Math.round(b * 255)];
}

const rainbow = Array.from({ length: 256 }, (_, i) => hsv(i / 256, 0.75, 1));

// ---------- samples ----------

function plasma() {
  const w = 600, h = 600, n = 24, k = 128 / 600; // drawn at 128 px scale
  const frames = [];
  for (let f = 0; f < n; f++) {
    const t = (f / n) * Math.PI * 2;
    const px = new Array(w * h);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const v =
          Math.sin((x * k) / 11 + t) +
          Math.sin((y * k) / 9 - t) +
          Math.sin(((x + y) * k) / 15 + t) +
          Math.sin(Math.hypot(x * k - 64, y * k - 64) / 8 - t);
        px[y * w + x] = Math.floor(((v + 4) / 8) * 31.99) * 8;
      }
    }
    frames.push(px);
  }
  return encodeGif(w, h, rainbow, frames, 6);
}

function orbit() {
  const w = 600, h = 600, n = 30, k = 600 / 160;
  const palette = [[12, 14, 32]];
  for (let i = 1; i < 256; i++) palette.push(hsv(i / 255, 0.8, 1));
  const dots = 6;
  const frames = [];
  for (let f = 0; f < n; f++) {
    const px = new Array(w * h).fill(0);
    for (let d = 0; d < dots; d++) {
      const ring = (22 + d * 9) * k;
      const turns = d % 2 === 0 ? 1 : -1;
      const a = (f / n) * Math.PI * 2 * turns + (d * Math.PI) / 3;
      const cx = w / 2 + Math.cos(a) * ring;
      const cy = h / 2 + Math.sin(a) * ring;
      const colour = 1 + Math.floor((d / dots) * 254);
      for (let y = Math.floor(cy - 8 * k); y <= cy + 8 * k; y++) {
        for (let x = Math.floor(cx - 8 * k); x <= cx + 8 * k; x++) {
          if (x < 0 || y < 0 || x >= w || y >= h) continue;
          if (Math.hypot(x - cx, y - cy) <= 7 * k) px[y * w + x] = colour;
        }
      }
    }
    frames.push(px);
  }
  return encodeGif(w, h, palette, frames, 5);
}

function waves() {
  // 16:9 so aspect-fill cropping can be seen on the small (square) widget
  const w = 800, h = 450, n = 20, k = 450 / 126;
  const frames = [];
  for (let f = 0; f < n; f++) {
    const t = (f / n) * Math.PI * 2;
    const px = new Array(w * h);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const wave = Math.sin((x / w) * Math.PI * 4 + t) * 18 * k;
        px[y * w + x] = (Math.floor((y + wave) / (8 * k) + (f / n) * 8) % 32 + 32) % 32 * 8;
      }
    }
    frames.push(px);
  }
  return encodeGif(w, h, rainbow, frames, 7);
}

for (const [name, make] of Object.entries({ plasma, orbit, waves })) {
  const buf = make();
  writeFileSync(join(outDir, `${name}.gif`), buf);
  console.log(`${name}.gif ${buf.length} bytes`);
}
