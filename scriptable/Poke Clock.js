// Night Mist Clock — time, date, weather + a Pokémon. Blends with Night Mist. Medium widget.
// Hardened: builds the widget first and always renders; weather/location/image are best-effort with timeouts.
// Parameter = a Pokémon name (default pikachu).
const BASE = "https://raw.githubusercontent.com/hhowell116/gif-widget/main/pokemon-icons/";
const mon = ((args.widgetParameter || "pikachu") + "").trim().toLowerCase();
const FALLBACK = { latitude: 40.7128, longitude: -74.0060 };

function nightBg(w){const g=new LinearGradient();g.colors=[new Color("#3a2f5e"),new Color("#1c1636"),new Color("#0b0816")];g.locations=[0,0.55,1];g.startPoint=new Point(0,0);g.endPoint=new Point(1,1);w.backgroundGradient=g;}
const wmo = (c) => { if (c===0) return ["Clear","☀️"]; if (c<=2) return ["Partly cloudy","⛅"]; if (c<=3) return ["Cloudy","☁️"]; if (c<=48) return ["Fog","🌫️"]; if (c<=67) return ["Rain","🌧️"]; if (c<=77) return ["Snow","🌨️"]; if (c<=82) return ["Showers","🌦️"]; if (c<=99) return ["Storm","⛈️"]; return ["",""]; };
const timeout = (p, ms) => Promise.race([p, new Promise((_, rej) => Timer.schedule(ms, false, () => rej(new Error("timeout"))))]);

// ---- build the widget UI immediately (no awaits yet) ----
const w = new ListWidget(); nightBg(w); w.setPadding(16, 18, 16, 18);
const row = w.addStack(); row.centerAlignContent();
const left = row.addStack(); left.layoutVertically();
const t = left.addDate(new Date()); t.applyTimeStyle(); t.font = Font.boldRoundedSystemFont(42); t.textColor = new Color("#ffffff");
const d = left.addDate(new Date()); d.applyDateStyle(); d.font = Font.mediumSystemFont(13); d.textColor = new Color("#c9c0e6");
left.addSpacer(8);
const wxText = left.addText("…"); wxText.font = Font.systemFont(13); wxText.textColor = new Color("#b7afd0");
row.addSpacer();
const imgStack = row.addStack();

// ---- best-effort weather (won't block rendering; short timeouts) ----
try {
  let loc = FALLBACK;
  try { Location.setAccuracyToThreeKilometers(); loc = await timeout(Location.current(), 3000); } catch (e) { loc = FALLBACK; }
  const u = `https://api.open-meteo.com/v1/forecast?latitude=${loc.latitude}&longitude=${loc.longitude}&current=temperature_2m,weather_code&temperature_unit=fahrenheit`;
  const j = await timeout(new Request(u).loadJSON(), 4000);
  const [desc, emoji] = wmo(j.current.weather_code);
  wxText.text = `${emoji} ${Math.round(j.current.temperature_2m)}° · ${desc}`;
} catch (e) { wxText.text = ""; }

// ---- best-effort Pokémon image ----
try { const img = await timeout(new Request(BASE + mon + ".png").loadImage(), 4000); const im = imgStack.addImage(img); im.imageSize = new Size(86, 86); } catch (e) {}

w.refreshAfterDate = new Date(Date.now() + 15 * 60e3);
Script.setWidget(w);
if (!config.runsInWidget) await w.presentMedium();
Script.complete();
