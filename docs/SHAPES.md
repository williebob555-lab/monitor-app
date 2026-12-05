# Shapes: making things for the room without code

Wilson (2026-12-01): "a standardized system of modelling in order to create
new objects without explicit coding ... primitives, colors, textures ...
that I can task you or even my smaller local model to use to faithfully
recreate a real item". And: "you can use online information to create
object sets of a lot of popular equipment in bulk".

A **shape** is one small JSON file describing what a thing looks like. A
room (or a project space) **places** shapes: where, which way it faces, how
big, and which device it stands for. The room view draws any valid shape;
nothing about a speaker or a NAS is in the code.

Format reference: lite/FORMAT.md "Shapes". Code: `lite/core/lib/src/shape.dart`.

## Building a model for the pixel-art room

1. Start with the front, side, and back of the real object. For equipment,
   get the bottom view if that's where a connector, foot, mount, or release
   lives. Save the sources and mark what you measured, read, or estimated.
2. Draw the silhouette before adding decoration. Use a plain solid for a
   regular case, a shaped solid for a curved contour, and a closed mesh
   for a shape that changes in all three directions. Place both ends of
   a slender part where they really attach. Build the controls, jacks,
   panels, and supports that change the silhouette as solids.
3. Paint identifying surfaces in a small set of colors. Use clusters of
   pixels for wood grain, woven fabric, rubber and metal, with a tighter
   highlight on polished surfaces and a broader muted highlight on matte
   ones. Continue the same grain across one body. Leave enough space
   around each jack or control for it to read at room distance.
4. Check the shape in the app preview. Turn through the front, sides,
   back, and bottom, and place it in a room. Compare identifying details
   at room distance and close up. Check the clearance under moving parts,
   what touches the stand or surface, and whether each port is reachable.

Use **Make one → Start from an outline** to build a solid without entering
a shape file. Enter the outside dimensions, choose the material, and tap
points around the front. **Preview in 3D** builds both sides, the depth,
and a beveled edge. Drag the result to check it, then use **Save to my
shapes**.

For a local model, use **Describe it** in the same editor. Give it the
object's real dimensions, the front and rear hardware, the material and
finish, and the references you want it to follow. The request includes
the contour instructions. A model can draft the shape file directly
with the recipe below. It can use the existing panel textures by name.
New painted PNGs can be added to the app's shape-face assets.

### Reuse a recessed socket assembly

Choose **Make one → Start with a recessed socket** for a rectangular
enclosure with one round front or back recess. Set the enclosure size,
finish, socket center, opening diameter and depth in millimetres.
Measure the center from the front-facing left edge and from the bottom
even when the socket is on the back. Select a cable port when you know
the connector kind. Rotate the result and save it like any other shape.

The local model can supply these same measurements through **Describe it**.

```json
{
  "assembly": "recessed-socket",
  "id": "input-box", "name": "Input box", "size": [100, 60, 35],
  "basis": "estimated", "material": "black-metal",
  "socket": {"face": "front", "at": [35, 17], "diameter": 6.35, "depth": 9, "kind": "jack-635"}
}
```

The builder makes the actual opening, bevel and seated liner, checks
clearance and port direction, and produces an ordinary shape. Its parts,
meshes and port are available in the shape editor after preview. Only
the expanded shape is saved. Materials are `black-metal`, `dark-plastic`,
and `brushed-metal`. Keep `kind` inside `socket` optional.

### Solid artwork in a shape file

Each extension names one of the shape's existing parts, which gives its
dimensions, position, rotation and base material in the usual way. The
positions below are fractions of the part's dimensions. Zero is the
left edge, back edge, or bottom. One is the opposite edge.

```json
{
  "v": 1,
  "id": "beveled-wood-sample",
  "name": "Beveled wood sample",
  "kind": "box",
  "size": [260, 42, 340],
  "basis": "estimated",
  "parts": [
    {
      "id": "body", "shape": "box", "at": [0, 0, 0], "size": [260, 42, 340],
      "color": "warm.3", "faces": {"front": "wood", "back": "wood"}
    }
  ],
  "x-pixel-profiles": [
    {
      "part": "body", "bevel": 0.14,
      "outline": [[0.12, 0], [0.88, 0], [1, 0.25], [0.74, 1], [0.22, 0.9], [0, 0.52]]
    }
  ]
}
```

