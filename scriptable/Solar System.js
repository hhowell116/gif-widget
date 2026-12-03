// Solar System - the eight planets at their real angular positions around the Sun for today's date.
// Orbit rings are evenly spaced (not to scale) so all planets fit. Best as Large; small/medium work.
// Sizes: small, medium, large, extraLarge.
// Parameter: theme
// No network or permissions: positions come from approximate Keplerian elements (accurate to ~1 degree 1800-2050).
// Redraws on refresh (~6 hours), planets creep along over days and weeks.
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
const T = ((now.getTime() / 86400000 + 2440587.5) - 2451545.0) / 36525;
// name, colour, size, a, a', e, e', L, L', varpi, varpi'   (JPL approximate elements, J2000 + rates per century)
const P = [
  ["Mercury", "#b8b8b8", 2.2, 0.38709927, 0.00000037, 0.20563593, 0.00001906, 252.25032350, 149472.67411175, 77.45779628, 0.16047689],
  ["Venus", "#e8cda0", 3.4, 0.72333566, 0.00000390, 0.00677672, -0.00004107, 181.97909950, 58517.81538729, 131.60246718, 0.00268329],
  ["Earth", "#4a90e2", 3.6, 1.00000261, 0.00000562, 0.01671123, -0.00004392, 100.46457166, 35999.37244981, 102.93768193, 0.32327364],
  ["Mars", "#d9573a", 2.8, 1.52371034, 0.00001847, 0.09339410, 0.00007882, -4.55343205, 19140.30268499, -23.94362959, 0.44441088],
  ["Jupiter", "#d8b68a", 7, 5.20288700, -0.00011607, 0.04838624, -0.00013253, 34.39644051, 3034.74612775, 14.72847983, 0.21252668],
  ["Saturn", "#e6d29a", 6, 9.53667594, -0.00125060, 0.05386179, -0.00050991, 49.95424423, 1222.49362201, 92.59887831, -0.41897216],
  ["Uranus", "#7fe0e8", 4.4, 19.18916464, -0.00196176, 0.04725744, -0.00004397, 313.23810451, 428.48202785, 170.95427630, 0.40805281],
  ["Neptune", "#4a64e8", 4.4, 30.06992276, 0.00026291, 0.00859048, 0.00005105, -55.12002969, 218.45945325, 44.96476227, -0.32241464]
];
const rad = Math.PI / 180;
function helioAngle(p) { // heliocentric longitude (radians) in the ecliptic plane
  const e = p[5] + p[6] * T, L = p[7] + p[8] * T, vp = p[9] + p[10] * T;
  let M = (((L - vp) % 360) + 540) % 360 - 180; M *= rad;
  let E = M; for (let i = 0; i < 8; i++) E = M + e * Math.sin(E);
  const nu = 2 * Math.atan2(Math.sqrt(1 + e) * Math.sin(E / 2), Math.sqrt(1 - e) * Math.cos(E / 2));
  return nu + vp * rad;
}
const c = newCtx();
rect(c, 0, 0, CW, CH, col(THEME.bg));
const rs = rng(11);
for (let i = 0; i < 60; i++) dot(c, rs() * CW, rs() * CH, (0.3 + rs() * 0.7) * U, col(THEME.fg, 0.15 + rs() * 0.4));
const cx = CW / 2, cy = CH / 2;
const R = Math.min(CW, CH) / 2 - 6 * U;
const big = FAMILY === "large" || FAMILY === "extraLarge";
for (let i = 4; i >= 1; i--) dot(c, cx, cy, 7 * U + i * 4 * U, col(THEME.accent2, 0.1));
dot(c, cx, cy, 6.5 * U, col(mixHex(THEME.accent2, "#ffe27a", 0.5)));
P.forEach(function (p, i) {
  const r = R * (0.17 + 0.83 * (i + 1) / 8);
  ring(c, cx, cy, r, col(THEME.dim, 0.35), 0.7);
  const a = helioAngle(p);
  const x = cx + r * Math.cos(a), y = cy - r * Math.sin(a); // counter-clockwise seen from north
  const sz = p[2] * U * (big ? 1.2 : 0.9);
  if (p[0] === "Earth") { ring(c, x, y, sz + 3 * U, col(THEME.fg, 0.8), 1); }
  dot(c, x, y, sz, col(p[1]));
  if (p[0] === "Saturn") { c.setStrokeColor(col("#e6d29a", 0.7)); c.setLineWidth(1); c.strokeEllipse(new Rect(x - sz * 1.9, y - sz * 0.6, sz * 3.8, sz * 1.2)); }
  if (big) text(c, p[0], x + sz + 2 * U, y - 5 * U, 50 * U, 10 * U, 8 * U, col(THEME.dim), "left", Font.mediumSystemFont(8 * U));
});
const d = now;
text(c, d.getFullYear() + "-" + pad2(d.getMonth() + 1) + "-" + pad2(d.getDate()), 8 * U, 6 * U, 90 * U, 12 * U, 10 * U, col(THEME.dim), "left", Font.boldMonospacedSystemFont(10 * U));

const w = newWidget(0);
w.backgroundImage = c.getImage();
await finish(w, 360);
