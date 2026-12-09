// Pokémon of the Day — a RANDOM Pokémon from the whole National Dex (like pokefarm.com/potd).
// Same pick all day, changes daily. Night Mist theme. Small/medium widget. Data: PokéAPI (no key).
const DEX_MAX = 1025; // national dex count; 404s are retried

function nightBg(w){const g=new LinearGradient();g.colors=[new Color("#342a57"),new Color("#1c1636"),new Color("#0b0816")];g.locations=[0,0.55,1];g.startPoint=new Point(0,0);g.endPoint=new Point(0,1);w.backgroundGradient=g;}
const cap = (s) => s.replace(/-/g," ").replace(/\b\w/g,(c)=>c.toUpperCase());

// deterministic per-day seed -> same Pokémon for the whole day
const now = new Date();
const daySeed = Math.floor((now - new Date(now.getFullYear(), 0, 0)) / 864e5) + now.getFullYear() * 1000;
function rng(seed) { let s = seed % 2147483647; if (s <= 0) s += 2147483646; return () => (s = (s * 16807) % 2147483647) / 2147483647; }
const rand = rng(daySeed);

async function fetchMon() {
  for (let i = 0; i < 6; i++) {
    const id = Math.floor(rand() * DEX_MAX) + 1;
    try {
      const j = await new Request("https://pokeapi.co/api/v2/pokemon/" + id).loadJSON();
      const art = j.sprites.other["official-artwork"].front_default || j.sprites.front_default;
      if (!art) continue;
      return { name: j.name, types: j.types.map((t) => cap(t.type.name)).join(" · "), art, num: j.id };
    } catch (e) { /* 404 -> try another */ }
  }
  return null;
}

const w = new ListWidget(); nightBg(w); w.setPadding(12, 12, 12, 12);
const mon = await fetchMon();
const h = w.addText("POKÉMON OF THE DAY"); h.font = Font.semiboldSystemFont(9); h.textColor = new Color("#a99fce"); h.centerAlignText();
w.addSpacer(4);
if (mon) {
  let img = null; try { img = await new Request(mon.art).loadImage(); } catch (e) {}
  if (img) { const im = w.addImage(img); im.imageSize = new Size(100, 100); im.centerAlignImage(); }
  w.addSpacer(3);
  const nm = w.addText(cap(mon.name)); nm.font = Font.boldRoundedSystemFont(16); nm.textColor = new Color("#f0ecf8"); nm.centerAlignText();
  const ty = w.addText(`#${String(mon.num).padStart(4,"0")} · ${mon.types}`); ty.font = Font.systemFont(11); ty.textColor = new Color("#b7afd0"); ty.centerAlignText();
} else {
  w.addSpacer(10);
  const e = w.addText("No connection"); e.font = Font.systemFont(12); e.textColor = new Color("#8a82a3"); e.centerAlignText();
}
// refresh after midnight so a new Pokémon appears the next day
const mid = new Date(); mid.setHours(24, 1, 0, 0);
w.refreshAfterDate = mid;
if (config.runsInWidget) Script.setWidget(w); else await w.presentSmall();
Script.complete();
