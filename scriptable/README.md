# Scriptable widgets

22 widgets, one `.js` file each. Every file is standalone (theme + helpers are pasted at the top of each).

## Install
1. Install **Scriptable** from the App Store.
2. In Scriptable tap **+**, paste the whole contents of one `.js` file, tap the title at the top and name it (e.g. `Flip Clock`). Repeat per widget.
3. Home screen: long-press, **+**, Scriptable, pick a size, Add. Long-press the widget, **Edit Widget**: Script = your script, **Parameter** = theme.
4. Tap the play button inside Scriptable to preview (change `PREVIEW` near the top to `small`, `medium` or `large`). The first run asks for Location, Calendar or Photos permission where needed.

## Themes and Parameter
Parameter format is `theme[,option,option]`. Themes: `berserk` (default), `gojo`, `kaneki`, `drift`, `ink`.
Examples: `gojo` / `drift,c` / `berserk,amber`. Edit `FALLBACK_LOC` at the top of a script if location is denied.
Widgets stretch to fit, so unfolded (bigger) widgets stay sharp and scale up. Sizes: S = small, M = medium, L = large.

| Script | Sizes | Extra Parameter options | Live ticking | Needs |
|---|---|---|---|---|
| Flip Clock | S M L | `24` | seconds counter | none |
| Neon Clock | S M L | none | yes (time) | none |
| Matrix Rain | S M L | `green` | yes (time) | none |
| Retro Terminal | S M L | `amber`, `c` | yes (time) | Location, Calendar (optional) |
| Glitch Clock | S M L | `24` | no (re-glitches each refresh) | none |
| Sun Arc | S M L | none | no | Location |
| Year in Dots | M L | none | no | none |
| Life in Weeks | L | `YYYY-MM-DD` birthdate (or edit `BIRTHDATE`) | no | none |
| Weather Hourly | S M L | `c` | no | Location |
| Moon Phase | S M L | none | no | Location (sun times) |
| ISS Tracker | M L | `km` | no | Location |
| Star Map | S M L | none | no | Location |
| Solar System | S M L | none | no | none |
| Generative Art | S M L | `live` (changes hourly) | no | none |
| Pixel Art Scene | S M L | `c` | no | Location |
| Progress Bars | S M L | `sun` (week starts Sunday) | no | none |
| Battery Stats | S M L | none | no | none (storage entered by hand) |
| Fun Fact | S M L | `history` (Wikipedia on-this-day) | no | none |
| Gas Prices | S M L | none | no | none (manual entry) |
| Music Launcher | S M | `spotify` / `applemusic` / `youtube` / `amazon` / `tidal` / `soundcloud` / `deezer` / a `://` link, then a label | no | none |
| Photo Frame | S M L | caption text | no | Photos, or an iCloud folder |
| Stats Card | S M L | none | no | none (manual / Shortcuts) |

## Live vs refreshed
iOS only lets widgets redraw every few minutes at best (each script sets `refreshAfterDate`, but iOS decides). Only text drawn as a Scriptable date (`applyTimeStyle` / `applyTimerStyle`) ticks by itself: the Neon Clock, Matrix Rain and Retro Terminal time, and the Flip Clock seconds counter (shown as minutes:seconds into the current minute). Flip Clock cards and the Glitch/Matrix/Generative visuals change when iOS next refreshes the widget.

## Notes and limits
- **Gas Prices** is manual: there is no free, reliable, key-less gas price API. Run it in Scriptable to add stations and prices.
- **Battery Stats** cannot read free storage (Scriptable has no API for it). Run it in the app and choose "Set storage".
- **Stats Card** cannot read Health or Screen Time. Enter numbers in-app, or send them from Shortcuts with "Run Script" and a JSON text input.
- **Music Launcher** is a launcher only; iOS does not expose "now playing".
- **Photo Frame** cannot open a named Photos album. Put photos in `iCloud Drive/Scriptable/WidgetPhotos`, or it uses your most recent photos.
- **ISS Tracker** "closest approach" is estimated from 10-minute samples, so it is approximate.
- **Solar System** orbit rings are evenly spaced, not to scale; angles are real.
- Data sources: Open-Meteo (weather, sunrise/sunset), api.wheretheiss.at (ISS), uselessfacts.jsph.pl and Wikipedia (facts). All free, no keys. Failures fall back to cached data or a built-in default.
- These were syntax-checked with `node --check` but not run on a device. If one errors, the Scriptable console message plus script name is enough to fix it.
- The five `LAYOUT - ...` approved notes are home-screen layouts, not widgets, and are not part of this folder.
