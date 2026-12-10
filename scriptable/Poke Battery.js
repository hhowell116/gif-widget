// Pokéball Battery — battery level as a filling Pokéball. Night Mist theme. Small widget.
// Hardened: always renders, never blanks.
function nightBg(w){const g=new LinearGradient();g.colors=[new Color("#342a57"),new Color("#1c1636"),new Color("#0b0816")];g.locations=[0,0.55,1];g.startPoint=new Point(0,0);g.endPoint=new Point(0,1);w.backgroundGradient=g;}

function ball(level){
  const S = 200, dc = new DrawContext();
  dc.size = new Size(S, S); dc.opaque = false; dc.respectScreenScale = true;
  const cx = S/2, cy = S/2, R = 80;
  dc.setFillColor(new Color("#eceaf6")); dc.fillEllipse(new Rect(cx-R, cy-R, 2*R, 2*R));         // white base
  dc.setFillColor(new Color("#2b2440")); dc.fill(new Rect(cx-R, cy-R, 2*R, R));                   // top dome
  const fillH = Math.max(0, Math.min(1, level)) * (2*R);                                          // battery fill
  dc.setFillColor(new Color("#d9545f")); dc.fill(new Rect(cx-R, cy+R-fillH, 2*R, fillH));
  // re-cap the circle edges by stroking a thick ring in bg-ish? keep simple: band + outline
  dc.setFillColor(new Color("#0c0a14")); dc.fill(new Rect(cx-R, cy-7, 2*R, 14));                  // band
  dc.setStrokeColor(new Color("#0c0a14")); dc.setLineWidth(7); dc.strokeEllipse(new Rect(cx-R, cy-R, 2*R, 2*R));
  dc.setFillColor(new Color("#0c0a14")); dc.fillEllipse(new Rect(cx-26, cy-26, 52, 52));          // button ring
  dc.setFillColor(new Color("#f3eefc")); dc.fillEllipse(new Rect(cx-18, cy-18, 36, 36));
  return dc.getImage();
}

const w = new ListWidget();
nightBg(w);
w.setPadding(12, 12, 12, 12);
try {
  const lvl = (typeof Device !== "undefined" && Device.batteryLevel) ? Device.batteryLevel() : 0.5;
  const charging = Device.isCharging && Device.isCharging();
  try { const im = w.addImage(ball(lvl)); im.imageSize = new Size(104, 104); im.centerAlignImage(); } catch (e) {}
  w.addSpacer(6);
  const pct = w.addText(Math.round(lvl * 100) + "%" + (charging ? " ⚡" : ""));
  pct.font = Font.boldRoundedSystemFont(22); pct.textColor = new Color("#f0ecf8"); pct.centerAlignText();
} catch (e) {
  const t = w.addText("🔋"); t.font = Font.systemFont(40); t.centerAlignText();
}
w.refreshAfterDate = new Date(Date.now() + 10 * 60e3);
Script.setWidget(w);
if (!config.runsInWidget) await w.presentSmall();
Script.complete();
