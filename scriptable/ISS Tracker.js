// ISS Tracker - world map with the International Space Station's position right now, its path for the
// next ~90 minutes, your location, and the closest approach to you within that window.
// Sizes: medium and large recommended; small works (map only + one line).
// Parameter: theme[,km]   (distances in miles unless ",km").
// Needs: Location (falls back to FALLBACK_LOC). Data: api.wheretheiss.at (no key). Redraws on refresh (~10 min).
// Note: the "closest approach" is estimated from 10-minute samples, so treat it as approximate, not a pass predictor.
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


const KM = OPT.indexOf("km") >= 0;
const loc = await getLoc();
const now = Math.floor(Date.now() / 1000);
const cur = await getJSON("https://api.wheretheiss.at/v1/satellites/25544", "iss");
const ts = [];
for (let i = 0; i < 10; i++) ts.push(now + i * 600);
let track = await getJSON("https://api.wheretheiss.at/v1/satellites/25544/positions?units=kilometers&timestamps=" + ts.join(","), "isstrack");
if (!Array.isArray(track)) track = null;

const LAND = [
  [[-168,66],[-156,71],[-125,70],[-95,72],[-82,69],[-78,62],[-64,60],[-56,52],[-66,44],[-76,36],[-81,25],[-90,29],[-97,26],[-97,20],[-88,21],[-84,10],[-78,8],[-83,8],[-92,14],[-105,20],[-110,24],[-115,30],[-124,40],[-124,48],[-135,58],[-150,60],[-165,55]],
  [[-55,60],[-45,60],[-20,70],[-20,82],[-45,83],[-65,80],[-72,76]],
  [[-78,8],[-62,10],[-50,0],[-35,-6],[-40,-22],[-48,-28],[-58,-38],[-65,-42],[-68,-55],[-74,-50],[-72,-30],[-70,-18],[-81,-5]],
  [[-10,36],[-9,43],[-4,48],[2,51],[8,54],[9,58],[5,62],[14,68],[25,71],[40,68],[60,70],[80,73],[110,77],[140,72],[170,70],[180,66],[160,60],[155,52],[142,50],[135,43],[127,38],[122,31],[120,23],[108,21],[106,10],[100,13],[100,2],[98,8],[90,22],[80,15],[77,8],[72,20],[67,25],[57,25],[51,24],[56,17],[44,12],[36,22],[34,28],[35,33],[30,36],[26,40],[20,40],[14,45],[8,44],[3,43],[-5,36]],
  [[-17,21],[-6,36],[10,37],[32,31],[35,24],[43,12],[51,12],[40,-3],[40,-15],[35,-24],[32,-29],[20,-35],[17,-30],[12,-17],[13,-5],[9,4],[-8,4],[-17,14]],
  [[114,-22],[122,-18],[131,-12],[137,-12],[142,-11],[146,-19],[153,-26],[150,-37],[140,-38],[131,-31],[115,-34],[113,-26]],
  [[-180,-70],[-120,-74],[-60,-65],[0,-70],[60,-67],[120,-66],[180,-70],[180,-90],[-180,-90]],
  [[-5,50],[1,51],[-2,58],[-6,56]], [[130,32],[140,36],[142,44],[138,38]], [[44,-25],[50,-15],[48,-13],[44,-20]],
  [[109,1],[117,7],[119,0],[115,-4]], [[95,5],[106,-6],[102,-4]], [[172,-34],[178,-38],[174,-41],[168,-46],[170,-44]]
];
const c = newCtx();
rect(c, 0, 0, CW, CH, col(mixHex(THEME.bg, THEME.bg2, 0.4)));
const mx = function (lon) { return (lon + 180) / 360 * CW; };
const my = function (lat) { return (90 - lat) / 180 * CH; };
for (let lo = -150; lo <= 150; lo += 30) seg(c, mx(lo), 0, mx(lo), CH, col(THEME.dim, 0.18), 0.5);
for (let la = -60; la <= 60; la += 30) seg(c, 0, my(la), CW, my(la), col(THEME.dim, 0.18), 0.5);
const landC = THEME_NAME === "ink" ? col("#111111", 0.55) : col(mixHex(THEME.bg2, THEME.accent, 0.45), 0.85);
LAND.forEach(function (poly_) { poly(c, poly_.map(function (p) { return [mx(p[0]), my(p[1])]; }), landC, 1, true); });

