// Pixel Art Scene - a little pixel landscape that follows the real weather and time of day:
// sun, moon and stars, clouds, rain or snow, and lit windows after dark.
// Sizes: small, medium, large, extraLarge.
// Parameter: theme[,c]   (theme tints the house roof; ",c" = Celsius in the caption).
// Needs: Location (falls back to FALLBACK_LOC; if weather fails it just draws a clear scene). Redraws on refresh (~20 min).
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
const loc = await getLoc();
const wx = await getWeather(loc);
const kind = wx ? wxKind(wx.current.weather_code).kind : "clear";
const st = sunTimes(wx);
const hrs = now.getHours() + now.getMinutes() / 60;
const sr = st[0].getHours() + st[0].getMinutes() / 60, ss = st[1].getHours() + st[1].getMinutes() / 60;
const isDay = hrs >= sr && hrs <= ss;
const dusk = Math.abs(hrs - sr) < 0.9 || Math.abs(hrs - ss) < 0.9;
const GW = FAMILY === "small" ? 48 : 90;
const ps = CW / GW, GH = Math.ceil(CH / ps);
const c = newCtx();
const px = function (x, y, w, h, color) { rect(c, Math.floor(x) * ps, Math.floor(y) * ps, Math.ceil(w) * ps + 0.6, Math.ceil(h) * ps + 0.6, col(color)); };
const dayB = ["#4aa3e8", "#5db0ee", "#7cc0f2", "#9fd0f6", "#c0e0fa"], nightB = ["#070a24", "#0b0f2e", "#10163f", "#171f52", "#1f2a63"], duskB = ["#3a3a7a", "#8a4a8a", "#d9709a", "#ff9a7a", "#ffc08a"];
let bands = isDay ? (dusk ? duskB : dayB) : nightB;
if (kind === "rain" || kind === "snow" || kind === "fog") bands = bands.map(function (b) { return mixHex(b, "#6a727c", isDay ? 0.5 : 0.25); });
const horizon = Math.floor(GH * 0.7);
for (let y = 0; y < horizon; y++) px(0, y, GW, 1, bands[Math.min(bands.length - 1, Math.floor(y / horizon * bands.length))]);
const r = rng(hashStr(now.toDateString()));
// sun / moon on an arc
let p = isDay ? (hrs - sr) / (ss - sr) : ((hrs >= ss ? hrs - ss : hrs + 24 - ss) / (24 - (ss - sr)));
p = Math.min(1, Math.max(0, p));
const bx = GW * (0.12 + 0.76 * p), by = horizon * 0.9 - Math.sin(Math.PI * p) * horizon * 0.75;
function disc(cx, cy, rr, color) { for (let y = -rr; y <= rr; y++) for (let x = -rr; x <= rr; x++) if (x * x + y * y <= rr * rr + 1) px(cx + x, cy + y, 1, 1, color); }
if (!isDay) for (let i = 0; i < GW * 0.6; i++) { const sx = r() * GW, sy = r() * horizon * 0.8; px(sx, sy, 1, 1, r() < 0.2 ? "#ffffff" : "#8c96d0"); }
const hideBody = kind === "rain" || kind === "snow";
if (!hideBody) {
  if (isDay) disc(bx, by, Math.round(GW * 0.045), dusk ? "#ff8a3a" : "#ffe27a");
  else { disc(bx, by, Math.round(GW * 0.04), "#f1ecd0"); disc(bx + 2, by - 1, Math.round(GW * 0.03), bands[2]); }
}
// clouds
const nCl = kind === "clear" ? 2 : 5;
const cloudC = isDay ? (kind === "rain" || kind === "snow" ? "#9aa3ad" : "#ffffff") : "#3a4268";
for (let i = 0; i < nCl; i++) {
  const cx = r() * GW, cy = 3 + r() * horizon * 0.4, wd = 10 + r() * 10;
  px(cx, cy, wd, 3, cloudC); px(cx + 3, cy - 2, wd * 0.5, 2, cloudC); px(cx - 2, cy + 1, wd + 4, 2, cloudC);
}
// hills + ground
const snow = kind === "snow";
const groundC = snow ? "#e8f0f8" : (isDay ? "#4a9a3a" : "#16341f");
const hillC = snow ? "#d4e0ec" : (isDay ? "#5fb04a" : "#1d4a2a");
for (let x = 0; x < GW; x++) { const hh = Math.round(2 + 2.2 * Math.sin(x / 9) + 1.5 * Math.sin(x / 4 + 2)); px(x, horizon - hh, 1, hh + 1, hillC); }
px(0, horizon, GW, GH - horizon, groundC);
px(0, horizon + 2, GW, 1, mixHex(groundC, "#000000", 0.12));
// house
const hx = Math.floor(GW * 0.55), hw = Math.max(14, Math.floor(GW * 0.2)), hh2 = Math.floor(hw * 0.6), hy = horizon + 3 - hh2;
const lit = !isDay;
px(hx, hy, hw, hh2, isDay ? "#d9c8a8" : "#5a4a44");
for (let i = 0; i < Math.ceil(hw / 2) + 1; i++) px(hx - 1 + i, hy - 1 - i, hw + 2 - 2 * i, 1, THEME_NAME === "ink" ? "#6a3a3a" : mixHex(THEME.accent, "#3a1a1a", 0.3));
px(hx + hw / 2 - 1, hy + hh2 - 4, 3, 4, "#3a2417");
const winC = lit ? "#ffd84a" : "#9fd0f6";
px(hx + 2, hy + 2, 3, 3, winC); px(hx + hw - 5, hy + 2, 3, 3, winC);
if (lit) { px(hx + 1, hy + 1, 5, 5, mixHex("#ffd84a", "#5a4a44", 0.7)); px(hx + 2, hy + 2, 3, 3, "#ffd84a"); px(hx + hw - 5, hy + 2, 3, 3, "#ffd84a"); }
px(hx + hw - 4, hy - 4, 2, 4, "#6a4a3a");
// tree
const tx = Math.floor(GW * 0.22), ty = horizon + 3;
px(tx, ty - 5, 2, 5, "#5a3a22");
const leaf = snow ? "#dfe9f2" : (isDay ? "#2f8a3a" : "#0f3a1c");
px(tx - 3, ty - 11, 8, 6, leaf); px(tx - 2, ty - 14, 6, 4, leaf); px(tx - 1, ty - 16, 4, 3, leaf);
// precipitation
const rp = rng(Date.now() & 0xffffff);
if (kind === "rain") for (let i = 0; i < GW * 1.2; i++) { const x = rp() * GW, y = rp() * GH; px(x, y, 1, 2, "#8fb8ff"); }
if (snow) for (let i = 0; i < GW * 1.1; i++) px(rp() * GW, rp() * GH, 1, 1, "#ffffff");
if (kind === "fog") for (let i = 0; i < 6; i++) px(rp() * GW * 0.6, horizon - 6 + rp() * 12, 20 + rp() * 20, 2, "#ffffff");
// caption
const cap = wx ? Math.round(wx.current.temperature_2m) + "°" + (UNIT_C ? "C" : "F") + " " + wxKind(wx.current.weather_code).label.toUpperCase() : "NO WEATHER";
const hr12 = now.getHours() % 12 || 12;
rect(c, 0, CH - 18 * U, CW, 18 * U, col("#000000", 0.45));
text(c, cap + "   " + hr12 + ":" + pad2(now.getMinutes()) + (now.getHours() >= 12 ? "PM" : "AM"), 8 * U, CH - 16 * U, CW - 16 * U, 14 * U, 10 * U, col("#ffffff"), "left", Font.boldMonospacedSystemFont(10 * U));

const w = newWidget(0);
w.backgroundImage = c.getImage();
await finish(w, 20);
