# Modeling standard

This is Wilson's quality bar for every equipment model, set on 2026-12-05.
It applies to Claude, to ChatGPT's spec files, and to the local-AI
modeling system. A model that misses it is not shown to Wilson. Where a
rule can be measured, it is an automatic check (see the last section),
and a recurring mistake becomes a new check.

## What a model must be

Each model is one **specific make, model and revision**: the MOTU 828
(2024), not "an audio interface". At room distance Wilson should
recognise it by its silhouette, proportions and layout. Close up, he
should see how it was made, how the parts fit together and how he would
use it.

## How to build one

1. **Start from how the real object is built.**
   - Read the maker's drawings and manual first.
   - Look at photos of the front, both sides and the back before building.
   - Model the construction you see:
     - A folded steel sleeve has a continuous bend and a believable sheet thickness.
     - An inset panel sits inside the sleeve, with a visible seam where they meet.
   - Use measurements wherever the references give them.
   - Mark anything the references leave unclear as an estimate. Each source says which values it backs (`sources`), and `basis` is `estimated` until the model is checked against a photo.
2. **Model how things fit and move.**
   - A push button needs a hole or guide in the panel, clearance around its shaft, and room to travel when pressed.
   - Rack ears sit against the mounting rails. Their screws go in the same row of rail holes the equipment really uses.
   - A jack has a visible opening and a recess, and a point where a cable plugs in (its `port`).
   - On a brass instrument, the air path runs continuously from the mouthpiece through the tubing to the bell. Each joint meets at the right diameter, and the bore tapers gradually where it changes.
3. **Match the real layout and depth.**
   - Check the count, shape, position and orientation of every control, fastener, port, label and vent.
   - Read drawings across views, so a slope on the rear stays on the rear.
   - Give chassis, cones and recesses their real depth.
   - Check markings, such as the MOTU name, against the reference.
4. **Use the approved Studio-5 bass as the visual benchmark** (`docs/art/room-style-studio-5.png`).
   - Objects are fully 3D. The pixel art lives in the silhouettes, colour clusters, textures, lettering and highlights.
   - Detail simplifies naturally at room distance and resolves smoothly as you zoom in.
   - Materials read distinctly: painted steel, rubber, polished metal, wood.
   - Detail stays attached to the object as it turns.
5. **Check your own work before showing it.**
   - Compare the front, sides, back and any relevant underside directly against the references. Then check the normal room angle and a close-up.
   - Test the real fit where it matters: rack ears on rails, a plug entering its jack, a button at both ends of its stroke.
   - Hold back a preview with a known error, so Wilson's time goes on design feedback.

## The benchmark assembly: Wilson's Tecmojo 16U rack

Every complicated assembly is held to the standard of the Tecmojo 11120102 16U
open-frame rack:

- **First check: the empty frame against the product photos.**
  - The recessed top, and the flat top and bottom frame panels, match the photos.
  - You can see how those panels fasten to the front uprights.
  - Each front upright has one column of mounting holes, shared by the frame panels and the rack accessories.
  - At each occupied hole, the mounted piece and its screw cover the opening.
- **Second check: with a shelf and the MOTU 828 installed.**
  - Each shelf is its own rack-mounted object.
  - The shelf's ears sit against the front mounting faces, with their screws centred on real rail holes.
  - The shelf tray has its full depth, and the inside bend shows where the floor turns up into the wall.
  - The 828 has its whole chassis behind the faceplate, with its ears at the mounting plane.
  - There is rear clearance with the shelf and the rest of the frame in place.
- **Views to inspect before showing it:**
  - a straight-on close-up of the screws and holes
  - a side view of the rail contact and depth
  - an angled view of the assembled rack at normal room scale

## Automatic checks

`checkModelStandard(shape)` in `lite/core/lib/src/model_standard.dart`
runs on every shape in the catalog (`lite/core/test/model_standard_test.dart`).
It also runs from `dart run tool/reality.dart`. The local-AI builder runs
the same function on everything it writes.

| Check | What fails |
| --- | --- |
| `identity` | Equipment with no maker, no model, or no source with a URL. |
| `estimates` | A `basis: spec` shape whose sources say positions are estimated: the basis must say so. |
| `rack-size` | Rack gear not 482.6 mm across the ears, or a height that is not a whole number of rack units (n × 44.45 mm, less up to 1 mm of clearance). |
| `rack-ears` | Rack gear with no `rack-ears` snap, so it can't be seated at the mounting plane. |
| `rack-holes` | Ear screw positions (`x-rack.screws`) that don't sit on EIA-310 hole centres: 465.1 mm apart, at 6.35, 22.225 or 38.1 mm in each unit. |
| `rack-depth` | Rack gear whose chassis is shallower than its stated depth, or that would hit the rear of the rack it is in. |
| `ports` | A socket that is not on the shape's surface (an existing check). |
| `parts-joined` | A part that touches nothing that holds it up (an existing check). |

Checks that need a person or photos are listed in the review for each
model (`docs/reviews/`): construction, markings, colours, and fit seen in
the close-up views.
