// Night Mist Clock — live time, date, weather + a Pokémon. Blends with the Night Mist wallpaper.
// Medium widget recommended. Weather via Open-Meteo (no key). Parameter = a Pokémon name (default pikachu).
const BASE = "https://raw.githubusercontent.com/hhowell116/gif-widget/main/pokemon-icons/";
const mon = (args.widgetParameter || "pikachu").trim().toLowerCase();
const FALLBACK = { latitude: 40.7128, longitude: -74.0060 };

function nightBg(w){const g=new LinearGradient();g.colors=[new Color("#3a2f5e"),new Color("#1c1636"),new Color("#0b0816")];g.locations=[0,0.55,1];g.startPoint=new Point(0,0);g.endPoint=new Point(1,1);w.backgroundGradient=g;}
const wmo = (c) => { if (c===0) return ["Clear","☀️"]; if (c<=2) return ["Partly cloudy","⛅"]; if (c<=3) return ["Cloudy","☁️"]; if (c<=48) return ["Fog","🌫️"]; if (c<=67) return ["Rain","🌧️"]; if (c<=77) return ["Snow","🌨️"]; if (c<=82) return ["Showers","🌦️"]; if (c<=99) return ["Storm","⛈️"]; return ["—","•"]; };

let loc = FALLBACK; try { Location.setAccuracyToThreeKilometers(); loc = await Location.current(); } catch (e) {}
let temp = null, desc = "", emoji = "";
try {
  const u = `https://api.open-meteo.com/v1/forecast?latitude=${loc.latitude}&longitude=${loc.longitude}&current=temperature_2m,weather_code&temperature_unit=fahrenheit`;
  const j = await new Request(u).loadJSON();
  temp = Math.round(j.current.temperature_2m); [desc, emoji] = wmo(j.current.weather_code);
} catch (e) {}

let img = null; try { img = await new Request(BASE + mon + ".png").loadImage(); } catch (e) {}

const w = new ListWidget(); nightBg(w); w.setPadding(16, 18, 16, 18);
const row = w.addStack(); row.centerAlignContent();
const left = row.addStack(); left.layoutVertically();
const t = left.addDate(new Date()); t.applyTimeStyle(); t.font = Font.boldRoundedSystemFont(42); t.textColor = new Color("#ffffff");
const d = left.addDate(new Date()); d.applyDateStyle(); d.font = Font.mediumSystemFont(13); d.textColor = new Color("#c9c0e6");
left.addSpacer(8);
if (temp != null) { const wx = left.addText(`${emoji} ${temp}° · ${desc}`); wx.font = Font.systemFont(13); wx.textColor = new Color("#b7afd0"); }
else { const wx = left.addText("Weather unavailable"); wx.font = Font.systemFont(12); wx.textColor = new Color("#8a82a3"); }
row.addSpacer();
if (img) { const im = row.addImage(img); im.imageSize = new Size(86, 86); }
w.refreshAfterDate = new Date(Date.now() + 15 * 60e3);
if (config.runsInWidget) Script.setWidget(w); else await w.presentMedium();
Script.complete();
