// Star Map - the bright stars and main constellations above your location right now, on a dark circle.
// North is up, East is left (as when you look up at the sky). Sizes: small, medium, large, extraLarge.
// Parameter: theme
// Needs: Location (falls back to FALLBACK_LOC). Computed locally from a built-in catalogue of ~60 bright stars,
// no network. Redraws on refresh (~15 min).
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


const loc = await getLoc();
const now = new Date();
// [name, RA hours, Dec degrees, magnitude]
const STARS = {
  Sirius: [6.752, -16.716, -1.46], Canopus: [6.399, -52.696, -0.74], Arcturus: [14.261, 19.182, -0.05], Vega: [18.616, 38.784, 0.03],
  Capella: [5.278, 45.998, 0.08], Rigel: [5.242, -8.202, 0.13], Procyon: [7.655, 5.225, 0.34], Betelgeuse: [5.919, 7.407, 0.5],
  Altair: [19.846, 8.868, 0.77], Aldebaran: [4.599, 16.509, 0.85], Antares: [16.490, -26.432, 1.06], Spica: [13.420, -11.161, 0.98],
  Pollux: [7.755, 28.026, 1.14], Fomalhaut: [22.961, -29.622, 1.16], Deneb: [20.690, 45.280, 1.25], Regulus: [10.139, 11.967, 1.35],
  Castor: [7.577, 31.889, 1.58], Bellatrix: [5.419, 6.350, 1.64], Elnath: [5.438, 28.608, 1.65], Alnilam: [5.604, -1.202, 1.7],
  Alnitak: [5.679, -1.943, 1.77], Mintaka: [5.533, -0.299, 2.23], Saiph: [5.796, -9.670, 2.06], Polaris: [2.530, 89.264, 2.0],
  Dubhe: [11.062, 61.751, 1.79], Merak: [11.031, 56.382, 2.37], Phecda: [11.897, 53.695, 2.44], Megrez: [12.257, 57.033, 3.31],
  Alioth: [12.900, 55.960, 1.77], Mizar: [13.399, 54.925, 2.27], Alkaid: [13.792, 49.313, 1.86], Schedar: [0.675, 56.537, 2.24],
  Caph: [0.153, 59.150, 2.27], GammaCas: [0.945, 60.717, 2.47], Ruchbah: [1.430, 60.235, 2.68], Segin: [1.907, 63.670, 3.37],
  Acrux: [12.443, -63.099, 0.76], Mimosa: [12.795, -59.689, 1.25], Gacrux: [12.519, -57.113, 1.64], Imai: [12.252, -58.749, 2.8],
  Sadr: [20.370, 40.257, 2.2], Albireo: [19.512, 27.960, 3.1], EpsCyg: [20.770, 33.970, 2.5], DelCyg: [19.750, 45.131, 2.9],
  Shaula: [17.560, -37.104, 1.6], Sargas: [17.622, -42.998, 1.87], Dschubba: [16.005, -22.622, 2.3], Graffias: [16.090, -19.805, 2.6],
  Hamal: [2.120, 23.462, 2.0], Mirfak: [3.405, 49.861, 1.8], Alphard: [9.460, -8.659, 2.0], Denebola: [11.818, 14.572, 2.1],
  Kochab: [14.845, 74.156, 2.1], Rasalhague: [17.582, 12.560, 2.1], Alpheratz: [0.140, 29.091, 2.06]
};
const CONS = {
  Orion: [["Betelgeuse", "Alnitak"], ["Alnitak", "Alnilam"], ["Alnilam", "Mintaka"], ["Mintaka", "Bellatrix"], ["Bellatrix", "Betelgeuse"], ["Alnitak", "Saiph"], ["Saiph", "Rigel"], ["Rigel", "Mintaka"]],
  "Big Dipper": [["Dubhe", "Merak"], ["Merak", "Phecda"], ["Phecda", "Megrez"], ["Megrez", "Dubhe"], ["Megrez", "Alioth"], ["Alioth", "Mizar"], ["Mizar", "Alkaid"]],
  Cassiopeia: [["Caph", "Schedar"], ["Schedar", "GammaCas"], ["GammaCas", "Ruchbah"], ["Ruchbah", "Segin"]],
  Crux: [["Acrux", "Gacrux"], ["Mimosa", "Imai"]],
  Cygnus: [["Deneb", "Sadr"], ["Sadr", "Albireo"], ["DelCyg", "Sadr"], ["Sadr", "EpsCyg"]],
  Scorpius: [["Graffias", "Dschubba"], ["Dschubba", "Antares"], ["Antares", "Sargas"], ["Sargas", "Shaula"]],
  Leo: [["Regulus", "Denebola"]], Gemini: [["Castor", "Pollux"]],
  "Summer Triangle": [["Vega", "Altair"], ["Altair", "Deneb"], ["Deneb", "Vega"]]
};
const rad = Math.PI / 180;
const jd = now.getTime() / 86400000 + 2440587.5;
const gmst = (280.46061837 + 360.98564736629 * (jd - 2451545.0)) % 360;
const lst = (((gmst + loc.longitude) % 360) + 360) % 360;
const phi = loc.latitude * rad;
function project(name, cx, cy, R) {
  const s = STARS[name];
  const ha = (lst - s[0] * 15) * rad, dec = s[1] * rad;
  const sinAlt = Math.sin(dec) * Math.sin(phi) + Math.cos(dec) * Math.cos(phi) * Math.cos(ha);
  const alt = Math.asin(Math.max(-1, Math.min(1, sinAlt)));
  if (alt < 0) return null;
  let cosA = (Math.sin(dec) - sinAlt * Math.sin(phi)) / (Math.cos(alt) * Math.cos(phi) || 1e-9);
  cosA = Math.max(-1, Math.min(1, cosA));
  let az = Math.acos(cosA);
  if (Math.sin(ha) > 0) az = 2 * Math.PI - az;
  const r = (1 - alt / (Math.PI / 2)) * R;
  return [cx - r * Math.sin(az), cy - r * Math.cos(az)];
}
const c = newCtx();
rect(c, 0, 0, CW, CH, col(THEME.bg));
const R = Math.min(CW, CH) / 2 - 10 * U;
const cx = CW / 2, cy = CH / 2 + (FAMILY === "small" ? 0 : 3 * U);
dot(c, cx, cy, R, col(mixHex("#02030a", THEME.bg2, 0.5)));
ring(c, cx, cy, R, col(THEME.accent2, 0.8), 1.5 * U);
ring(c, cx, cy, R * 0.66, col(THEME.dim, 0.2), 0.5);
ring(c, cx, cy, R * 0.33, col(THEME.dim, 0.2), 0.5);
const lf = Font.boldSystemFont(9 * U);
text(c, "N", cx - 8 * U, cy - R - 1 * U, 16 * U, 11 * U, 9 * U, col(THEME.accent2), "center", lf);
text(c, "S", cx - 8 * U, cy + R - 9 * U, 16 * U, 11 * U, 9 * U, col(THEME.dim), "center", lf);
text(c, "E", cx - R + 2 * U, cy - 5 * U, 12 * U, 11 * U, 9 * U, col(THEME.dim), "left", lf);
text(c, "W", cx + R - 14 * U, cy - 5 * U, 12 * U, 11 * U, 9 * U, col(THEME.dim), "right", lf);
const pos = {};
Object.keys(STARS).forEach(function (n) { pos[n] = project(n, cx, cy, R * 0.97); });
const small = FAMILY === "small";
Object.keys(CONS).forEach(function (cn) {
  let sx = 0, sy = 0, k = 0;
  CONS[cn].forEach(function (pr) {
    const a = pos[pr[0]], b = pos[pr[1]];
    if (a && b) { seg(c, a[0], a[1], b[0], b[1], col(THEME.accent2, 0.45), 0.8 * U); sx += a[0] + b[0]; sy += a[1] + b[1]; k += 2; }
  });
  if (k >= 4 && !small) text(c, cn, sx / k - 40 * U, sy / k + 6 * U, 80 * U, 10 * U, 7.5 * U, col(THEME.dim), "center", Font.mediumSystemFont(7.5 * U));
});
Object.keys(STARS).forEach(function (n) {
  const p = pos[n]; if (!p) return;
  const r = Math.max(0.7, (3.4 - STARS[n][2]) * 0.6) * U;
  dot(c, p[0], p[1], r * 2.2, col(THEME.fg, 0.12));
  dot(c, p[0], p[1], r, col(n === "Betelgeuse" || n === "Antares" ? "#ff9a7a" : THEME.fg));
});
const hh = now.getHours();
text(c, (hh % 12 || 12) + ":" + pad2(now.getMinutes()) + (hh >= 12 ? "pm" : "am"), 8 * U, 6 * U, 70 * U, 12 * U, 10 * U, col(THEME.dim), "left", Font.boldMonospacedSystemFont(10 * U));
if (!small) text(c, Math.abs(loc.latitude).toFixed(1) + (loc.latitude >= 0 ? "N" : "S") + " " + Math.abs(loc.longitude).toFixed(1) + (loc.longitude >= 0 ? "E" : "W"), CW - 108 * U, 6 * U, 100 * U, 12 * U, 10 * U, col(THEME.dim), "right", Font.boldMonospacedSystemFont(10 * U));

const w = newWidget(0);
w.backgroundImage = c.getImage();
await finish(w, 15);
