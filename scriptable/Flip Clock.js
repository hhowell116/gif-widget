// Flip Clock - split-flap style digits with a live seconds counter.
// Sizes: small (HH / MM cards), medium, large, extraLarge.
// Parameter: theme[,24]   e.g. "berserk"  or  "gojo,24" for 24-hour time.
// Live: the "+m:ss" counter ticks by itself (WidgetDate timer). The cards redraw every refresh (~1 min).
// ===================== SHARED THEME + HELPERS (same block in every script) =====================
// Widget Parameter format:  theme[,option,option...]   e.g.  gojo   or   drift,c
const THEMES = {
  berserk: { bg: "#050505", bg2: "#1c0000", fg: "#f2e8e4", dim: "#7d5d57", accent: "#8b0000", accent2: "#ff6a1a" },
  gojo:    { bg: "#000000", bg2: "#0a0a2e", fg: "#ffffff", dim: "#8a90b8", accent: "#4f7bff", accent2: "#a65cff" },
  kaneki:  { bg: "#000000", bg2: "#1a0006", fg: "#ffffff", dim: "#8c7a7d", accent: "#dc143c", accent2: "#ff5a78" },
  drift:   { bg: "#070b2a", bg2: "#1d1056", fg: "#e8f6ff", dim: "#8088c4", accent: "#ff2e97", accent2: "#00e5ff" },
  ink:     { bg: "#f3eee3", bg2: "#e2dccb", fg: "#111111", dim: "#7a7468", accent: "#111111", accent2: "#555555" }
};
const PARAMS = (args.widgetParameter || "berserk").toString().split(",").map(function (s) { return s.trim(); });
const THEME_NAME = (PARAMS[0] || "berserk").toLowerCase();
const OPT = PARAMS.slice(1);
const THEME = THEMES[THEME_NAME] || THEMES.berserk;
const PREVIEW = "medium"; // size shown when you run the script inside Scriptable: small | medium | large
const FALLBACK_LOC = { latitude: 40.7128, longitude: -74.0060, name: "New York" }; // used if Location fails
const FAMILY = config.widgetFamily || PREVIEW;
const SIZES = { small: [170, 170], medium: [364, 170], large: [364, 382], extraLarge: [760, 382] };
const CW = (SIZES[FAMILY] || SIZES.medium)[0];
const CH = (SIZES[FAMILY] || SIZES.medium)[1];
const U = Math.min(CW, CH) / 170;
const FM = FileManager.local();