- `x-pixel-profiles` closes each simple outline of 3–160 unique `[x,z]`
  points using the part's depth. Give each of the at most eight profiles
  a different part. `bevel` is a fraction from 0 to 0.4.
- `x-pixel-rods` builds a closed round cross section along a `path` of
  2–8 `[x,y,z]` points. Set `diameter` as a fraction of the part's smallest
  dimension, above 0 and up to 0.5. Up to 24 rods can share an envelope.
  Use this for strings, bars, tubing and hardware that changes direction.
- `x-pixel-meshes` accepts up to four meshes with distinct `part` names,
  `vertices` as normalized `[x,y,z]` points, and `triangles` as triples of
  zero-based vertex indices. Each mesh is one closed solid with 4–256
  vertices and 4–512 consistently wound triangles. Use the part's color
  for the surface and add separate textured parts for faceplates or
  identifying hardware. Join vertices along seams before exporting.
- Leave the regular part dimensions in the file. The room still uses
  them for placement, fitting, and picking. The solid artwork controls
  visible geometry and occlusion within the object.

The [Studio-5 source](../lite/shapes/library/schecter-stiletto-studio-5.json)
shows a continuous drawn body, a second profile for the headstock, five
three-dimensional strings tied to the bridge, nut and tuning posts,
and separate hardware. For a simpler rectangular case, the
[Fender combo](../lite/shapes/library/fender-rumble-40-v3.json) shows how
to build the case and recess the controls, then paint its front, rear and
top materials.

### Warehouse shelf and original BX5a

`warehouse-wire-shelf` is an original 1200 × 480 × 1560 mm fixture with
four wire decks, matching trusses and split-sleeve collars. The `surface`
snaps describe each deck's height and the usable area between the posts.
The room currently uses the highest snap when a general object is set on
the shelf. The lower snap coordinates are available to placement tools.

`m-audio-bx5a` keeps the 176 × 200 × 250 mm size from the original
manual. The black cabinet has the original one-piece silver driver plate,
separate driver solids, and a rear vent that opens into the shell. The
original `input` port id still identifies XLR. `trs-in` and `ac-in` identify
the other rear sockets. The modeled rear duct extends about 115 mm into
the cabinet. The center of the conical woofer sits about 24 mm behind its
rolled surround. The driver, duct and hardware dimensions are model
estimates. The outer cabinet size is from the original manual.

Add the tag `mesh surface artwork` to opt into continuous `panel:<name>`
texture on triangles. Each triangle samples the matching region of the
part's front, back, or side artwork. A single front or rear image can
wrap around a cone or recessed lip. Use individual top and side images
for a cabinet. The model geometry defines silhouettes and depth.

### Actual rack hardware

The Tecmojo 16U cover sits below the frame and its cable grommets open
through the panel. The 14-inch shelf and the version with rear support
brackets are separate accessories. Use the `rack` snaps to line up the
ear and frame surfaces. The `motu-828-2024` model uses the same product
id as existing slots and its front ear snap sets the installed depth.

### Studio and retail furniture

- `maple-studio-worktable` has a maple worktop, teal frame, shallow drawer
  and a supported rear cable tray. The worktop snap is at 754 mm.
- `walnut-display-table` has a walnut top and lower deck on vermilion
  frames. The deck and top snaps are at 179 and 545 mm.
- `claret-display-case` has three open bays over two drawers, brass shelf
  edges and woven lining. The bays have snaps at 393, 788 and 1183 mm.
- `walnut-guitar-wall` is a freestanding slatwall with three foam-lined
  yokes. The yokes are 470 mm apart. Attach the instrument to the display
  and set its offset so the headstock seats above the arms. The wall
  snap locates the back of the fixture.

## The file

```json
{"v": 1, "id": "yamaha-hs5", "name": "Yamaha HS5", "kind": "speaker",
 "size": [170, 222, 285],
 "basis": "spec",
 "sources": [{"url": "https://ca.yamaha.com/en/products/contents/proaudio/musicianspa/products_studio_monitor.html",
              "what": "dimensions", "seen": "2026-12-01"}],
 "maker": "Yamaha", "model": "HS5",
 "palette": {"body": "grey.1", "baffle": "grey.2"},
 "parts": [
   {"id": "body",   "shape": "box",   "at": [0, -5, 0],  "size": [170, 212, 285], "color": "body"},
   {"id": "baffle", "shape": "panel", "at": [0, 106, 0], "size": [170, 10, 285],  "color": "baffle",
    "faces": {"front": "cone"}}
 ]}
```

