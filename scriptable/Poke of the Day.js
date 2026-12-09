// Pokémon of the Day — rotates through your favourites, new one each day. Night Mist theme.
// Small or medium widget. Pulls art from your hosted icon set + type from PokéAPI.
const BASE = "https://raw.githubusercontent.com/hhowell116/gif-widget/main/pokemon-icons/";
const MONS = ["bulbasaur","charmander","squirtle","charizard","blastoise","venusaur","pikachu","ninetales","psyduck","abra","gastly","gengar","haunter","cubone","gyarados-shiny","ditto","eevee","mewtwo","mew","snorlax","totodile","umbreon","espeon","tyranitar","lugia","mudkip","flygon","altaria","zangoose","banette","absol","salamence","metagross","latias","latios","kyogre","groudon","rayquaza","deoxys","turtwig","chimchar","piplup","bidoof","shinx","drifloon","mismagius","gible","garchomp","riolu","lucario","dialga","palkia","giratina","darkrai","arceus","krookodile","litwick","axew","haxorus","hydreigon","reshiram","zekrom","greninja","froakie","fennekin","pancham","tyrunt","tyrantrum","mimikyu","lunala","necrozma","corviknight","dragapult","zacian","zamazenta","fuecoco","fidough","armarouge","ceruledge","tinkaton","annihilape","gholdengo","gimmighoul","roaring-moon","chi-yu"];

function nightBg(w){const g=new LinearGradient();g.colors=[new Color("#342a57"),new Color("#1c1636"),new Color("#0b0816")];g.locations=[0,0.55,1];g.startPoint=new Point(0,0);g.endPoint=new Point(0,1);w.backgroundGradient=g;}
const cap = (s) => s.replace(/-/g," ").replace(/\b\w/g,(c)=>c.toUpperCase());

const day = Math.floor((Date.now() - new Date(new Date().getFullYear(),0,0)) / 864e5);
const name = MONS[day % MONS.length];

let img = null, types = "";
try { img = await new Request(BASE + name + ".png").loadImage(); } catch (e) {}
try {
  const api = name === "gyarados-shiny" ? "gyarados" : name;
  const j = await new Request("https://pokeapi.co/api/v2/pokemon/" + api).loadJSON();
  types = j.types.map((t) => cap(t.type.name)).join(" · ");
} catch (e) {}

const w = new ListWidget(); nightBg(w); w.setPadding(12, 12, 12, 12);
const h = w.addText("POKÉMON OF THE DAY"); h.font = Font.semiboldSystemFont(9); h.textColor = new Color("#a99fce"); h.centerAlignText();
w.addSpacer(4);
if (img) { const im = w.addImage(img); im.imageSize = new Size(96, 96); im.centerAlignImage(); }
w.addSpacer(4);
const nm = w.addText(cap(name === "gyarados-shiny" ? "Shiny Gyarados" : name)); nm.font = Font.boldRoundedSystemFont(16); nm.textColor = new Color("#f0ecf8"); nm.centerAlignText();
if (types) { const ty = w.addText(types); ty.font = Font.systemFont(11); ty.textColor = new Color("#b7afd0"); ty.centerAlignText(); }
w.refreshAfterDate = new Date(Date.now() + 60 * 60e3);
if (config.runsInWidget) Script.setWidget(w); else await w.presentSmall();
Script.complete();
