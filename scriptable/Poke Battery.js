// Pokéball Battery — battery level as a filling Pokéball. Night Mist theme.
// Small widget. Add a Scriptable widget, pick this script.
const BG1 = "#342a57", BG2 = "#0b0816", RED = "#d9545f", INK = "#0c0a14", WHITE = "#f3eefc";

function nightBg(w) {
  const g = new LinearGradient();
  g.colors = [new Color(BG1), new Color("#1c1636"), new Color(BG2)];
  g.locations = [0, 0.55, 1]; g.startPoint = new Point(0, 0); g.endPoint = new Point(0, 1);
  w.backgroundGradient = g;
}

function ball(level, charging) {
  const S = 300, dc = new DrawContext();
  dc.size = new Size(S, S); dc.opaque = false; dc.respectScreenScale = true;
  const cx = S / 2, cy = S / 2, R = 120;
  // soft glow
  dc.setFillColor(new Color("#e9e3ff", 0.10)); dc.fillEllipse(new Rect(cx - R - 24, cy - R - 24, 2 * R + 48, 2 * R + 48));
  // base white
  dc.setFillColor(new Color(WHITE)); dc.fillEllipse(new Rect(cx - R, cy - R, 2 * R, 2 * R));
  // top dark dome
  dc.setFillColor(new Color("#2b2440"));
  const top = new Path(); top.addRect(new Rect(cx - R, cy - R, 2 * R, R)); dc.addPath(top); dc.fillPath();
  // battery fill (from bottom up) in red, clipped-ish by drawing a rect of height level*2R over lower area
  const fillH = Math.max(0, Math.min(1, level)) * (2 * R);
  dc.setFillColor(new Color(RED, 0.92));
  dc.fillRect(new Rect(cx - R, cy + R - fillH, 2 * R, fillH));
  // re-mask to circle: draw 4 corner cover using background? simpler: redraw ring
  // band
  dc.setFillColor(new Color(INK)); dc.fillRect(new Rect(cx - R, cy - 14, 2 * R, 28));
  // outline
  dc.setStrokeColor(new Color(INK)); dc.setLineWidth(10);
  dc.strokeEllipse(new Rect(cx - R, cy - R, 2 * R, 2 * R));
  // button
  dc.setFillColor(new Color(INK)); dc.fillEllipse(new Rect(cx - 42, cy - 42, 84, 84));
  dc.setFillColor(new Color(WHITE)); dc.fillEllipse(new Rect(cx - 30, cy - 30, 60, 60));
  dc.setStrokeColor(new Color(INK)); dc.setLineWidth(8); dc.strokeEllipse(new Rect(cx - 30, cy - 30, 60, 60));
  return dc.getImage();
}

const w = new ListWidget();
nightBg(w);
w.setPadding(12, 12, 12, 12);
const lvl = Device.batteryLevel();
const img = w.addImage(ball(lvl, Device.isCharging()));
img.imageSize = new Size(110, 110); img.centerAlignImage();
w.addSpacer(6);
const pct = w.addText(Math.round(lvl * 100) + "%" + (Device.isCharging() ? " ⚡" : ""));
pct.font = Font.boldRoundedSystemFont(22); pct.textColor = new Color("#f0ecf8"); pct.centerAlignText();
w.refreshAfterDate = new Date(Date.now() + 10 * 60e3);
if (config.runsInWidget) Script.setWidget(w); else await w.presentSmall();
Script.complete();