* **Frame.** Millimetres. x runs across the front (left to right as you
  face it), y from the back toward the front, z up from the bottom. `size`
  `[w, d, h]` is the box the whole thing fits in, centred on x and y, from
  z 0. A part's `at` is the centre of the part's bottom.
* **Primitives** (`shape`): `box`, `rbox` (rounded corners, `r` mm),
  `cylinder` (`sides` 6-24, an ellipse in w x d), `wedge` (top slopes down
  to the front; `low` is the front's height as a fraction of the back's),
  `panel` (a thin box, for fronts that carry a decoration). `rot` turns a
  part about z. `taper` (box, rbox, cylinder) sizes the top as a fraction
  of the bottom: 0.3 makes a cone-ish lamp shade or tree, 1.25 a pot wider
  at the top, 0.25 a pedestal foot. Taper, curves and many small parts
  make things look like themselves instead of like boxes (Wilson
  2026-12-01: "they are all just boxes"). The cozy set in
  `lite/shapes/library/` shows how: chairs, rugs, a bed, plants, a lamp,
  a clock, a plush.
* **Colour** (`color`): a name from the shape's `palette`, or directly
  `ramp.step` from the style kit (lite/style/palette.json: grey 0-13, warm,
  blue, cyan, green, lime, amber, orange, red, violet, pink; 0 darkest), or
  `#rrggbb`, which is drawn as the nearest palette colour so everything
  stays in one style. Light and shade are added by the room view (tops
  lighter, faces turned away darker): give the colour of the material.
* **Decorations** (`faces`: face -> decoration): `front back left right
  top bottom side all`. Decorations: `screen` (a monitor: shows the linked
  computer live), `glass` (phone/tablet/laptop screen, lit when the device
  is up), `rack` / `rack-rear` (rails and slots), `tower` (bezel, vent,
  power light), `led` (status light of the linked device), `keys`,
  `grille`, `mesh`, `vent`, `cone` (woofer and tweeter), `ports` (network
  ports with link lights), `bays` (drive bays), `knobs` (knobs and a small
  display), `wood`, `label` (its name), `rug`, `books` (a row of spines),
  `picture` (a framed landscape), `face` (eyes and a smile), `clock` (the
  real time), `stripes`, `poster` (a computer's containers as shipping
  containers), `drawers` (a file service's cabinet), and `panel:<name>`: pixel-art
  panel from the panel pipeline (`panels/<name>/`), the faithful way to
  draw a real front.
  A compound shape with the `fine detail` tag gets a single dark outer
  outline behind its parts. Use it for joined surfaces, where outlining the
  individual parts would put dark seams across the finished object.
* **Snaps**: `surface` (things stand here: shelves, desk tops; `at` and
  `size [w, d]`), `rack` (19-inch rails), `wall`, `stack`.
* **How it knows its sizes** (`basis`): `measured` (someone measured it),
  `spec` (a published spec sheet: at least one source with a `url` is
  required), `estimated`, `guess`. `sources` say where each came from and
  when it was read; the preview shows them and links them. The two never
  look alike: measured and spec sizes are shown green, the rest amber.
* **Strict.** Unknown fields are refused (`x-` fields are kept for tools),
  as are colours not in the palette, unknown decorations, parts outside
  `size`, a `spec` with no link. Each reason is one sentence naming the
  field and what is allowed, so a person or a model can fix it.

## Placing a shape

A room object names its shape: `{"id": "hs5-left", "kind": "speaker",
"shape": "yamaha-hs5", "at": [400, 300], "size": [170, 222, 285], "on":
"desk", "observes": null}`. Its `size` stretches the shape (a 1.8 m desk
from the 1.4 m `desk` shape keeps its look). Without `shape`, the shape
named like its `kind` is used (`desk`, `rack`, `monitor` ...), else a box.
Moving and turning are the room editor's drag and Turn.

## Where shapes come from

1. **Built in** (`builtinShapes`, mirrored in lite/shapes/builtin.json):
   the furniture (rack, desk, table, corner desk, shelf, monitor, tower,
   laptop, phone, tablet, speaker, box, lamp) and the templates below.
2. **Equipment sets, from published spec sheets** (bulk). A spec list is a
   CSV, one line per product: `id,name,template,w,d,h,maker,model,kind,
   color,url,seen,basis,note`. Each line resizes a **template** (`nas`,
   `mini-pc`, `switch`, `router`, `ups`, `audio-interface`, `keyboard`,
   `studio-monitor`, `single-board`, or any shape) to the published size
   and records the page as its source (`shapesFromSpecs`). A line that
   doesn't make a valid shape is reported, never half made.
   The bundled set is lite/shapes/sets/equipment.csv -> 
   lite/app/assets/shapes/equipment.json (regenerate: `cd lite/core &&
   UPDATE_SHAPES=1 dart test test/shape_test.dart`; the test fails while
   they differ). Every line was read from the page it cites on the date it
   gives; a size not printed on the page was left out rather than guessed
   (Raspberry Pi 5 and the CyberPower CP1500PFCLCD are not in it for that
   reason). Where the maker's page wouldn't load, a retailer's or
   reviewer's spec table is cited instead and the note says so (18
   products: NAS, mini PCs, switches, a gateway, UPSes incl. the rack
   CyberPower OR500LCDRM1U, audio interfaces incl. the MOTU 828, studio
   monitors, a monitor, a keyboard). To add equipment: look up the maker's spec page, add a line,
   regenerate. Wilson can drop his own CSV in the inbox the same way.
