// Builds catalog.json (links only, no third-party media) from a folder of
// approved review items, plus downscaled layout mockups in catalog/layouts/.
//
// Usage: node tools/build-catalog.mjs <review-dir> [--no-fetch]
//
// Review item layout (Obsidian notes, frontmatter `status: "approved"` only):
//   Wallpaper <id>/item.md   Full image: <url>, Source page: <url>
//   Live <slug>/item.md      Source page: <motionbgs url>
//   GIF <slug>/item.md       Source page: <motionbgs url>
//   LAYOUT - <name>.md       steps; mockup LAYOUT - <name>.png (our own render)
//
// Video URLs are resolved from motionbgs pages (robots.txt allows them),
// at most one request every 1.5 s. Already resolved URLs are reused from the
// existing catalog.json unless the source page changed. --no-fetch skips the network.

import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const repo = join(dirname(fileURLToPath(import.meta.url)), "..");
const reviewDir = process.argv[2];
const noFetch = process.argv.includes("--no-fetch");
if (!reviewDir || !existsSync(reviewDir)) {
  console.error("usage: node tools/build-catalog.mjs <review-dir> [--no-fetch]");
  process.exit(2);
}

const RAW = "https://raw.githubusercontent.com/hhowell116/gif-widget/main";
const UA = "Mozilla/5.0 (compatible; gif-widget-catalog/1.0)";
const catalogPath = join(repo, "catalog.json");
const previous = existsSync(catalogPath) ? JSON.parse(readFileSync(catalogPath, "utf8")) : {};
const previousBySource = new Map(
  [...(previous.live ?? []), ...(previous.clips ?? [])].map((i) => [i.sourceURL, i])
);

// ---------- parsing ----------

function parseNote(path) {
  const text = readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  const m = text.match(/^---\n([\s\S]*?)\n---\n?([\s\S]*)$/);
  if (!m) return null;
  const front = {};
  for (const line of m[1].split("\n")) {
    const kv = line.match(/^(\w+):\s*"?(.*?)"?\s*$/);
    if (kv) front[kv[1]] = kv[2];
  }
  // Exact frontmatter line only; bodies say "If approved ..."
  const approved = m[1].split("\n").some((l) => l.trim() === 'status: "approved"');
  return { front, body: m[2], approved };
}

const field = (body, label) => body.match(new RegExp(`^${label}:\\s*(\\S+)`, "m"))?.[1] ?? null;
const size = (body) => {
  const m = body.match(/(\d{3,5})x(\d{3,5})/);
  return m ? { width: +m[1], height: +m[2] } : {};
};
/** "duo": wide art for iPhone Duo (the unfolded inner screen, 2670x1878, shows all of it); else "portrait". */
const kindOf = (front, width, height) =>
  front.kind === "duo" || (width && height && width / height >= 1.2) ? "duo" : "portrait";
const stripPrefix = (title, prefix) => title.replace(new RegExp(`^${prefix}\\s*-\\s*`, "i"), "").trim();
const slugify = (s) => s.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");

function approvedFolders(prefix) {
  return readdirSync(reviewDir, { withFileTypes: true })
    .filter((d) => d.isDirectory() && d.name.startsWith(prefix + " "))
    .map((d) => ({ name: d.name, slug: d.name.slice(prefix.length + 1), note: join(reviewDir, d.name, "item.md") }))
    .filter((d) => existsSync(d.note))
    .map((d) => ({ ...d, ...parseNote(d.note) }))
    .filter((d) => d.approved)
    .sort((a, b) => a.slug.localeCompare(b.slug));
}

// ---------- motionbgs ----------

let lastFetch = 0;
async function politeFetch(url, init = {}) {
  const wait = lastFetch + 1500 - Date.now();
  if (wait > 0) await new Promise((r) => setTimeout(r, wait));
  lastFetch = Date.now();
  return fetch(url, { ...init, headers: { "User-Agent": UA, ...(init.headers ?? {}) } });
}

