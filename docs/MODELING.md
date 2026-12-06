# Modeling: from facts to a checked 3D model

Wilson (2026-12-05): "make a system for modeling that I can point at a
locally run model (low level that can run on my rx6600) and it produce
correct and good looking models."

Small models are poor at 3D coordinates and arithmetic, and good at reading
a page and filling a form. So the model never places geometry:

```
page text ──► local model ──► fact sheet ──► spec ──► builder ──► model ──► checks ──► review renders
 (Source:      (fills a       (schema-       (units,    (standard    (shape     (format, solids,
  lines)        form)          constrained)   counts)    parts, real   file +     sockets, nothing
                                                         construction) faces)    floats, standard)
     ▲                                                                              │
     └──────────────── every problem goes back as a plain sentence ◄────────────────┘
```

- **Fact sheet** (`factSheetSchema`, `lite/core/lib/src/modeling/llm.dart`):
  name, maker, model, rack or desktop, the size *as printed with its unit*,
  colours, and each face's parts as kind + label + count + row. The server
  holds the answer to this JSON schema, so it can't be malformed.
- **Spec** (`lite/shapes/specs/<id>.json`, the format in
  [COLLABORATION.md](COLLABORATION.md) section 1): code converts units,
  expands counts into numbered parts and lays unplaced parts out by row.
  ChatGPT writes specs directly; a person can too.
- **Checks on the spec** (`checkSpec`, `ungroundedNumbers`): every number
  cites a source; a size marked `spec` must appear in the source text (in
  mm, cm or inches); parts sit on their face and don't overlap (round parts
  by their circles); rack gear is 482.6 mm and a whole number of units.
- **Builder** (`buildModel`, `modeling/build.dart`, with the parts kit in
  `modeling/kit.dart`): every XLR, jack, knob and button is the same
  standard part at its real size everywhere. Rack gear is a faceplate with
  ears (slots on the EIA-310 hole centres), a folded steel tray under a
  folded lid whose skirts lap outside it, and a rear panel set into the
  sleeve. Desk gear is the same sleeve with inset front and rear panels on
  rubber feet. Jacks get rings with open holes, knobs skirts and caps,
  labelled buttons their own painted caps standing in clearance holes. The
  faces are painted with the panel-art sprites. Every guess (faceplate
  thickness, ear slots, chassis width, positions laid out by row) is
  written into the model's `x-built.notes`.
- **Checks on the model** (`makeModel` → `checkBuilt`): the same
  `validateShape`, solids reader, `checkShapeReality` and
  `checkModelStandard` the app and catalog use. Nothing half-checked
  leaves.

## Pointing it at a local model

Any of these servers works; the default is Ollama at `127.0.0.1:11434`.

- **Ollama** (recommended): its own `/api/chat` constrains answers to the
  schema. On an RX 6600 (8 GB, gfx1032) under Linux, either run Ollama
  with Vulkan (`OLLAMA_VULKAN=1 ollama serve`) or with ROCm and
  `HSA_OVERRIDE_GFX_VERSION=10.3.0`. Then `ollama pull qwen3:8b` (about
  5 GB at Q4, fits with room for the context).
- **llama.cpp** (`llama-server`), **LM Studio**, **vLLM**: anything with
  the OpenAI chat API and `response_format` json_schema. Give
  `--endpoint http://host:port/v1`.

Command line (from `lite/core`):

```
# A spec someone wrote -> model, faces and panel art (add --install to put
# it in lite/shapes/library and lite/app/assets/shape_faces)
dart run bin/model_make.dart ../shapes/specs/motu-828-2024.json --out /tmp/models

# Page text -> local model -> spec -> model
dart run bin/model_make.dart --ask page.txt --id maker-model \
    --endpoint http://127.0.0.1:11434 --model qwen3:8b --out /tmp/models

# Scorecard: how well a model reads the pages we have checked specs for
dart run bin/model_make.dart --eval ../shapes/eval --model qwen3:8b
```

`page.txt` is the text copied from maker pages and manuals, each page
starting with its address:

```
Source: https://maker.example/product/specs
What: dimensions and rear panel
Seen: 2026-12-05
...the page text...
```

In the app, **Make one → Describe it** sends the same text (an optional
`Id: maker-model` line names the model) to the computer with the model
(`ai/requests`, see `ai.dart`). The answer carries the checked shape, its
spec and notes, and the painted faces are written to `panels/<name>/` in
the Monitor folder, where the room finds them by name.

## Positions

Text rarely says where a jack is. A spec from text gets its parts laid
out by row and says so in the notes. Exact positions come from a
straight-on maker image read against a millimetre grid (`basis: photo`),
the way `motu-828-2024.json` was made, or from a dimensioned drawing
(`measured`).

## Review before anyone sees it

```
cd lite/app
MODEL_REVIEW=/tmp/models REVIEW_OUT=/tmp/review flutter test test/model_review_test.dart
```

Front and back straight on (wide enough to crop close-ups of ears and
jacks), both sides, above, below, two three-quarter views and one at room
distance, drawn by the room's own painter.

## The scorecard

`lite/shapes/eval/<id>/source.txt` is page text for a product whose spec in
`lite/shapes/specs/<id>.json` has been checked. `--eval` asks the model for
each, then scores sizes (within 1 %), rack or desktop, and parts by kind and
count on each face. Every spec ChatGPT writes with the page text it read
can become a case. Run it for each model you're choosing between.