3. **The shared folder** (`model/shapes/<id>/shape.json`, versioned like
   items). Anything dropped in `<root>/shapes/inbox/`: a shape, a set
   (`{"set", "name", "shapes": [...]}`) or a spec list (`.csv`) is checked
   by the app on opening the room and by the computer that runs the panel
   inbox; good shapes go into `model/shapes/`, a file with problems is
   moved to `shapes/inbox/rejected/` with `<name>.problems.txt` (its good
   shapes are still taken in).
4. **Made in the app**: room editor -> More things -> Make one. The file is
   checked as you type and the preview turns under your finger once it is
   valid. "Describe it" asks the local model (below).
5. **The local model** (an `ai/requests` request of kind `shape`, answered
   by wc-alpha or wc-beta's Ollama, docs in lite/core/lib/src/ai.dart). The
   prompt is `shapePrompt` (this format, the decorations, the palette and
   one example). The answer is checked with the same validator; a refused
   first answer is sent back once with its reasons; what comes back is a
   valid `shape`, or `problems` with the `draft` to fix by hand. Nothing
   unchecked ever reaches a room.

## Spaces

A room file has `layout`: `corner` (two walls, the main room) or `open`
(floor only: a project area, a workbench). The space switcher is the
room's name at the top; "New project space" makes an open one. Spaces are
separate files in `model/rooms/`, the corner room listed first.

## Measured equipment recipes

Use the worked [Radial ProDI](../lite/shapes/examples/radial-prodi.json)
for folded cases and [Shure SM57](../lite/shapes/examples/shure-sm57.json)
for turned bodies. Keep a product's editable recipe beside its source
observations. The recipe compiles into the existing shape format and
uses the room's normal pixel renderer at every angle.

1. Start with the exact model and maker's dimensions. Measure or estimate
   controls and sockets from the corresponding face. Mark which numbers
   are estimates in the source notes. A blank source or an invented
   dimension provides no evidence.
2. Start with "Make one" in the room. Paste the recipe, or describe the
   measured facts and choose "Draft measured equipment". A case takes
   wall thickness, panel inset, material and optional open side. A turned
   body starts at one diameter and takes axial bands by length, end
   diameter and finish. A band can include a fourth value of "ribbed".
   The compiler builds the case or turns the bands. The model supplies
   only the measurements and named options. Small models work best with
   the values grouped under size, body and features as in the examples.
3. List sockets, knobs and buttons on their actual mounting face. Front
   and back use signed x and height above the base. Positive x points
   right when facing the front and left when facing the rear. A socket
   takes bore and depth, a connector type, and optional hex collar
   width. A knob or button takes width, height and projection. Set round
   on each button to true or false.
   The turned body supports a centered bottom socket.
4. Record separate observations from the maker's drawing or orthogonal
   photos. The reference envelope uses the same millimetres. Each probe
   specifies a view, across and up coordinates, and the first part the
   ray should hit. A null part requires empty space. An optional near
   and far depth interval verifies a recess. Include positive probes
   on perpendicular axes and check a visible feature, a recess, and
   the outside edge when the evidence supports it.
5. Compile the recipe and reference together. Displaced parts and the
   wrong depth can fail even when the shape itself is valid. Paste the
   full checked record into the editor to preview and save it. For work
   on the bundled library, export the reviewed shape into the library
   using the regular bundle workflow below. Keep the editable recipe
   and source observations for subsequent revisions.

Run from lite/core.

    dart run bin/shape_check.dart ../shapes/examples --out ../app/.dart_tool/equipment-trials --svg ../app/.dart_tool/equipment-trials

A recipe by itself is a draft. The reference check verifies selected
observations, and the source cannot be verified by the compiler. Inspect
the final room render against the references and the approved Studio-5
at room scale before sharing. The initial templates cover these two
body families. A new physical family needs a reusable builder and its
own failure cases. Complex mixer decks, rack joints and routed brass
instruments still need their own builders.

## Checking and seeing a shape without the app

```
cd lite/core
dart run bin/shape_check.dart ../shapes/library/desk-plant.json --svg /tmp/shapes
```

It checks a shape, a set or a spec list (.csv), or every one in a folder,
exactly as the app does. It prints one `OK` line per good shape and one
sentence per problem, and exits 1 when anything is wrong. With `--svg` it
draws each good shape twice, from the front left (`<id>.svg`) and straight
on (`<id>-front.svg`): faces in their palette colours, lit like the room
view, with each decoration's name written on the face it is on (the app
draws the decorations themselves). Open the SVG in any browser.

