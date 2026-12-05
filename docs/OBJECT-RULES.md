# Object rules

The room view must look like a real room. Most of that comes from the model
itself, not from a list:

- Every object is built from solid parts with real dimensions.
- Things rest on the floor, on the top of what they stand on, or on a wall.
- Cables hang from typed sockets under gravity and are stiff where real
  cables are stiff.

This page lists the rules, says where each one lives and how it is
checked. A check fails tests or the room validator, so a break is caught
before Wilson sees it. Claude and ChatGPT both follow this page (see
[COLLABORATION.md](COLLABORATION.md)).

Run every check on a real Monitor folder and the whole catalog:

```
cd lite/core && dart run tool/reality.dart /path/to/Monitor
```

## Physical rules (built into the model)

| Rule | Where it lives | Checked by |
| --- | --- | --- |
| Nothing floats. A thing stands on the floor, on a surface its centre is over, or hangs on a wall. | `landOn`, `settle` (room.dart), `settleRoom` (object_rules.dart) | `checkRoomReality` rule `supported` |
| Nothing passes into anything else. | `collisions`, `moveClear` (room.dart) | `Room.check`, `checkRoomReality` rule `solid`, editor tests after every gesture |
| Things on a surface ride with it. | `riders`, `carryRiders` (room.dart) | room_test, room_page_test desk carry |
| Everything is inside the room and under its ceiling. | `settle` | `Room.check` |
| A model is one solid: every part touches another part or the ground (a wall thing: the wall). | shape files | `checkShapeReality` rule `parts-joined` |
| A socket sits on a surface (at most 12 mm in, for a recessed jack). A plug leaves square to that surface, taken from the model's geometry, never typed by hand. | `ports`, `portSurface` (cables.dart) | `validateShape` (refuses a `dir` more than 15° off square) |
| A cable runs from a socket to a socket it fits, with one plug per socket. Reported cables pick a free socket that takes them. | `cableProblems`, `cableMismatch`, `portFor` (cables.dart) | `checkRoomReality` rule `cable-ends`; impossible cables are not drawn |
| A cable is a rope. It has a rigid plug body sized for its connector. Its strain relief boot leaves the body without bending and bends steadily more until it reaches the cable's own bend, so direction and curvature are continuous. It is never tighter than its minimum bend radius. It hangs under gravity and doesn't pass through things. | `settleCable`, `plugSize` (cables.dart) | cables_test (no bend at the plug exit, no jump in bend, minimum radius, never through the bridge) |
| A cable is not shorter than its route. A known length that is too short is drawn red with how much it is short. An estimated length never is. | `settleCable` (`shortBy`) | `checkRoomReality` rule `cable-length` |
| Rack slots fit in their rack and don't share a unit. | room.dart | `Room.check` |

## Rules physics can't express

- Name tags show only on the selected thing and the one under the pointer.
- Status shows on the objects themselves: LEDs, screens, posters, and the
  floating "!" for problems. Never on cables.
- Cables are drawn only while editing.
- Things the app placed (`guess: true`) may be moved to satisfy the rules.
  Things Wilson placed are reported, not moved.

## Reality review before showing Wilson anything

1. Run `tool/reality.dart` on the real folder. Fix or list every line.
2. Render what changed from several sides: front, both sides, back and
   above, plus close-ups of contacts and plugs. Use `cable_shot_test.dart`
   and `room_shots_test.dart`. Every model alone from six sides (front,
   right, back, left, above, below):
   `REVIEW_SHOT=/tmp/review flutter test test/review_shot_test.dart`
   (`REVIEW_ONLY=id1,id2` for a few).
3. Compare the renders with the reference photos and spec drawings in the
   project (`docs/art/`, project files). Where there is no photo, say the
   model is from dimensions only.
4. Write down anything that couldn't happen in a real room, and send it
   with the pictures.