function hav(a1, o1, a2, o2) { // km
  const r = Math.PI / 180, dA = (a2 - a1) * r, dO = (o2 - o1) * r;
  const h = Math.sin(dA / 2) * Math.sin(dA / 2) + Math.cos(a1 * r) * Math.cos(a2 * r) * Math.sin(dO / 2) * Math.sin(dO / 2);
  return 12742 * Math.asin(Math.min(1, Math.sqrt(h)));
}
let nearTxt = "";
if (track && track.length > 1) {
  let best = { d: 1e9, m: 0 };
  for (let i = 0; i < track.length - 1; i++) {
    const a = track[i], b = track[i + 1];
    let dlon = b.longitude - a.longitude;
    if (Math.abs(dlon) > 180) { // wrapped around the date line: don't draw across the map
      continue;
    }
    seg(c, mx(a.longitude), my(a.latitude), mx(b.longitude), my(b.latitude), col(THEME.accent2, 0.8), 1.5 * U);
  }
  for (let m = 0; m <= 90; m++) { // 1-minute interpolation between 10-minute samples
    const i = Math.min(track.length - 2, Math.floor(m / 10)), f = (m - i * 10) / 10;
    const a = track[i], b = track[i + 1];
    let dl = b.longitude - a.longitude; if (dl > 180) dl -= 360; if (dl < -180) dl += 360;
    const la = a.latitude + (b.latitude - a.latitude) * f;
    let lo = a.longitude + dl * f; if (lo > 180) lo -= 360; if (lo < -180) lo += 360;
    const d = hav(loc.latitude, loc.longitude, la, lo);
    if (d < best.d) best = { d: d, m: m };
  }
  const dist = KM ? Math.round(best.d) + " km" : Math.round(best.d * 0.621371) + " mi";
  nearTxt = "Closest in ~" + best.m + " min (" + dist + ")";
}
dot(c, mx(loc.longitude), my(loc.latitude), 3 * U, col(THEME.fg));
ring(c, mx(loc.longitude), my(loc.latitude), 6 * U, col(THEME.fg, 0.6), 1);
let head = "ISS position unavailable";
if (cur && typeof cur.latitude === "number") {
  const x = mx(cur.longitude), y = my(cur.latitude);
  for (let i = 4; i >= 1; i--) dot(c, x, y, 5 * U + i * 5 * U, col(THEME.accent, 0.12));
  dot(c, x, y, 5 * U, col(THEME.accent));
  ring(c, x, y, 9 * U, col(THEME.fg), 1.5);
  head = "ISS  " + Math.abs(cur.latitude).toFixed(1) + (cur.latitude >= 0 ? "N " : "S ") + Math.abs(cur.longitude).toFixed(1) + (cur.longitude >= 0 ? "E" : "W") + "  ·  " + (KM ? Math.round(cur.altitude) + " km" : Math.round(cur.altitude * 0.621371) + " mi") + " up";
  if (!nearTxt) nearTxt = "Distance to you: " + (KM ? Math.round(hav(loc.latitude, loc.longitude, cur.latitude, cur.longitude)) + " km" : Math.round(hav(loc.latitude, loc.longitude, cur.latitude, cur.longitude) * 0.621371) + " mi");
}
const bandH = (FAMILY === "small" ? 22 : 36) * U;
rect(c, 0, CH - bandH, CW, bandH, col(THEME.bg, 0.78));
text(c, head, 8 * U, CH - bandH + 3 * U, CW - 16 * U, 14 * U, (FAMILY === "small" ? 8 : 11) * U, col(THEME.fg), "left", Font.boldMonospacedSystemFont((FAMILY === "small" ? 8 : 11) * U));
if (FAMILY !== "small") text(c, nearTxt, 8 * U, CH - bandH + 19 * U, CW - 16 * U, 14 * U, 11 * U, col(THEME.accent2), "left", Font.mediumSystemFont(11 * U));

const w = newWidget(0);
w.backgroundImage = c.getImage();
await finish(w, 10);