## Adding a modelled shape to the app

One shape per file in `lite/shapes/library/<id>.json`, named by its id
(not a built-in id). Then bundle them:

```
cd lite/core
UPDATE_SHAPES=1 dart test test/shape_test.dart
```

That writes `lite/app/assets/shapes/library.json`, which shows in the
room editor's tray as "Modelled". The test fails while a file is invalid
or the bundle is out of date, so CI catches both.
`lite/shapes/library/desk-plant.json` is a worked example (cylinders, a
wedge, its own palette, `basis: guess`).

Recipe for a real product:

1. Find the maker's spec page. Read `size [w, d, h]` off it: w across the
   front, d front to back, h up. Write the page in `sources` with `what`
   and the date in `seen`, and set `basis: spec`. With no page, use
   `estimated` and say how you estimated in a source `note`. Never take a
   size from memory.
2. Build it from parts from the bottom up. Each part's `at` is the centre
   of its bottom, and everything must fit inside `size`. Use `panel` for a
   front that carries a decoration.
3. Name the colours in `palette` (`ramp.step`, or `#hex` snapped to the
   palette) and give each part one.
4. Put decorations on faces (`front: ports`, `front: bays`, `top: keys`,
   ...) and add `snaps` where things stand on it (`surface`) or where it
   hangs (`wall`).
5. Run `shape_check` with `--svg`, look at the pictures, and fix what's
   wrong. Then bundle with `UPDATE_SHAPES=1`.

For a control-heavy device, use a straight-on manufacturer photo of the
exact model to map the centers of the display, knobs, buttons, and jacks.
Check the count and placement against the reference before reviewing an
angled render. A `panel:<name>` face can also use a bundled static PNG in
`lite/app/assets/shape_faces/<name>.png`. The app draws it without
smoothing. Use the shared palette for the art and name any sample display
or indicator state in the shape's source note.

For a modeled rack, set `kind: rack` and include its published unit count as
a tag such as `16u`. The room editor's **Rack model** field applies the
model at its catalog dimensions and preserves the rack's ID and slots. An
`open-frame` rack draws its structural pieces directly. Its part with the
`rack` and `rack-rear` decorations still carries the installed faceplates.
The current slot geometry uses a common rack offset. The Tecmojo frame and
its removable 1U shelf are separate catalog shapes with rack snap points.
Mounting the shelf's full tray as a slot still needs core accessory support.

## Asking Claude for a set

"Make shapes for <products>" means: find each maker's spec page, read the
dimensions off it (never from memory), add a line per product to a spec
list with the page and the date, pick the template closest to the thing,
regenerate, and look at the result in the preview. Sizes that the page
doesn't state are left out or marked `estimated` with a note.
