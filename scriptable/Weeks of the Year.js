// Weeks of the Year — current week + a 52-dot grid showing the year's progress. Night Mist theme.
// Fully offline (no network/location) so it never blanks. Small or medium widget.
function nightBg(w){const g=new LinearGradient();g.colors=[new Color("#342a57"),new Color("#1c1636"),new Color("#0b0816")];g.locations=[0,0.55,1];g.startPoint=new Point(0,0);g.endPoint=new Point(0,1);w.backgroundGradient=g;}

const now = new Date();
const start = new Date(now.getFullYear(), 0, 1);
const dayOfYear = Math.floor((now - start) / 864e5) + 1;
const TOTAL = 52;
const week = Math.max(1, Math.min(TOTAL, Math.ceil(dayOfYear / 7)));
const pct = Math.round((dayOfYear / (isLeap(now.getFullYear()) ? 366 : 365)) * 100);
function isLeap(y){return (y%4===0 && y%100!==0) || y%400===0;}

function dots(current) {
  const cols = 13, rows = 4, pad = 10, gap = 16, r = 12;
  const W = pad*2 + cols*(2*r) + (cols-1)*(gap-2*r+2*r); // simple layout below instead
  const cell = 2*r + gap, cw = pad*2 + cols*cell - gap, ch = pad*2 + rows*cell - gap;
  const dc = new DrawContext(); dc.size = new Size(cw, ch); dc.opaque = false; dc.respectScreenScale = true;
  for (let i = 0; i < TOTAL; i++) {
    const c = i % cols, row = Math.floor(i / cols);
    const x = pad + c*cell, y = pad + row*cell;
    let col;
    if (i + 1 < current) col = new Color("#8a6fe0", 0.85);      // past weeks
    else if (i + 1 === current) col = new Color("#d9545f");     // current week (pokéball red)
    else col = new Color("#4a3f73", 0.5);                       // future
    dc.setFillColor(col); dc.fillEllipse(new Rect(x, y, 2*r, 2*r));
  }
  return { img: dc.getImage(), ratio: cw/ch };
}

const w = new ListWidget(); nightBg(w); w.setPadding(14, 16, 14, 16);
const h = w.addText("WEEK OF THE YEAR"); h.font = Font.semiboldSystemFont(9); h.textColor = new Color("#a99fce");
w.addSpacer(4);
const big = w.addStack(); big.bottomAlignContent();
const n = big.addText(String(week)); n.font = Font.boldRoundedSystemFont(40); n.textColor = new Color("#ffffff");
big.addSpacer(6);
const of = big.addText("of " + TOTAL); of.font = Font.mediumSystemFont(15); of.textColor = new Color("#b7afd0");
w.addSpacer(8);
try { const d = dots(week); const im = w.addImage(d.img); im.imageSize = new Size(300, 300 / d.ratio); } catch (e) {}
w.addSpacer(4);
const p = w.addText(pct + "% of " + now.getFullYear()); p.font = Font.systemFont(11); p.textColor = new Color("#b7afd0");
// refresh around next midnight
const mid = new Date(); mid.setHours(24, 1, 0, 0); w.refreshAfterDate = mid;
Script.setWidget(w);
if (!config.runsInWidget) await w.presentMedium();
Script.complete();