/** { videoURL (full download), previewURL (small og:video), posterURL } */
async function resolveVideo(sourceURL) {
  const cached = previousBySource.get(sourceURL);
  if (cached?.videoURL && cached.videoWidth) {
    const { videoURL, previewURL, posterURL, videoWidth, videoHeight } = cached;
    return { videoURL, previewURL, posterURL, videoWidth, videoHeight };
  }
  if (noFetch) return {};
  const res = await politeFetch(sourceURL);
  if (!res.ok) throw new Error(`${sourceURL}: HTTP ${res.status}`);
  const html = await res.text();
  const abs = (u) => (u ? new URL(u, sourceURL).href : null);
  const previewURL = abs(html.match(/content="?([^"\s>]+\.mp4)"?\s+property="?og:video/)?.[1]);
  const posterURL = abs(html.match(/content="?([^"\s>]+\.jpg)"?\s+property="?og:image/)?.[1]);
  // Every download link with its size ("... 1920x1080 mp4 file"); take the largest.
  const links = [...html.matchAll(/href="?(\/dl\/[a-z0-9]+\/\d+)\/?"?[\s\S]*?(\d{3,4})x(\d{3,4}) mp4 file/g)]
    .map((m) => ({ path: m[1], width: +m[2], height: +m[3] }))
    .sort((a, b) => b.width * b.height - a.width * a.height);
  const best = links[0];
  const dl = best?.path ?? html.match(/href="?(\/dl\/[a-z0-9]+\/\d+)\/?"?/)?.[1];
  let videoURL = null;
  if (dl) {
    // /dl/<quality>/<id>/ serves the file directly (video/mp4)
    const url = abs(dl + "/");
    const head = await politeFetch(url, { method: "HEAD", redirect: "follow" });
    if (head.ok && (head.headers.get("content-type") ?? "").startsWith("video/")) videoURL = head.url || url;
  }
  return {
    videoURL: videoURL ?? previewURL,
    previewURL: previewURL ?? videoURL,
    posterURL,
    videoWidth: videoURL ? best?.width ?? null : null,
    videoHeight: videoURL ? best?.height ?? null : null,
  };
}

// ---------- images ----------

function downscalePng(src, dest, maxHeight) {
  if (process.platform === "darwin") {
    execFileSync("sips", ["--resampleHeight", String(maxHeight), src, "--out", dest], { stdio: "ignore" });
    return;
  }
  const q = (v) => `'${v.replace(/'/g, "''")}'`;
  const ps = `
Add-Type -AssemblyName System.Drawing
$src = [System.Drawing.Image]::FromFile(${q(src)})
$h = [Math]::Min(${maxHeight}, $src.Height)
$w = [int]($src.Width * $h / $src.Height)
$bmp = New-Object System.Drawing.Bitmap($w, $h)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$g.DrawImage($src, 0, 0, $w, $h)
$bmp.Save(${q(dest)}, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose(); $src.Dispose()`;
  execFileSync("pwsh", ["-NoProfile", "-Command", ps], { stdio: "inherit" });
}

// ---------- build ----------

const wallpapers = approvedFolders("Wallpaper").map((d) => ({
  id: d.slug,
  title: stripPrefix(d.front.title ?? d.slug, "WALLPAPER"),
  imageURL: field(d.body, "Full image"),
  // wallhaven: w.wallhaven.cc/full/xx/wallhaven-<id>.ext -> th.wallhaven.cc/small/xx/<id>.jpg
  thumbURL: field(d.body, "Full image")?.replace(
    /^https:\/\/w\.wallhaven\.cc\/full\/(\w+)\/wallhaven-(\w+)\.\w+$/,
    "https://th.wallhaven.cc/small/$1/$2.jpg"
  ) ?? null,
  sourceURL: field(d.body, "Source page"),
  ...size(d.body),
  kind: kindOf(d.front, size(d.body).width, size(d.body).height),
})).filter((w) => w.imageURL);

// Wide "unfold reveal" stills: `Duo <slug>/` (but not `Duo Live <slug>/`)
for (const d of approvedFolders("Duo").filter((d) => !/^Live /.test(d.slug))) {
  const imageURL = field(d.body, "Full image");
  if (!imageURL) continue;
  wallpapers.push({
    id: slugify("duo " + d.slug),
    title: stripPrefix(d.front.title ?? d.slug, "DUO"),
    imageURL,
    thumbURL: imageURL.replace(/^https:\/\/w\.wallhaven\.cc\/full\/(\w+)\/wallhaven-(\w+)\.\w+$/, "https://th.wallhaven.cc/small/$1/$2.jpg"),
    sourceURL: field(d.body, "Source page"),
    ...size(d.body),
    kind: "duo",
  });
}

