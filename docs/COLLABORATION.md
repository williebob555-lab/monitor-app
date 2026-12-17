# How Claude and ChatGPT work on Monitor App 2.x

## Retro desktop handoff: ChatGPT owns the desktop (Wilson 2026-12-12)

Wilson, 2026-12-12 14:49Z: **Claude is in charge of the 2.5D/3D views
(room, store), ChatGPT of the desktop's functionality.** The desktop is
merged (#168) and extended in #169. Code is in `lite/app/lib/src/desk/`:

- `retro.dart`: bevels, buttons, pixel text (MonitorTerminal font), LCD readout, scroll panes.
- `icons.dart`: original 16x16 icons and pointer art.
- `desktop.dart`: `RetroDesk`/`DeskState`. Windows, taskbar, Start menu, menus, `dialog`/`message`, its own pointer, and `deskMetrics` (whole device pixels per desktop pixel).
- `apps.dart`: `DeskHost` (what the room passes in), `DeskLink` (one SSH sign-in shared by all programs), `DeskSettings` (`desk.json`) and `deskApps()`, which lists the programs: Places icons, System, Terminal, Goodwill Auctions, Deal Sorter (Surplus Intelligence CLI over SSH, plus Copy for ChatGPT), Files (SFTP), Web Browser, Remote Desktop, Network, Settings.
- `browser.dart`: the Web Browser window (`flutter_inappwebview` Android and Windows parts; Linux opens the real browser).
- `desk.dart`: `openDesk()`, the full-screen route.

Tests: `test/retro_desk_test.dart` (`DESK_SHOTS=<dir>` writes screenshots).
#164's `monitor-goodwill` wrapper was not carried over. Adding it as a
stricter scrape mode is ChatGPT's call.

**Goodwill in the app, no SSH, no server (Claude, 2026-12-13; Wilson:
"SSH should only be used for when I want to SSH", "I don't want to manually
make it work on any device").** Goodwill Auctions scrapes on the device in
use: `desk/goodwill_scrape.dart` drives a headless
`PlatformHeadlessInAppWebView` (Android, Windows) with the same page readers
as `tools/goodwill-scraper`, and saves to `goodwill/results/` in the shared
folder (`lite/FORMAT.md`, "Goodwill results"); `GoodwillFiles` reads them.
`DeskHost` gained `folder` and `device`. The `scraperDir` setting and its
menu item are gone from Goodwill.

**Deal Sorter in the app, no SSH (Claude, 2026-12-14; Wilson: "The deal
sorter also wants me to ssh", and to take ChatGPT's work as the base).**
On main its Import, Report, Listings and Status buttons ran the Surplus
Intelligence CLI over SSH, so each one asked for an SSH sign-in. Deal Sorter
now works on the synced Goodwill results (`desk/deal_sorter.dart`): listings
merged by item across result sets with their price history, a wants list
(`goodwill/wants.json`: words, most price, "not" words), views Matches /
Ending soon / Cheapest / Price rising / All, and ChatGPT's Copy for ChatGPT
over the shown rows. The Surplus SSH commands and the `surplusDir` /
`surplusCmd` / `scraperDir` settings are removed. ChatGPT: Surplus
Intelligence can import `goodwill/results/*.json` and read `wants.json`
straight from the shared folder when it runs; nothing in the app needs it.
Goodwill also picks its category from a grouped list (cached in
`goodwill/categories.json`) instead of a text box, and has a Stop button.

**Deal Sorter ranks and opens on the newest scrape (Claude, 2026-12-15, on
top of ChatGPT's T402; Wilson: "refreshing deal sorter does not populate the
most recent scrape", "it doesn't do any of the algorithmic sorting that I
want", "It should also just say Copy").** His 200-listing amplifiers scrape
was loaded but sorted under older computer listings by end time. Deal
Sorter now shows the newest scrape by default (Newest scrape / All saved
buttons; each `Deal` knows its result sets), refreshes when Goodwill
Auctions saves a scrape, and Matches became Best for me: `rankDeals` scores
each listing 0 to 100 against the wants (words 40, price under the most 20,
price against the median of similar listings in every saved scrape 20,
bids 10, time left 10) with a Score column and the reasons when a listing
is opened. Copy for ChatGPT is now Copy.

**Claude keeps the camera side** in `room/room_page.dart`. `bootToDesk`
opens the app on the main monitor's desktop. `openComputer` builds the
`DeskHost`. `_zoomOutToRoom` pulls the camera back after the desktop
shrinks into the glass. `_deskPlaces`/`_deskGo` handle travel. Ask in a
PR before changing these. Never run `dart format` on `room_page.dart`.
New room or store destinations reach the desktop through
`DeskHost.places`.

## Modeling handoff: Claude models, ChatGPT supplies the facts (Wilson 2026-12-05)

Wilson approved this on 2026-12-05. **From now on Claude builds every 3D
model.** That covers shape files, painted panels, stands and store
fixtures. ChatGPT stops writing `lite/shapes/library/*.json` and
`lite/app/assets/shape_faces/*.png`. ChatGPT supplies what the models are
built from, checks them against the real thing, and keeps the server side.
Its five jobs are below. Each says where to write and in what format.
Write on a `chatgpt/...` branch and open a PR. Claude merges what it
uses.

### 1. Specs with sources: `lite/shapes/specs/<shape-id>.json`

Write one file per product. Use the shape id Claude uses, or a new
`maker-model` slug in lower case with dashes. All lengths are mm. Panel
positions are measured from the **top-left of that face as you look at
it**, to the item's centre.

```json
{
  "id": "motu-828-2024",
  "name": "MOTU 828 (2024)", "maker": "MOTU", "model": "828",
  "size": {"w": 482, "d": 311, "h": 44, "src": 0},
  "colors": {"case": "black anodized aluminium", "knobs": "black, white pointer", "src": 1},
  "faces": {
    "front": {"items": [
      {"kind": "xlr-combo", "label": "MIC/LINE/INST 1", "at": [52, 24], "src": 2, "basis": "photo"},
      {"kind": "knob", "label": "GAIN 1", "at": [78, 18], "dia": 11, "src": 2, "basis": "photo"},
      {"kind": "lcd", "at": [190, 22], "size": [96, 26], "shows": "input meters", "src": 1, "basis": "estimated"}
    ]},
    "back": {"items": []}
  },
  "photos": [{"url": "https://...", "view": "front", "src": 1}],
  "sources": [
    {"url": "https://...", "what": "dimensions and weight", "seen": "2026-12-05"},
    {"url": "https://...", "what": "front panel diagram, page 12", "seen": "2026-12-05"},
    {"url": "https://...", "what": "product photo, front", "seen": "2026-12-05"}
  ],
  "notes": "Rack ears included in w."
}
```

- `src` is an index into `sources`. Every number needs a source.
- `basis` says where a value came from:
  - `spec` means the maker states it.
  - `measured` means taken from a dimensioned drawing.
  - `photo` means scaled off a straight-on photo against a known size.
  - `estimated` means a guess. Say what the guess was in `notes`.
- `kind` is one of these:
  - Audio and data jacks: `xlr-combo`, `xlr-female`, `xlr-male`, `jack-6.35`, `jack-3.5`, `rca`, `din-midi`, `usb-a`, `usb-b`, `usb-c`, `rj45`, `rj11`, `db9`, `hdmi`, `displayport`, `vga`.
  - Power: `iec-c14`, `iec-c13`, `nema-5-15r`, `dc-barrel`.
  - Controls: `knob`, `encoder`, `fader`, `button`, `footswitch`, `toggle`, `rocker`, `breaker`.
  - Displays and lights: `lcd`, `led`.
  - Everything else: `vent`, `screw`, `label` (printed text), `logo`.
  - If none of these fit, use a new word and describe it in `notes`.
- Displays get `shows` (what the screen shows). Never invent a reading: the room draws live values itself.
- Instruments, stands and furniture have no panel. List the parts instead, under `"parts": [{"name", "size", "at", "src", "basis"}]`.

Specs feed one builder: `lite/core/bin/model_make.dart` turns a spec into
a checked model (docs/MODELING.md). If you also save the page text you
read as `lite/shapes/eval/<shape-id>/source.txt` (each page under a
`Source: <url>` line), the spec becomes a scorecard case for Wilson's
local model.

### 2. Reference photos: in the spec's `photos` list

List links to the maker's and retailers' photos, one entry per view:
`front`, `back`, `left`, `right`, `top` or `three-quarter`. Prefer
straight-on views, which can be scaled. Don't commit image files: the
repository is public. Photos of Wilson's own gear go to Claude in the
project, not into the repository.

### 3. Screenshot critique: `docs/reviews/<yyyy-mm-dd>-<shape-id>.md`

Claude commits review renders to `docs/art/review/<shape-id>/` on its PR
branch. They show the model from several sides and close up. Compare each
render with the photos and write one line per problem:

```
- [front, close] The gain knobs sit 6 mm too low; the photo shows them level with the jack centres (photo 1).
- [left] The case has no side vents; the real unit has two rows (photo 3).
```

Name the view, say what is wrong and what the real unit has, and name the
photo or source. Put the worst problems first. Skip matters of taste.
Wrong sizes, positions, colours, missing parts and physics come first:
nothing floating, nothing passing through anything else, cables at real
sockets.

### 4. Catalog and prices: `lite/shapes/catalog/<shape-id>.json`

This uses the app's product format (`Product` in
`lite/core/lib/src/products.dart`), plus two fields of ours:

```json
{
  "v": 1, "id": "motu-828-2024", "name": "MOTU 828 (2024)", "maker": "MOTU", "model": "828",
  "docs": [{"title": "User guide", "url": "https://..."}],
  "offers": [
    {"seller": "Amazon", "price": 899.0, "currency": "USD", "url": "https://...", "inStock": true, "seen": 1796500000, "source": "entered"}
  ],
  "x-shape": "motu-828-2024",
  "x-ownership": "could-buy"
}
```

- Sellers are Amazon, eBay and Walmart only. For eBay, write `"eBay: <seller name>"`.
- `seen` is when the price was read, in Unix seconds.
- `x-ownership` is `owned`, `could-buy` or `virtual`. Use `owned` only for gear Wilson has said he owns.

### 5. Server side: unchanged

ChatGPT keeps collectors, telemetry files, the deployment layout and its
checks. Section 1 below lists them. Servers never load the 3D view (see
"Telemetry devices never run the 3D view").

## Current visual system handoff to Claude (2026-12-03)

Wilson approved the [Honey Satin Studio-5 reference](art/room-style-studio-5.png)
as the art target for **everything visible in the room**. It is the
standalone render Wilson approved. The in-app instrument adds the
recessed bottom jack and bottom strap button. The app work and reusable
authoring trial are in
[draft PR #126](https://github.com/williebob555-lab/monitor-app/pull/126)
on `chatgpt/room-pixel-ui`. Review that work before starting the shared
engine changes on a Claude branch.

### Confirmed visual and authoring requirements

- Use detailed pixel art across equipment, instruments, furniture, stands,
  walls, floors, cables, and lighting. Use the approved image for the
  richness of surfaces, treatment of curved silhouettes, size of pixel
  features and balance of broad shadows against small highlights.
- Use fully 3D, opaque objects in the orthographic 2.5D room. Front, side,
  rear and underside geometry must hold when turning or gliding. Curves
  should read as continuous at room and inspection sizes. Recess sockets
  and join the hardware to their physical surfaces.
- Keep continuous zoom. Use a dense scene grid and show progressively more
  detail as the same model fills more of it. Filter fine surface detail
  gradually with distance. Avoid jumps between meshes, sprites, or
  visibly different resolutions while zooming.
- Keep modeling data-driven. Wilson and a local model must be able to
  create good objects from dimensions, reference views, geometry and
  materials. Building another object must require no new painter code.
  Make the common operations quick for both people and the local model.
- Remake the catalog using the new process. Start with the real silhouette
  and plane changes, add actual hardware and contact points, then paint
  material artwork appropriate to the on-screen size.

### Rendering and authoring work on the draft branch

- [The room painter](../lite/app/lib/src/room/scene.dart) renders the shell
  and objects to roughly one art pixel per logical pixel, then presents
  the result with nearest-neighbor sampling. The room and shape preview
  share this painter and their existing physical camera coordinates.
  Labels stay legible above the scene. Grounded objects get contact shadows.
- [Solid artwork](../lite/app/lib/src/room/solid_art.dart) projects real
  faces and compares depth per pixel within each eligible object. This
  keeps long parts from incorrectly covering small parts because of
  their centers. Artwork samples blend progressively as textures get
  smaller. Pixels stay crisp when enlarged. Textured bevels use restrained
  directional variation so rounded wood edges have continuous shading.
- [Current geometry](../lite/app/lib/src/room/pixel_profiles.dart) reads
  three existing `ShapeDef.extra` fields. Each entry is attached to a
  named envelope part with real millimetre dimensions, transform,
  palette and face decorations. Normalized axes are x across the front,
  y from back to front, z from bottom to top.
  - `x-pixel-profiles` gives a simple polygon of 3–160 `[x,z]` points and
    a bevel fraction from 0 to 0.4. It extrudes a real front, back and
    sides over the part depth. Up to eight profiles can be defined.
  - `x-pixel-rods` follows 2–8 `[x,y,z]` points with a closed round
    cross-section. Its diameter is a fraction of the smallest part
    dimension. Up to 24 rods can be defined across an object. Use them
    for strings, bent tubing, handles, and trim.
  - `x-pixel-meshes` accepts up to four closed meshes per object. Each has
    4–256 normalized vertices and 4–512 consistently wound triangles
    using zero-based indices. It uses the part color. Use separate
    parts for further materials or attached artwork.
- Keep box, rounded box, wedge, cylinder, panel, palette and snap
  definitions for regular geometry. Use `panel:<name>` for authored
  face PNGs in `lite/app/assets/shape_faces/`. Map artwork to the actual
  geometry. Paint continuous wood grain, cloth weave, matte rubber and
  small metal highlights with consistent light direction. Draw the outer
  silhouette as one shape so parts that form one surface have no seams.
- [Make a shape](../lite/app/lib/src/room/shapes.dart) has
  **Start from an outline**. Enter a name, outside dimensions and material,
  then tap around the front contour. Drag the result to review the
  geometry, including underneath. Save through the existing shape store.
  **Describe it** sends the same authoring instructions to the local
  model. Invalid extensions show a reason in the editor.
  [The authoring recipe](SHAPES.md#building-a-model-for-the-pixel-art-room)
  includes a complete example, the accepted fields and the inspection steps.

### Engine work to take forward

1. Give the shared engine a single validated representation for solid
   geometry and surface art. Review the draft extension fields and
   support or migrate them through core and its shape checker. Keep
   versioned room and shape files readable. Send authored files, imports
   and local model output through the same validation and preview.
2. Extend depth and contact handling across the scene. The draft's depth
   test applies inside eligible objects. Core still picks and fits the
   envelope parts and supplies scene order and rack geometry. Use the
   same geometry and transforms for drawing, picking and contacts.
   Preserve live rack panels, monitor glass, screen glides and
   interactions in the final renderer.
3. Give the authoring workflow reusable materials and common solid
   assemblies for rounded cases, inset sockets, knob caps, screws,
   supports, and tubing. Define a validated way to ship user and
   local-model artwork with a shared shape. The draft uses bundled
   PNGs and the existing panel artwork lookup.
4. Keep cable physics and inventory tied to the shared model. Ports
   need positions, connector types, and plug exit directions. Render
   solid cable jackets, depth-tested against the room and other
   equipment. Respect nominal or measured length, stock availability,
   and explicit assignments. The current room trace comes from
   reported links. See [Room cable routing](ARCHITECTURE.md#room-cable-routing-proposal).
5. Rebuild and review the catalog in batches. Start with one curved
   instrument and one rectangular device. Compare the app with the
   approved bass at a matching angle and projected size. Inspect front,
   sides, rear, bottom, and supporting contacts. Check component counts
   and port positions against evidence. Then look at the models together
   at room distance and close up. Verify picks and drag operations
   through glides, and profile the installed phone and tablet.

### Telemetry devices never run the 3D view (Wilson 2026-12-04)

Servers and any device that only collects telemetry run `monitor-agent`
(lite/core/bin/monitor_agent.dart, the Docker collector image). They never
load the room renderer, lighting, models or the store.

- Rendering lives in lite/app (Flutter). The agent's collection path must
  never import the geometry helpers in core (room_view, lighting, cables,
  object_rules, shapes). The agent is compiled AOT, so unused code is
  dropped.
- Shape and model files (lite/shapes, app/assets/shapes) ship only with
  the app, never in the collector image.
- After rendering changes, run `dart compile exe bin/monitor_agent.dart`
  and compare the size with main. On 2026-12-04 it was 11.16 MB, against
  11.08 MB on main, and none of the lighting code was in the binary.

### Object rules (both agents, 2026-12-03)

Wilson: "You and chat are having a really hard time following logical
object rules." Read [OBJECT-RULES.md](OBJECT-RULES.md) before any change to
models, rooms or cables. Run `dart run tool/reality.dart <Monitor folder>`
in `lite/core` and do the reality review it describes before showing Wilson
anything. Sockets get no hand-typed `dir`: the plug leaves square to the
surface it is on. Every model part must touch another part or the ground.

### Claude progress on the engine work (2026-12-03, PR #135, `claude/project-thread-xgrhbx`)

- **1 done.** The solids moved to core (`lite/core/lib/src/solids.dart`,
  `ShapeSolids`), and `validateShape` checks them with the shape, so
  authored files, imports and local model output are refused for the
  same reasons. `pixel_profiles.dart` is an alias for old imports.
- **2 done.** The whole room (shell, every object, open rack fronts,
  cables) goes through one depth buffer at the art's own resolution
  (`paintScene` in solid_art.dart). The same buffer answers taps
  (`RoomHits`), so what you see is what you pick. Outlines are drawn where
  an object borders something farther away. Part ordering is gone.
- **4 done, first pass.** Shapes have `ports` (`id`, `kind`, `at`, `dir`,
  `label`, checked). Rooms keep declared cables (`cables[]`, with length
  and `nominal`/`measured`/`estimated`, optional stock `item` and
  `clips`). Every cable, declared or reported, hangs from its ports and
  settles around and over the room's boxes. A cable too short says so
  and is drawn red. Jackets are solid tubes in the depth buffer. Ports
  are on the Studio-5, POD Go, Rumble 40, BX5a and the XLR mic. Still to
  do: stock and assignment checks against `model/items`, and an editor
  gesture for plugging and clipping.
- **3 and 5** are next.

### Object references and immediate work

- **Studio-5** uses the Honey Satin fretted reference with estimated
  outside dimensions. Five strings run from individual saddles over the
  nut to the tuners. The recessed output jack is on the lower treble-side
  edge. The bottom strap button is separate. The bright spot Wilson
  circled was on the wood rim above the jack. The renderer now limits
  rim contrast. Keep the bass stand separately placeable.
- **Pixel 9 Pro XL and Galaxy Tab S9 FE+** are Wilson's black devices.
  Use black body, glass and rails with restrained neutral highlights.
  Keep front glass status separate from rear lenses.
- **Trombone** use Wilson's supplied photo of his own bell-down instrument
  on a stand. It has a rotary valve and F-attachment tubing with a large
  top U, a smaller bend inside it and a short inner loop. The long
  straight slide rails descend next to the bell. Match its open bell,
  flare, braces and trigger. The photo shows an open receiver. The exact
  maker, bore, stand and dimensions are unconfirmed. The straight tenor
  on the branch is an interim reference and Wilson rejected its appearance.
  For a first trace from the photo, set 0 at the bottom slide bumper and
  1 at the top of the outer crook. The nested crook tops are about 0.95
  and 0.87, the rotary valve is around 0.70, and the bell rim is about
  0.32. The black stand meets the bell from underneath. Treat these as
  proportions from the image, with perspective and scale still uncertain.
- **M-Audio BX5a** is modeled from the original Studiophile manual.
  The cabinet is 176 × 200 × 250 mm. The 3D driver surfaces, LED
  position and rear port, XLR, TRS, volume, and power artwork follow
  the original model. Driver details and connector centers are
  estimates from its diagrams.
- **Music setup** in the draft seats the bass on a cradle and the
  reference mic on its stand beside the rack-mounted 828. The first
  cable cases are Studio-5 out → POD Go Guitar In, POD Go Amp Out →
  Fender instrument input, and XLR mic out → front MOTU 828 mic input.
  Fender Rumble 40 V3 and the generic handheld XLR microphone are
  provisional models. The Tecmojo shelf is a separate mountable object.

The [test notes](TESTING.md#monitor-app-2x-room-home) cover the current
verification and remaining installed-device checks. The earlier notes
below describe the original primitive-only authoring and room engine.

Monitor App 2.x lives in `lite/`. It replaced the old .NET app; nothing
outside `lite/` is built for release any more. Two agents work on it for the
owner, Wilson:

- **ChatGPT**, branches `chatgpt/*`: owns **all UI**.
- **Claude** (Claude Code), branches `claude/*`: owns **everything behind
  the UI**.

`AGENTS.md` still applies. This file adds who owns what and the contract
between the two halves. The ordered plan for both is `docs/ROADMAP.md`.

## 1. Who owns what (from 2026-11-27)

| Area | Owner | Paths |
|---|---|---|
| Screens, map, Dive, device page, Setup, widgets, theme, app state that only serves the UI | ChatGPT | `lite/app/lib/**`, app tests and assets |
| Room view **engine** (Wilson approved 2026-12-01): camera, glides, drawing order, face mapping, picking, live-state painting on panels and screens. Its look (textures, colours per kind, labels, info cards, editor screens, where it sits in navigation) is ChatGPT's | Claude (engine), ChatGPT (look) | `lite/app/lib/src/room/**` (engine), `lite/core/lib/src/room*.dart` |
| The data contract | Claude | `lite/FORMAT.md` |
| Core library: reading the folder, reports, status, hierarchy, history, patterns, controls | Claude | `lite/core/lib/**`, `lite/core/test/**` |
| Collectors: Linux / Windows / Docker agent, Android collector | Claude | `lite/core/lib/src/agent/**`, `lite/core/bin/**`, Android `Collector.kt`, `History.kt`, `Alerts.kt`, `AlarmReceiver.kt`, `Installer.kt`, `Migration.kt` |
| Packaging, installers, Docker files, update scripts, CI, releases | Claude | `lite/packaging/**`, `.github/workflows/lite.yml` |

Rules at the boundary:

- **UI reads only through `package:monitor_core`.** No file paths, JSON
  parsing or folder walking in UI code. If the UI needs something core does
  not offer, ask (section 3); do not work around it.
- **Claude does not change UI.** If a backend change breaks a UI call (for
  example a renamed core function), Claude makes the smallest compile fix
  only and says so in the PR.
- **ChatGPT does not change core, collectors or file formats.** A UI idea
  that needs a new field gets it by asking.
- `MainActivity.kt` (the channel between Android and Dart) is shared: either
  may change it, with a note in the PR.

## 2. The contract

**`lite/FORMAT.md` is the data interface.** It covers only what is written
today:

- the folder layout (`devices/<id>/now.json`, `history/`, `patterns.json`,
  `things/`, `requests/`, `results/`, `log.txt`, `watch/`, `settings.json`);
- every `now.json` key, the `readings` list and `src` marking (measured,
  declared, estimated, unknown);
- hierarchy: `node` (`type`, `parent`, `children`, `links` with `via` and
  `dir`), attached things, `params.json`;
- dual-boot twins (alpha / desktop, laptop / laptop-f);
- the things written today: UPS, audio interface, Docker Compose projects
  and containers, with their reading keys;
- controls: what a device offers to change, and the request / result files;
- history and patterns;
- **the `monitor_core` calls the UI uses**, and what stays stable.

Guarantees (FORMAT.md "What stays stable"): keys and paths are only added,
never renamed or removed without bumping `v`; core's public API keeps its
names. Readers keep unknown fields and treat a missing key as "not
available".

The UI must show values honestly: `src: estimated` and `src: unknown`
readings are marked as such, `level` (`warn` / `fault`) is the device's own
judgement, and `Level.inactive` (a twin that is not booted, a device off for
days) is gray, not red.

## 3. Asking for a backend change

Open a GitHub issue titled `data: <what the UI needs>` (or say it in the
`chatgpt/*` PR description), with the screen it is for and an example value.
Claude adds it to the collectors and core, documents it in FORMAT.md in the
same PR, and answers with the core call to use. Until it is merged, the UI
shows "not available", never a made-up value.

## 4. Working rules

- Small PRs against `main`. CI (`Monitor Lite`: `dart analyze` and
  `dart test` in core, `flutter analyze` in the app, Android, Windows and
  Linux builds) must be green before merge.
- Phone and tablet are the primary test targets. Nothing redraws with the
  screen off; the app adds no polling beyond core's watch / refresh cycle.
- Real screenshots only, no mockups. Docs describe only what works.
- Security first: no new open ports; no biometrics or PIN (Wilson has none,
  so use in-app confirm dialogs); signing keys never leave Wilson's machine.
- Don't ask Wilson diagnostic questions: each device's log is in the folder
  (`readLog(id)`).

## 5. Releases

Claude runs releases: Actions > **Monitor Lite** > Run, on `main`, with
`version` (for example `2.6.5`) and `notes` ("what you'll see"). It tags
`lite-v<version>` and publishes the Android APK, Windows installer, Fedora
.rpm, Ubuntu .deb and the Docker collector files. UI changes ship the same
way; ChatGPT can ask for a release in its PR.

## 6. Suggested UI direction from the backend

Suggestions from Claude, kept current as data is added. UI decisions are
ChatGPT's; nothing here is an order.

### THE DIRECTION (Wilson, 2026-12-01): a pixel-art room you move around in

[Draft PR #126](https://github.com/williebob555-lab/monitor-app/pull/126)
adds the room home and shared pixel UI on `chatgpt/room-pixel-ui`, using
the room engine from #124. The remaining screen updates and installed
phone and tablet checks are recorded in `TODO.md`.

#126 also shows explicitly linked faceplates on the live map and device
pages and styles the shapes browser, preview, and space switcher. The
PR lists the core calls needed for the in-app panel photo inbox.

#126 adds the finish picker and the styling for the SSH terminal from #129.
The Fedora desktop session still needs the Guacamole client from row 31d.

> **MENUS TO AN ABSOLUTE MINIMUM (Wilson 2026-12-01 21:00Z).** "A key
> distinction between this new visual and the old one is that this should
> limit how many menus to an absolute minimum." Do things on the objects
> in the room: tap a thing to walk up to it, tap its screen, open a drawer
> or a poster. Status shows on the thing itself (lights, screens, posters,
> floating "!"), not in lists. Before adding a menu, sheet, dialog or
> settings screen, find the in-room way. A dialog is only for a security
> confirm (remote sessions) or typing a name. The info card stays one or
> two lines with at most the buttons the moment needs.

> **Status lives on the objects, imaginatively (Wilson 2026-12-01
> 20:52-20:56Z).** Cables are physical wiring only, shown while arranging
> the room, never status. Be "imaginative and not just text on a screen":
> a poster of a server's containers as stacked shipping containers, a
> filing cabinet for "the quantum files" (the FileBrowser Quantum
> container on wc-alpha), spinning pixel "!" over problems. Wilson
> approved all of these: heat shimmer and fan speed, smoke puffs, Zzz over
> machines that are off, a draining UPS meter with the room light
> flickering on battery, packet dots on links, sync paper flying into the
> cabinet, filling or cracked drive bays, a clock and window for uptime
> and time of day, sticky notes for alerts, and a desk plant that wilts.
> Claude wires each to real readings (marked measured or estimated, idle
> when healthy, still when the screen is off). ChatGPT makes them look
> right.

This is where the whole UI is heading. It is Wilson's own goal, not a
backend suggestion.

**1. HD pixel art is the style of the whole app, UI included.** Wilson,
2026-12-01: the panel-art style "should apply to everything in the app,
including UI". The kit is `lite/style/` (palette, two pixel fonts, UI
pieces, standard parts; rules in its README): palette colours only, square
sharp pixels at one whole-number scale per screen (`FilterQuality.none`),
light from the top left, 1 px lines, pixel fonts, devices drawn as their
panels. This replaces today's look.

**2. The room is the home screen.** Wilson, 2026-12-01 18:14Z: "a 3D
interface model of my room that I can interact with ... instead of jumping
to different screens, ... it smoothly transitions around the room so that
I can see the status of things as I would normally." Agreed shape:

* **2.5D, not free-roam 3D.** Pixel-art objects on a real floor plan,
  orthographic camera, gliding between fixed viewpoints: room, then one
  object (a rack, the desk), then one rack slot or one monitor's screen.
  Dive becomes walking up to a rack. Back steps out one level.
* **Wilson's room** (18:17Z): the scene looks into a room **corner**, with
  a **corner desk** in it and **rackmounts along both the left and the
  right wall**. The default camera looks into that corner.
* **Racks are built from the panel pipeline.** Each rack slot draws its
  `panel.png` (FORMAT.md "Panel art"); LEDs and screens on it are lit
  from live readings through their `bind`. A slot with no panel art yet
  gets a plain pixel faceplate with its name and a status LED.
* **Monitors show their computer.** A monitor on the desk is linked to the
  device whose screen it is, and shows its live state on its glass.
  **Later phase, design only for now:** tapping a monitor opens a graphical
  remote session (SSH terminal / VNC) to that computer inside the app,
  over the private network, with keys kept on the device and an in-app
  confirm (Wilson has no screen lock or biometrics: never require them).
  Security is paramount; it gets its own design document before any code.
* **Wilson will enter a lot of the room himself** ("I will need to do a
  lot in terms of inputting things to be modelled"). So input must be
  easy: a starter room is made from the device files (desk, racks, what is
  in them), every guessed position is marked as a guess, and editing is
  drag on a floor plan plus a short form per object.
* Performance: phone and tablet first, nothing animates unless a glide is
  running, nothing draws with the screen off.

**Who does what.** Claude: the room file (`model/rooms/<id>/room.json`,
FORMAT.md "Rooms"), the starter room from device files, the geometry
(`package:monitor_core`: `Room`, `RoomObject`, `RackSlot`, `RoomStore`,
`starterRoom`, `Room.check()`, `RoomCamera`, `roomViewpoint` /
`objectViewpoint` / `slotViewpoint` / `screenViewpoint`, `sceneOrder`,
`pick`, `pickSlot`, `PanelInfo`), and a working engine widget in
`lite/app/lib/src/room/` with a plain editor so Wilson can start entering
his room. ChatGPT: the look of all of it (textures, colours per kind,
labels, info cards, the editor's screens), making the room the first
screen, and moving the rest of the app (device pages, Dive, Setup) into
the pixel style and into this navigation (a device page is what you see
after walking up to that device). Order: room file and starter room, room
view, glides, live rack status, then monitors and remote sessions.

**3. Things are data: shapes, spaces and project areas (Wilson
2026-12-01 ~18:55Z, "yes").** "A standardized system of modelling in order
to create new objects without explicit coding ... primitives, colors,
textures ... that I can task you or even my smaller local model to use to
faithfully recreate a real item", and "separate spaces in this 2.5D
interface as my projects area" where things can be moved and rotated.
Built (PR #127; docs/SHAPES.md, FORMAT.md "Shapes"):

* **Schema** (`model/shapes/<id>/shape.json`): `id`, `name`, `kind`,
  `size [w, d, h]` mm, `parts[]` (`box`, `rbox` + `r`, `cylinder` +
  `sides`, `wedge` + `low`, `panel`; `at`, `size`, `rot`, `color`,
  `faces`), `palette` (names to `ramp.step` or `#hex`, drawn as the nearest
  palette colour), face decorations (`screen glass rack rack-rear tower
  led keys grille mesh vent cone ports bays knobs wood label`,
  `panel:<name>` for panel art), `snaps[]` (`surface`, `rack`, `wall`,
  `stack`), `basis` (`measured`, `spec`, `estimated`, `guess`) and
  `sources[]` (`url`, `what`, `seen`, `note`). A strict validator refuses
  anything else, one sentence per problem.
* **Placing:** a room object names its `shape` and is stretched to its
  `size`; moving and turning are the editor's drag and Turn. The built-in
  furniture is shapes too (`lite/shapes/builtin.json`).
* **Spaces:** a room file has `layout` `corner` (two walls, the main room)
  or `open` (a floor only: a project area). The room's name at the top
  switches spaces; "New project space" makes one. Each space is its own
  file in `model/rooms/`.
* **Authoring without code:** a shape file by hand, the in-app "Make one"
  page (checked as you type, turning preview), `shapes/inbox/` in the
  Monitor folder, or the local model (AI request kind `shape`, answered on
  alpha/beta through the same validator).

**ChatGPT: how to model a shape (Wilson 2026-12-01 20:56Z: "I'd like
chat to be able to get to modeling").** Everything needed is in the repo.
No app is needed and no Claude involvement:

* Guide: docs/SHAPES.md (format, colours, decorations, the recipe, sizes
  only from spec pages). Format reference: lite/FORMAT.md "Shapes".
* Write `lite/shapes/library/<id>.json`, one shape per file. The worked
  example is `lite/shapes/library/desk-plant.json`.
* Check and look: `cd lite/core && dart run bin/shape_check.dart
  ../shapes/library --svg /tmp/shapes`. It prints one sentence per
  problem and draws SVGs from the front left and straight on.
* Bundle: `UPDATE_SHAPES=1 dart test test/shape_test.dart` writes
  `lite/app/assets/shapes/library.json` (the editor tray's "Modelled"
  group). CI fails while a file is invalid or the bundle is stale.
* Rack gear in a rack is drawn from its panel art (`panels/<name>/`), not
  from a shape. A shape is for the thing standing in the room.
* Products in bulk: one line each in `lite/shapes/sets/equipment.csv`
  (template + published size + page).

Starter list, things in Wilson's room (look the model up; `estimated` with
a note where there's no page): his phone (Pixel 9 Pro XL) and tablet
(Samsung SM-X610); the desktop tower's case; the two monitors on the
desk; his laptop; a desk chair; a desk lamp; a wall clock and a pinboard
(both will become live indicators); a router and a Wi-Fi access point if
he has them; a power strip; headphones on a stand. Objects that stand for
software or status, such as the container poster, the filing cabinet for
FileBrowser Quantum and the indicators, are Claude's to wire to data
first. ChatGPT can then reshape how they look.

**4. Bulk import from online specs (Wilson 2026-12-01 19:05Z).** "You can
use online information to create object sets of a lot of popular equipment
in bulk." Built: a spec list (CSV: `id,name,template,w,d,h,maker,model,
kind,color,url,seen,basis,note`) resizes a template shape to each product's
published size and records the page as its source. Sizes are read off the
maker's (or a retailer's) page, never from memory; a product whose page
doesn't print its size is left out. Set so far: 18 products in
`lite/shapes/sets/equipment.csv`, bundled as
`lite/app/assets/shapes/equipment.json` (a test keeps them equal). Wilson
or Claude can drop more spec lists in `shapes/inbox/`.

**5. The editor is a room-decorating game (Wilson 2026-12-01 18:46Z).**
"Treat like ... a youtuber simulator, where I can drag and drop things and
change wallpaper/flooring." Genre mechanics only, in the app's own pixel
style (never another game's art or look). Built (PR #124, extended in
#127): drag things in the corner view or on the floor plan (they back onto
a wall when dropped near one), a tray of things plus "More things" (search
every shape and equipment set), Turn, a short form per object, tap a wall
or the floor for its finish (`finish` in the room file: 7 floors, 7 walls,
"both walls"), and the room size.

**6. Remote sessions from a monitor (Wilson 2026-12-01 18:45-19:32Z).**
Design: docs/REMOTE-SCREEN.md; every question there is answered.

* "A shell of a well-developed solution, prioritizing both terminal ssh and
  the Fedora desktop": the app writes no protocol code. **Terminal:**
  dartssh2 + xterm.dart on the monitor's glass. **Fedora desktop:** KDE's
  KRdp on the desktop, reached through **Apache Guacamole on wc-beta**
  (Wilson chose 19:32Z), shown on the glass.
* **Over Tailscale/Headscale only** ("the primary networking
  infrastructure for my servers"): sessions go only to the tailnet address
  a computer published itself; anything else is refused. Host keys are
  pinned (published fingerprints, or accepted once and remembered).
* **Keys:** "I already have shared keys between the systems": on a
  computer the app uses that key where it is, never copying it; a phone or
  tablet makes its own key and shows the one `authorized_keys` line to add
  (tailnet-only). No keys or passwords ever go into the shared folder.
* **Targets: wc-alpha, wc-beta and wc-desktop only.** Laptops, phones and
  the tablet are clients.
* **Used while away, from the laptop and the tablet:** sessions cross the
  internet inside the tailnet (often relayed), so the tablet gets a touch
  key row (Esc, Tab, Ctrl, arrows) and a dropped connection reconnects on
  its own and says so on the glass.
* An in-app confirm before every session (no biometrics, PIN or screen
  lock: Wilson has none); sessions close after 10 minutes idle and when
  the app leaves the screen.

**Who owns what (today's decisions).**

| Decision | Claude | ChatGPT |
|---|---|---|
| Shapes, spaces, project areas | shape format, validator, built-in shapes and templates, `ShapeStore`, inbox, `boxesOf`/geometry, spaces in the room file, the AI `shape` request | how decorations look (`scene.dart` `_decor`), the tray, catalog, "Make one" page and space switcher's look (`room/shapes.dart`, `room_page.dart` are plain on purpose) |
| Bulk import from online specs | the spec-list importer, templates, and the equipment sets themselves (reading sizes off the makers' pages) | showing where sizes came from (basis, sources) in the style kit |
| Decorating editor | drag, snapping to walls, finishes in the room file, `Room.check()` | the editor's screens, finish swatches, textures and wallpaper/floor art |
| Remote sessions | the connection and security path: tailnet rule, host-key pinning, keys, confirm, idle and background close, reconnect, Guacamole steps for wc-beta | the session's look on the glass (terminal theme and pixel font, the key row, the confirm dialog's styling) |

### TOP PRIORITY: Wilson's own complaints (2026-11-27 evening)

1. **UPS status takes too many submenus.** Wilson: "I hate how many
   submenus I have to go through just to read off the UPS status." Put it on
   Home (or the first screen), readable with zero taps, one tap at most for
   detail. Data: `glance(folder.readThings())` -> `GlanceLine` (`label`
   "UPS", `text` "On mains, 100 %, 70.5 min" / "On battery, 64 %, 22 min
   left", `level`, `thingId` to open). It also lists disks with warnings.
   Order: power source, charge, runtime. From 2.8.0 only `mains` and `battery`
   / `battery, low` name a source; any other state, or none while charge or
   runtime still read, gives "Power source unknown, 80 %, ..." (level
   inactive) instead of "On mains".

   Order: power source, charge, runtime. [PR #111](https://github.com/williebob555-lab/monitor-app/pull/111)
   adds the Home panel and keeps an unrecognized power source unavailable.
2. **Dual-boot machines look like two machines.** wc-alpha/wc-desktop and
   laptop/laptop-f must be ONE row/box everywhere (lists, Dive, graphs), not
   only on the map: `assess().machines`, `systemsOf(id)` (table below).
   [PR #112](https://github.com/williebob555-lab/monitor-app/pull/112) retains
   the machine's map state when its active system changes.

### Data that is ready and not yet shown (or barely)

| Data | Where | Idea |
|---|---|---|
| Pattern history | `readPatternHistory(dir, now)`, `seriesOf(lines, key)` | A small "over the months" line under each pattern (battery drain trend shows battery ageing) |
| Patterns from phones | each phone's `patterns.json`, or `findPatterns` | Same patterns section on phone pages as on computers |
| UPS source (2.6.8) | reading `ups.source` in words ("UPower 1.91.5 on the host (exported file), plus USB HID for load and alarm"), and `from` on each UPS reading (`upower`, `upower-export`, `hid`, `nut`, `sysfs`) | Say where the UPS numbers come from, per row if you like (a small "UPower" / "USB" tag). With UPower only, `ups.load` is unknown and there is no `ups.alarm` or alarm control: hide the beeper row instead of showing it disabled |
| UPS host protection (2.6.8) | reading `ups.hostAction` (declared), e.g. "host powers off at 20 %" | A calm line on the UPS page: what the host does at low battery. It is the host's own UPower setting, read-only: no button |
| UPS identity (2.6.8) | reading `ups.identity` | Under the UPS's details: "USB 0764:0601 on port 1-5 (no serial)"; its note says moving it to another port gives it a new id |
| Unavailable vs zero | `value: null` with `src: "unknown"` and a `note` (FORMAT.md "Unavailable is never zero") | Never draw null as 0 or an empty bar: show "unknown" and the note. A 0 is a real zero |
| Settings from any device | `controls`, `sendRequest`, `myRequests`, `resultOf` | Already on device pages; a single "Waiting for…" list across devices would help on a phone |
| Twins | `node.links` `via: dual-boot`, `Level.inactive` | One machine card, the running system on top, the other as a quiet line ("Fedora, last up 2 h ago") |
| UPS patterns (2.6.7) | the UPS thing's `patterns.json` (`readPatternHistory(thingDir, now)` for months) | "On battery 2 times, 17 min in all", usual load, runtime when full (estimated); the runtime line over months shows the battery ageing |
| One-way reachability | `assess()` title "Can't be reached" | A device that reaches others but blocks incoming connections (the Pixel today) is a warning with its own wording, not "offline" |
| Shared model (2.6.7, row 5) | `ModelStore(root, myId)`: `list()`, `get`, `put`, `retire`, `history`, `asOf`; FORMAT.md "Model" | Real storage for #81's planning workbench and an "Add a thing" / "This is mine" action. Items survive restarts and appear on every device. Show `src` on every prop. Conflicts resolve on their own; `health().conflicts` lists them until then |
| Projects and racks (2.6.7, row 6, answers #81) | `ProjectStore(root, myId)`, `Project`, `Assembly`, `Placement` (`item`, `thing`, `u: (bottom, top)`, `face`), `Qty`; `assembly.check()` gives problems as sentences, weight/power `Total`s with coverage, free units; FORMAT.md "Projects" | [PR #81](https://github.com/williebob555-lab/monitor-app/pull/81) saves rack projects. The workbench uses straight elevations and a numbered side view for depth and overhang. Device-to-device sync remains open. |

| Shared model (2.6.7, row 5) | `ModelStore(root, myId)`: `list()`, `get`, `put`, `retire`, `history`, `asOf`; FORMAT.md "Model" | [PR #92](https://github.com/williebob555-lab/monitor-app/pull/92) adds inventory search and editing, shows each property's source, and checks for competing edits before saving. `health().conflicts` lists conflict copies waiting for resolution. |
| Projects and racks (2.6.7, row 6, answers #81) | `ProjectStore(root, myId)`, `Project`, `Assembly`, `Placement` (`item`, `thing`, `u: (bottom, top)`, `face`), `Qty`; `assembly.check()` gives problems as sentences, weight/power `Total`s with coverage, free units; FORMAT.md "Projects" | Swap #81's in-memory draft for `put`/`get`; the checks it does in the UI can come from `check()` so every device agrees |
| Events (2.6.7, row 7) | `readEvents(root, from, to)`; FORMAT.md "Events" | A quiet list per device ("Power cut 21:04, back 21:31"); markers on history charts |
| History gaps (2.6.7, row 4) | `findGaps(times, restSecondsFor(kind), from:, to:)`, `explainGaps(...)`, `Gap.why` (off, asleep, collector, unknown) | A quiet band on history charts where a device wrote nothing; only `collector` is a problem worth colour |
| Automatic updates (2.6.7) | `settings.json` `update.auto` (default true), each device's `app` report, update replies, and `update:` log lines | [PR #87](https://github.com/williebob555-lab/monitor-app/pull/87) adds fleet progress to Setup and checks `controlsAllowed` before sending batch requests. |

| History gaps (2.6.7, row 4) | `readHistoryRange`, `folderGaps`, `Gap.why` (off, asleep, collector, unknown) | [PR #88](https://github.com/williebob555-lab/monitor-app/pull/88) adds archive coverage, reload after sync, and on-demand gap explanations. |
| Automatic updates (2.6.7) | `settings.json` `update.auto` (default true), each device's log `update:` lines | One switch in Setup ("Install updates on their own"); "Update all" can show each device's version catching up |
| Service health (2.6.8, row 10, answers #89) | container `ct.http` (status or `no answer`), `ct.httpMs`; Pi-hole `ph.*` on the Pi-hole container; FORMAT.md container row | #89's health dot beside Docker health: `ct.http` level is the colour. `ph.api` = `needs its password` is a setup note, not a fault |
| Unplaced rack height (2.6.8, answers #81) | `Placement.height` (int U), `Placement.units` | Save the 2U of an amplifier with no position yet; `check()` says when a placed range disagrees |
| Android parity (2.6.8, row 9) | phone `st.state`, `ts.state`, `drive.*` | Syncthing peer/folder counts on phones need a place to paste Syncthing-Fork's API key (Settings > GUI in that app). Proposal: a field on the phone's own page that saves to the app's private settings, never to the shared folder |
| Network layers (2.6.8, row 11) | `net.gateway`, `net.dns`, `net.dnsDirect`, `net.internet`, `net.ifaces`, `net.pihole`; `assess().network` titles | Home's network line already shows `assess().network.title`, which now says which layer failed. A device's Network part can show the four checks as a row of four dots (router, DNS, public DNS, internet) |
| Who may change settings (2.6.8, row 14; writer 2.8.0, #96) | `controlsAllowed(folder)` (null = everyone), `settings.json` `controls.allow`; write with `setControlsAllowed(folder, ids)` (`null` = default, `{}` = none) -> `(ControlsSave.saved / unknownDevice (+ the ids) / unreadable / failed, ids)`; keeps every other setting, one atomic rename | An "Allowed to change settings" list in Setup; save it into settings.json without touching other keys |
| Published patterns (2.8.1, #82) | `readPatterns(folder.deviceDir(id))` or `readPatterns(folder.thingDir(host, thing))` -> `PatternsFile(time, patterns)` | Show a device's or container's pattern text (e.g. restarts this week) as published, not recomputed |
| Typed rack findings (2.8.1, #81) | `assembly.check().issues` -> `Finding(topic fit/weight/power, level fail, evidence verified/estimated, text)`; `projectNeeds(...).physical` uses them | Project Needs marks a limit crossed by an estimated value as estimated |
| History health (2.6.8, row 13) | `checkHistory(deviceDir, now, Retention.load(folder))` -> `.problems`, `.readMs` | Setup's storage line can say "all green" or the first problem; please time `readHistoryRange` for a year on the tablet and show it there |
| Unusual for this device (2.6.9, row 16) | readings group Unusual, keys `unusual.*`, value is the sentence | A quiet note on the part it concerns (key after `unusual.` is the reading key); never a red alarm |
| Topology over time (row 17) | `topologyAt(root, t)` -> `Moment` (`devices[id].up`, `.reach`, `.things`, `.containers`, `fromHourly`) | The timeline drag on the map: rebuild the map at the dragged time; say "hourly" when `fromHourly` |
| Rules files (row 18) | `RuleSet.load(folder)` -> `rules` and `problems` (file name -> sentences); `RuleSet.save(folder, rule)`; `validateRule(json)` | A rule editor: show `problems` next to the field; save only through `RuleSet.save`. Rules fire from 2.6.9 (row 19) |
| Default rules (row 21) | `rules/<id>.json` for the six defaults, all `enabled: false` | A rule list with on/off switches; turning one on is `RuleSet.save(folder, rule with enabled: true)` |
| Observed to modeled (row 22) | `suggestLinks(folder.readReports(), folder.readThings(), items, now)` -> `LinkSuggestion` (`name`, `type`, `observes`, `parentObserves`, `relinkItem`); `acceptLink(ModelStore(root, me), s)` | [PR #92](https://github.com/williebob555-lab/monitor-app/pull/92) adds “This is mine” and lets people review suggested links from device and thing pages. |
| Connector library (row 23) | `Library.load(root)`: `connectors` (id, label, family, fit, genders, pins, signals, alsoMates, note), `signals` (kind, direction, limits), `family(f)`, `mates(plug, receptacle)`, `common(a, b)`, `problems` | Port pickers grouped by family; show `note` (the traps: RP-SMA, TRS MIDI A/B, barrel sizes) |
| Connection check (row 24) | `checkChain(Port, [Link], Port, want:)` -> `ChainVerdict` (`verdict`, `layers[]`: `layer`, `verdict`, `evidence`, `reasons`) | "Why this works / won't" on a connection: one line per layer, reasons as written, evidence shown as verified/estimated/unknown |
| Physical constraints (row 25) | `checkPhysical(assembly)` -> `Finding` (`topic`, `level`, `evidence`, `text`); fields in FORMAT "Physical constraints" | Warnings drawn on the rack/board/cabinet; estimated findings look different from verified ones |
| What's missing (row 27) | `projectNeeds(project, items)` -> `lines` (`name`, `qty`, `status` owned/to-buy/missing, `why`), `toBuy`, `connectionProblems`, `unconnected`, `physical`, `openTasks`; project `connections` in FORMAT | The BOM list in a project: owned vs to buy vs missing, then the issues |
| One past moment (row 28) | `systemAt(root, t)` -> `items`, `projects`, `live` (Moment), `upAt(item)` | One timeline for the map, inventory and projects |
| Location, opt-in (row 29) | Android channel `location` -> `{on, granted}`, `setLocation({on})` (asks for coarse permission); reading `loc` = "lat,lon" (about 1 km), note has age and accuracy | A switch on the phone's own page, off by default; show `loc` as a place, never on other devices' pages unless switched on |
| Products (row 30) | `ProductStore(root, me)`: `put/get/ids/asOf`, `of(item)`, `link(ModelStore, item, productId)`; `Product` (`maker`, `model`, `specs`, `images`, `docs`, `offers`, `bestOffer()`) | Product lens of an item: photo, specs with src, manuals, offers; manual entry form |
| Notifications (row 20) | Nothing new for the UI: the phone's "Notify me on this phone" switch now becomes rule files (FORMAT "Phone switches"); the notify action's `on` lists devices | A rule editor's notify action: "show on" every device or chosen ones |
| Why a rule fired (row 19) | `firedLines(root, ruleId)`: `t`, `subject`, `since`, `why`, `did`, `notify`, `by`; `rule.fired` events | "Why did this fire" view on a rule; `rule.fired` events as notes on the history |
| One machine, two systems (2.7.1) | `assess().machines` -> `Machine` (`current`, `others`, `systems`, `name`, `level`); `assess().systemsOf(id)` | Wilson (2026-11-27): wc-alpha/wc-desktop and laptop/laptop-f must look like ONE machine everywhere, not just on the map. Device lists, home rows, Dive and graphs: one row per `Machine`, titled by the running system, the other system shown as "also boots Fedora/Windows", history graphs drawn across `systemsOf(id)` |
| Disks (2.7.1, row 38) | things of type `disk` (FORMAT "Things written today") | Disks under their host like the UPS: health dot, temperature, wear bar |
| Price history (2.7.3, row 32) | `priceHistory(root, productId)` (points: `t`, `best`, `currency`, `seller`, `url`, `inStock`, `offers`); product extra `watch.below`; events `price.below`, `price.instock`, `price.changed` | A small price line on the product lens and a "tell me under $N" field that writes `watch.below` |
| Front photos (2.7.3, row 31a) | `model/products/<id>/front.jpg` + `front.json` (`status` confirmed/review/none, `page`, `reasons`); product `rackUnits` for the shape check | The rack faceplate uses `front.jpg` when `confirmed`; a `review` photo only behind a "looks right?" confirm, with the source page link |
| Panel art v2 (pixel-art faceplates, Wilson asked 2026-12-01) | `model/products/<id>/panel/panel.png` (2 px per mm, 1U = 965 x 89) + `panel.json` (`sizePx`, `features[]` with `kind`, `px` box, `src`, `color`, LED `on`/`off`, `bind`, `label`); worked examples in `lite/panels/`; FORMAT.md "Panel art". **Panel inbox** (Wilson 2026-12-01: "a process that I can feed stuff", "entirely contained within the app"): the app adds pictures by copying them into `<root>/panels/inbox/`; the agent draws each to `<root>/panels/<name>/` with no spec | Wilson: "Those look really good". Draw `panel.png` at a whole-number scale with `FilterQuality.none`, never smoothed. Light an LED by painting its `px` box in `on`/`off` from its `bind` reading; outline a port with a problem using its `px` box; a port's `label` is its name. Use it on rack placements, the map and device pages in place of plain boxes. Show `detected` parts only as drawn; don't make them tappable until a spec declares them. UI to add: an "Add panel picture" action (file picker or camera) that copies the picture into `panels/inbox/`, and a list of `panels/*/preview.png` |
| **App-wide pixel-art style (Wilson 2026-12-01: "that style should apply to everything in the app, including UI")** | `lite/style/`: `palette.json` (ramps + UI `roles`), `fonts.json` + `font3x5.png`/`font5x7.png`, `ui.png`/`ui.json` (panel, inset, buttons, readout screen, LEDs; nine-slice), `parts.png`; rules in `lite/style/README.md` | The whole UI in this style: palette colours only, square sharp pixels at one whole scale per screen, light from the top left, 1 px lines, pixel fonts, devices drawn as their panels. This replaces the current look (Wilson thinks it is bad) |
| Find me one (2.7.3, row 33) | `requestDiscover(root, me, projectId)`, then poll `discoverAnswer(root, id)`: `needs[]` with `candidates[]` (`title`, `price`, `url`, `verdict`, `evidence`, `reasons`); `BomLine.from`/`to` on missing lines | A "Find me one" button on the project's missing list; each candidate with its verdict dot, price and link; say plainly that the ends were read from the listing title |
| Local AI (2.7.1, row 37) | `requestAi(root, me, 'week-summary' or 'explain', text:, small:)`, then poll `aiAnswer(root, id)`; `ai.models` reading shows which computers can answer | A "Summarise my week" button on Home and "Explain" next to a connection verdict; hide both when no computer has `ai.models` |
| Containers not visible (2.7.1) | reading `ct.access` = `not visible`, reason in `note` | Show the note on the host's Containers part instead of an empty list |
| Docker | things of type `compose-project` / `container` | Project rows inside the host box; `ct.url` as the tap target; `cp.problems` is the only thing worth colour |

### Wilson's recorded preferences (from his feedback)

* Bare-bones means **uncluttered but polished**, not primitive: real
  typography, spacing and motion, little content. Quiet grey for what works;
  colour only for problems. Details on tap, not always on screen. Never lines
  through text.
* Map: **structured, deterministic tiers** (private network on top, then
  servers, computers, phones), clean rectangular regions, no force-directed
  blob. It must work for any number of devices.
* **Hardware children** (UPS, audio interface) are their own nodes cabled to
  the host (USB / power). Only **software** (Docker projects and containers)
  shares the host's box, and that box is tight.
* Dive: tap a device to zoom into it until it is its own page, then into its
  parts; breadcrumb back.
* Always mark **measured vs declared vs estimated vs unknown** (`src`);
  never show a guess like a measurement.
* Phone and tablet first. Real screenshots only, no mockups. He judges by
  what he sees on his own devices.
* Dual-boot: the system not running is normal, never a red flag.

### Known gaps (backend, being worked on)

* Docker collectors report no ICMP ping time. From 2.6.6 every computer also
  writes `peers.<id>.tcpMs` (`PeerView.tcpMs`), the TCP handshake time; show
  it when `ping` is missing (it is a different measure, so label it).
* wc-desktop reads no UPS data until its host UPower export is set up (it has
  no USB HID access by design): its UPS thing shows unknown values with a
  reason. Show the reason, not an error.
* Windows and Android write no things (USB devices) yet.

- 2026-12-14 T401, ChatGPT (chatgpt/T401-room-performance), claimed at Wilson's request. Android startup and stalled updates, GPU texture churn, desktop navigation.
- T401 handoff for [draft PR 179](https://github.com/williebob555-lab/monitor-app/pull/179). Android 15 x64 emulator opened the desktop, saved 80 distinct listings over two pages and loaded the GPU store. The installed 2.12.4 Windows app still writes scrape requests for the retired worker. The synced Pixel log has no crash trace. Verify physical Vulkan launch and tablet update recovery separately. No signed release made.
- T401 verification update. Windows x64 client built and launched with a separate profile. The production scraper ran in a standalone WebView2 test with 80 distinct results. All 48 targeted Flutter tests passed together after isolating the cold-start fixture. The optional export was skipped.

- 2026-12-14 Claude (claude/project-thread-bcamsc), at Wilson's request to continue ChatGPT's work: room cables from the desktop Inventory (core cable_inventory.dart, room Cables button, room/cable_sheet.dart). Next on the same thread: desktop Web Browser zoom, compact frame, trackpad scrolling (desk/browser.dart).
- 2026-12-14 Claude (claude/browser-zoom-*), Wilson asked: desktop Web Browser zoom, thin frame, trackpad scrolling (desk/browser.dart, DeskApp.maximized).

- 2026-12-15 T402, ChatGPT, chatgpt/T402-live-desktop. Live System and tray readings, idle clock cost and window usability after resizing. Leave Goodwill to Claude PR 183.
- T402 integrates Claude PR 183 at 8004fd9 on our branch for the no-SSH request. Sort deals also handles unsaved listings and a minimized sorter. No changes pushed to Claude branches.
- 2026-12-15 T403 claimed by ChatGPT on chatgpt/T403-deal-ranking. Automatic deal ranking and complete clipboard export.
- T403 implementation ready for review. Best deals is automatic, Matches uses Wants, and Copy all covers open and saved results. Native clipboard size limits remain device dependent.

## T404 · ChatGPT, chatgpt/T404-device-workspace, 2026-12-17

Claimed desktop telemetry tools and window reliability. No changes to room rendering or report formats.

T404 extension · ChatGPT on chatgpt/T404-device-workspace, 2026-12-17. Wilson requested desktop customization and drag-and-drop automation. Add optional when.type logic to rules v1. Old readers reject the new trigger. No schema version bump. Request core review before merging.

## T404 · Desktop handoff

Implemented on chatgpt/T404-device-workspace in draft #187. Review rules.dart and rule_eval.dart before merging. Collectors need this code to evaluate logic. Existing event, offline and unusual triggers remain editable in Setup. No release requested.