const col = function (hex, a) { return a == null ? new Color(hex) : new Color(hex, a); };
function mixHex(a, b, t) {
  const p = function (h) { return [1, 3, 5].map(function (i) { return parseInt(h.slice(i, i + 2), 16); }); };
  const A = p(a), B = p(b);
  return "#" + A.map(function (v, i) { return Math.round(v + (B[i] - v) * t).toString(16).padStart(2, "0"); }).join("");
}
const pad2 = function (n) { return String(n).padStart(2, "0"); };
const DAYS = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"];
const MONTHS = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"];
function dayOfYear(d) { return Math.floor((new Date(d.getFullYear(), d.getMonth(), d.getDate()) - new Date(d.getFullYear(), 0, 0)) / 86400000); }
function hashStr(s) { let h = 2166136261; for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619); } return h >>> 0; }
function rng(seed) { let a = seed >>> 0; return function () { a = (a + 0x6D2B79F5) >>> 0; let t = a; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; }

// ---- widget + drawing helpers ----
function newWidget(padding) {
  const w = new ListWidget();
  const g = new LinearGradient();
  g.colors = [col(THEME.bg), col(THEME.bg2)];
  g.locations = [0, 1];
  w.backgroundGradient = g;
  const p = padding == null ? 12 : padding;
  w.setPadding(p, p, p, p);
  return w;
}
function newCtx() { const c = new DrawContext(); c.size = new Size(CW, CH); c.opaque = false; c.respectScreenScale = true; return c; }
function rect(c, x, y, w, h, color, r) {
  c.setFillColor(color);
  if (r) { const p = new Path(); p.addRoundedRect(new Rect(x, y, w, h), r, r); c.addPath(p); c.fillPath(); }
  else c.fillRect(new Rect(x, y, w, h));
}
function dot(c, x, y, r, color) { c.setFillColor(color); c.fillEllipse(new Rect(x - r, y - r, 2 * r, 2 * r)); }
function ring(c, x, y, r, color, lw) { c.setStrokeColor(color); c.setLineWidth(lw || 1); c.strokeEllipse(new Rect(x - r, y - r, 2 * r, 2 * r)); }
function seg(c, x1, y1, x2, y2, color, lw) {
  const p = new Path(); p.move(new Point(x1, y1)); p.addLine(new Point(x2, y2));
  c.addPath(p); c.setStrokeColor(color); c.setLineWidth(lw || 1); c.strokePath();
}
function poly(c, pts, color, lw, fill) {
  if (pts.length < 2) return;
  const p = new Path(); p.move(new Point(pts[0][0], pts[0][1]));
  for (let i = 1; i < pts.length; i++) p.addLine(new Point(pts[i][0], pts[i][1]));
  if (fill) { p.closeSubpath(); c.addPath(p); c.setFillColor(color); c.fillPath(); }
  else { c.addPath(p); c.setStrokeColor(color); c.setLineWidth(lw || 1); c.strokePath(); }
}
function text(c, s, x, y, w, h, size, color, align, font) {
  c.setFont(font || Font.mediumSystemFont(size));
  c.setTextColor(color);
  if (align === "center") c.setTextAlignedCenter(); else if (align === "right") c.setTextAlignedRight(); else c.setTextAlignedLeft();
  c.drawTextInRect(String(s), new Rect(x, y, w, h));
}
function vgrad(c, top, bottom, y0, y1, n) { // vertical gradient from colour bands
  const steps = n || 40, h = (y1 - y0) / steps;
  for (let i = 0; i < steps; i++) rect(c, 0, y0 + i * h, CW, h + 1, col(mixHex(top, bottom, i / (steps - 1))));
}
function addTxt(parent, s, size, color, font) {
  const t = parent.addText(String(s));
  t.font = font || Font.mediumSystemFont(size);
  t.textColor = typeof color === "string" ? col(color) : color;
  return t;
}
async function finish(w, refreshMinutes) {
  if (refreshMinutes) w.refreshAfterDate = new Date(Date.now() + refreshMinutes * 60000);
  if (config.runsInWidget) Script.setWidget(w);
  else if (PREVIEW === "small") await w.presentSmall();
  else if (PREVIEW === "large") await w.presentLarge();
  else await w.presentMedium();
  Script.complete();
}

// ---- data helpers ----
function cachePath(n) { return FM.joinPath(FM.documentsDirectory(), "cache_" + n + ".json"); }
function readStore(n, def) { try { const p = cachePath(n); if (FM.fileExists(p)) return JSON.parse(FM.readString(p)); } catch (e) {} return def; }
function writeStore(n, obj) { try { FM.writeString(cachePath(n), JSON.stringify(obj)); } catch (e) {} }
async function getJSON(url, cacheName) { // network first, falls back to last good copy, then null
  try {
    const r = new Request(url); r.timeoutInterval = 12;
    const j = await r.loadJSON();
    if (cacheName) writeStore(cacheName, j);
    return j;
  } catch (e) { return cacheName ? readStore(cacheName, null) : null; }
}
async function getLoc() {
  try {
    Location.setAccuracyToThreeKilometers();
    const l = await Location.current();
    const o = { latitude: l.latitude, longitude: l.longitude, name: null };
    try { const g = await Location.reverseGeocode(l.latitude, l.longitude); if (g && g[0]) o.name = g[0].locality; } catch (e) {}
    writeStore("loc", o);
    return o;
  } catch (e) { return readStore("loc", FALLBACK_LOC); }
}
const UNIT_C = OPT.indexOf("c") >= 0;
async function getWeather(loc) { // Open-Meteo, no key
  const u = "https://api.open-meteo.com/v1/forecast?latitude=" + loc.latitude + "&longitude=" + loc.longitude +
    "&current=temperature_2m,weather_code,is_day&hourly=temperature_2m,precipitation_probability" +
    "&daily=sunrise,sunset&temperature_unit=" + (UNIT_C ? "celsius" : "fahrenheit") + "&timezone=auto&forecast_days=2";
  const j = await getJSON(u, "weather");
  return (j && j.current && j.hourly && j.daily) ? j : null;
}
function wxKind(code) {
  if (code === 0 || code === 1) return { label: "Clear", kind: "clear" };
  if (code === 2 || code === 3) return { label: "Cloudy", kind: "cloud" };
  if (code === 45 || code === 48) return { label: "Fog", kind: "fog" };
  if (code >= 51 && code <= 67) return { label: "Rain", kind: "rain" };
  if (code >= 71 && code <= 77) return { label: "Snow", kind: "snow" };
  if (code >= 80 && code <= 82) return { label: "Showers", kind: "rain" };
  if (code === 85 || code === 86) return { label: "Snow", kind: "snow" };
  if (code >= 95) return { label: "Storm", kind: "rain" };
  return { label: "Clear", kind: "clear" };
}
function sunTimes(wx) { // today's sunrise/sunset as Dates (fallback 6:30 / 18:30)
  const d = new Date();
  try { return [new Date(wx.daily.sunrise[0]), new Date(wx.daily.sunset[0])]; } catch (e) {}
  return [new Date(d.getFullYear(), d.getMonth(), d.getDate(), 6, 30), new Date(d.getFullYear(), d.getMonth(), d.getDate(), 18, 30)];
}
function moonPhase(d) { // 0..1 (0 new, .5 full), computed locally
  const syn = 29.530588853;
  const days = (d.getTime() - Date.UTC(2000, 0, 6, 18, 14)) / 86400000;
  return (((days % syn) + syn) % syn) / syn;
}
async function ask(title, msg, fields, okLabel) { // text-field form, returns array of strings or null
  const a = new Alert(); a.title = title; a.message = msg || "";
  fields.forEach(function (f) { a.addTextField(f.label, f.value == null ? "" : String(f.value)); });
  a.addAction(okLabel || "Save"); a.addCancelAction("Cancel");
  const i = await a.present();
  if (i < 0) return null;
  return fields.map(function (f, k) { return a.textFieldValue(k); });
}
// ===================== END SHARED BLOCK =====================


const now = new Date();
const is24 = OPT.indexOf("24") >= 0;
let hr = now.getHours();
if (!is24) hr = hr % 12 || 12;
const hs = is24 ? pad2(hr) : String(hr);
const ms = pad2(now.getMinutes());
const ampm = is24 ? "" : (now.getHours() >= 12 ? "PM" : "AM");

const c = newCtx();
const cardBase = mixHex(THEME.bg, THEME.fg, THEME_NAME === "ink" ? 0.85 : 0.13);
const digitCol = THEME_NAME === "ink" ? THEME.bg : THEME.fg;
const cards = (FAMILY === "small") ? [hs.padStart(2, "0"), ms] : [hs.padStart(2, "0")[0], hs.padStart(2, "0")[1], ms[0], ms[1]];
const gap = 6 * U, colonW = (FAMILY === "small") ? 0 : 14 * U;
const nSingle = cards.length;
let cw = (CW - 24 * U - gap * (nSingle - 1) - colonW) / nSingle;
let chh = Math.min(CH * 0.62, cw * 1.35);
if (FAMILY === "small") { chh = CH * 0.5; }
const totalW = cw * nSingle + gap * (nSingle - 1) + colonW;
let x = (CW - totalW) / 2;
const y = (CH - chh) / 2 - 8 * U;
const fs = chh * 0.78;
cards.forEach(function (d, i) {
  rect(c, x, y, cw, chh, col(cardBase), 8 * U);
  rect(c, x, y + chh / 2, cw, chh / 2, col(mixHex(cardBase, "#000000", 0.28)), 8 * U);
  rect(c, x, y + chh / 2 - 8 * U, cw, 8 * U, col(cardBase));
  text(c, d, x, y + chh / 2 - fs * 0.6, cw, fs * 1.2, fs, col(digitCol), "center", Font.heavySystemFont(fs));
  rect(c, x, y + chh / 2 - 1, cw, 2, col(THEME.bg));          // split line
  dot(c, x + 3, y + chh / 2, 2.5 * U, col(THEME.bg));         // hinges
  dot(c, x + cw - 3, y + chh / 2, 2.5 * U, col(THEME.bg));
  rect(c, x, y + chh - 3 * U, cw, 3 * U, col(i % 2 ? THEME.accent2 : THEME.accent, 0.8), 2); // accent lip
  x += cw + gap;
  if (FAMILY !== "small" && i === 1) {
    dot(c, x + colonW / 2 - gap / 2, y + chh * 0.35, 3 * U, col(THEME.accent2));
    dot(c, x + colonW / 2 - gap / 2, y + chh * 0.65, 3 * U, col(THEME.accent2));
    x += colonW;
  }
});
text(c, DAYS[now.getDay()] + " " + now.getDate() + " " + MONTHS[now.getMonth()] + (ampm ? "  " + ampm : ""), 12 * U, 8 * U, CW - 24 * U, 16 * U, 11 * U, col(THEME.dim), "left", Font.boldMonospacedSystemFont(11 * U));

const w = newWidget(0);
w.backgroundImage = c.getImage();
w.addSpacer();
const row = w.addStack();
row.layoutHorizontally();
row.addSpacer();
const lab = addTxt(row, "SEC ", 11, THEME.dim, Font.boldMonospacedSystemFont(11));
const minuteStart = new Date(now.getFullYear(), now.getMonth(), now.getDate(), now.getHours(), now.getMinutes(), 0);
const tm = row.addDate(minuteStart);
tm.applyTimerStyle();
tm.font = Font.boldMonospacedSystemFont(11);
tm.textColor = col(THEME.accent2);
row.addSpacer();
w.addSpacer(8);

await finish(w, 1);