async function videoItems(prefix, titlePrefix) {
  const out = [];
  for (const d of approvedFolders(prefix)) {
    const sourceURL = field(d.body, "Source page");
    if (!sourceURL) continue;
    let video = {};
    try {
      video = await resolveVideo(sourceURL);
    } catch (e) {
      console.warn(`warn: ${e.message}`);
    }
    // motionbgs serves the same wallpaper wide (desktop page, same id): used for Duo live wallpapers
    let wide = previousBySource.get(sourceURL)?.wide ?? null;
    if (!wide && !noFetch && /motionbgs\.com\/mobile\//.test(sourceURL)) {
      try {
        const w = await resolveVideo(sourceURL.replace("/mobile/", "/"));
        if (w.videoWidth && w.videoWidth > w.videoHeight) {
          wide = { videoURL: w.videoURL, videoWidth: w.videoWidth, videoHeight: w.videoHeight };
        }
      } catch (e) {
        console.warn(`warn: wide ${e.message}`);
      }
    }
    out.push({
      ...(wide ? { wide } : {}),
      id: slugify(d.slug),
      title: stripPrefix(d.front.title ?? d.slug, titlePrefix),
      sourceURL,
      ...video,
      ...size(d.body),
      kind: kindOf(d.front, video.videoWidth ?? size(d.body).width, video.videoHeight ?? size(d.body).height),
    });
  }
  return out;
}

const live = [...(await videoItems("Live", "LIVE WALLPAPER")), ...(await videoItems("Duo Live", "DUO LIVE")).map((v) => ({ ...v, kind: "duo", wide: v.wide ?? (v.videoURL ? { videoURL: v.videoURL, videoWidth: v.videoWidth, videoHeight: v.videoHeight } : null) }))];
const clips = await videoItems("GIF", "GIF");

const layoutDir = join(repo, "catalog", "layouts");
rmSync(layoutDir, { recursive: true, force: true });
mkdirSync(layoutDir, { recursive: true });
const layouts = [];
for (const name of readdirSync(reviewDir).filter((n) => /^LAYOUT - .*\.md$/.test(n)).sort()) {
  const note = parseNote(join(reviewDir, name));
  if (!note?.approved) continue;
  const base = name.replace(/\.md$/, "");
  const id = slugify(stripPrefix(base, "LAYOUT"));
  // Wallpaper folder is referenced as `.../Wallpapers/<name>-<wallhavenId>/`
  const wallpaperId = note.body.match(/Wallpapers\/[^`/]*?-([a-z0-9]{6})\//)?.[1] ?? null;
  const wallpaper = wallpapers.find((w) => w.id === wallpaperId);
  const steps = note.body
    .split("\n")
    .filter((l) => !/^!\[\[/.test(l) && !/^Guide:/.test(l))
    // Local folder paths mean nothing on the phone; name the catalog wallpaper instead
    .map((l) => l.replace(/`[^`]*Wallpapers\/[^`]*`/g, `"${wallpaper?.title ?? "see Wallpapers tab"}"`))
    .join("\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
  let imageURL = null;
  const png = join(reviewDir, base + ".png");
  if (existsSync(png)) {
    downscalePng(png, join(layoutDir, `${id}.png`), 800);
    imageURL = `${RAW}/catalog/layouts/${id}.png`;
  }
  layouts.push({ id, title: stripPrefix(note.front.title ?? base, "LAYOUT"), imageURL, wallpaperId: wallpaper ? wallpaperId : null, steps });
}

const catalog = { version: 1, generated: new Date().toISOString().slice(0, 10), wallpapers, live, clips, layouts };
writeFileSync(catalogPath, JSON.stringify(catalog, null, 2) + "\n");
console.log(`catalog.json: ${wallpapers.length} wallpapers, ${live.length} live, ${clips.length} clips, ${layouts.length} layouts`);
for (const v of [...live, ...clips]) if (!v.videoURL) console.warn(`warn: no video URL for ${v.id}`);
