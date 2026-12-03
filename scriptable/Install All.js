// Install All: downloads every widget script from the gif-widget repo into Scriptable.
// Paste this one script into Scriptable, run it once, and all widgets appear in your script list.
// Run it again any time to update them.

const BASE = "https://raw.githubusercontent.com/hhowell116/gif-widget/main/scriptable/";
const API = "https://api.github.com/repos/hhowell116/gif-widget/contents/scriptable";

const fm = FileManager.iCloud().isFileStoredIniCloud(module.filename) ? FileManager.iCloud() : FileManager.local();
const dir = fm.documentsDirectory();

const list = await new Request(API).loadJSON();
const files = list.map((f) => f.name).filter((n) => n.endsWith(".js") && n !== "Install All.js");

let ok = 0, failed = [];
for (const name of files) {
  try {
    const code = await new Request(BASE + encodeURIComponent(name)).loadString();
    if (!code || code.startsWith("404")) throw new Error("not found");
    fm.writeString(fm.joinPath(dir, name), code);
    ok++;
  } catch (e) {
    failed.push(name);
  }
}

const a = new Alert();
a.title = "Widgets installed";
a.message = `${ok} of ${files.length} scripts saved.` + (failed.length ? `\nFailed: ${failed.join(", ")}` : "") +
  "\n\nAdd a Scriptable widget to your home screen, pick a script, and type a theme (berserk, gojo, kaneki, drift, ink) in Parameter.";
a.addAction("OK");
await a.present();
Script.complete();
