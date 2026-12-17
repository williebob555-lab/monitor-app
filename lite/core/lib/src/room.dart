import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'model.dart';
import 'report.dart';
import 'room_view.dart';
import 'shape.dart';
import 'topology.dart';

/// Rooms (FORMAT.md "Rooms"): `model/rooms/<id>/room.json`, versioned like
/// items. A room is the floor plan the room view draws: two walls meeting
/// at the corner the camera looks into, and the things standing in it
/// (racks, desks, monitors, computers), each linked to the device or thing
/// whose telemetry it shows.
///
/// Coordinates are millimetres, measured from that corner as seen in the
/// room view: `a` along the left wall, `b` along the right wall, `z` up from
/// the floor. The room's other two sides are open (cut away), so nothing
/// ever hides behind a wall.
const roomStates = ['active', 'archived'];

/// Space layouts: `corner` (two walls, the other two sides cut away so
/// the overhead view sees in), `open` (floor only) and `closed` (four
/// walls and a ceiling: a space you stand inside in first person, like
/// the music store; seen from above, the walls and ceiling facing away
/// from the camera are not drawn).
const roomLayouts = ['corner', 'open', 'closed'];

/// Kinds the room view draws as something specific. Any other kind is kept
/// and drawn as a plain box.
const roomKinds = [
  'rack', 'desk', 'corner-desk', 'shelf', 'table', 'monitor', 'tower', 'laptop',
  'phone', 'tablet', 'speaker', 'box', 'door', 'window', 'poster', 'file-cabinet',
];

/// Finishes for the floor and the two walls: id -> name. The room view
/// draws each as its own small pixel pattern. Unknown ids are kept and
/// drawn as the default.
const floorFinishes = {
  'planks-oak': 'Oak planks',
  'planks-dark': 'Dark planks',
  'tiles-grey': 'Grey tiles',
  'checker': 'Checkerboard',
  'carpet-blue': 'Blue carpet',
  'carpet-grey': 'Grey carpet',
  'concrete': 'Concrete',
};
const wallFinishes = {
  'paint-grey': 'Grey paint',
  'paint-warm': 'Warm white paint',
  'paint-blue': 'Blue paint',
  'brick': 'Brick',
  'wood-panels': 'Wood panels',
  'acoustic-foam': 'Acoustic foam',
  'stripes': 'Striped wallpaper',
  'paint-white': 'White paint',
};

/// Whose a thing is: real gear he has, something he could buy (it wears a
/// price tag), or virtual furniture (decoration, never real).
const ownStates = ['owned', 'buy', 'virtual'];

/// Kinds that hold rack slots.
const rackKinds = {'rack'};

/// Height of one rack unit in mm (EIA-310).
const rackUnitMm = 44.45;

/// One rack slot: what sits in units [u] (bottom, top; U1 is the bottom).
class RackSlot {
  RackSlot({required this.u, this.name, this.observes, this.panel, this.product, this.face = 'front', Map<String, Object?>? extra}) : extra = extra ?? {};

  /// Rack units it occupies, bottom first: (1, 2) is U1-U2.
  (int, int) u;
  String? name;

  /// The device or thing id in devices/ whose telemetry this is.
  String? observes;

  /// Panel art to draw: a name under `<root>/panels/` ([panel]) or a
  /// product id whose `model/products/<id>/panel/` to use ([product]).
  String? panel, product;
  String face;
  final Map<String, Object?> extra;

  int get units => u.$2 - u.$1 + 1;

  static const _known = {'u', 'name', 'observes', 'panel', 'product', 'face'};

  static RackSlot? fromJson(Object? j) {
    if (j is! Map) return null;
    final u = j['u'];
    if (u is! List || u.length != 2 || u[0] is! int || u[1] is! int) return null;
    final lo = u[0] as int, hi = u[1] as int;
    if (lo < 1 || hi < lo) return null;
    String? s(String k) => j[k] is String && (j[k] as String).isNotEmpty ? j[k] as String : null;
    return RackSlot(
      u: (lo, hi),
      name: s('name'),
      observes: s('observes'),
      panel: s('panel'),
      product: s('product'),
      face: j['face'] == 'rear' ? 'rear' : 'front',
      extra: {for (final e in j.entries) if (e.key is String && !_known.contains(e.key)) e.key as String: e.value},
    );
  }

  Map<String, Object?> toJson() => {
        ...extra,
        'u': [u.$1, u.$2],
        if (name != null) 'name': name,
        if (observes != null) 'observes': observes,
        if (panel != null) 'panel': panel,
        if (product != null) 'product': product,
        if (face != 'front') 'face': face,
      };
}

/// One thing standing in the room.
class RoomObject {
  RoomObject({
    required this.id,
    required this.kind,
    required this.name,
    required this.a,
    required this.b,
    this.z = 0,
    required this.w,
    required this.d,
    required this.h,
    this.rot = 0,
    this.on,
    this.observes,
    List<String>? alsoObserves,
    this.shows,
    this.item,
    this.units,
    List<RackSlot>? slots,
    this.guess = false,
    this.shape,
    this.own,
    Map<String, Object?>? extra,
  })  : alsoObserves = alsoObserves ?? [],
        slots = slots ?? [],
        extra = extra ?? {};

  final String id;
  String kind, name;

  /// Centre of its footprint on the floor (mm from the corner).
  double a, b;

  /// Bottom above the floor, or above the top of [on] when set.
  double z;

  /// Width (across its front), depth (front to back) and height, mm.
  double w, d, h;

  /// Which way its front faces, degrees: 0 = away from the left wall (its
  /// back against it), 90 = away from the right wall, 180 and 270 toward
  /// them. Anything in between is allowed (a corner desk at 45).
  double rot;

  /// The object it stands on (a monitor on a desk). Its bottom is then that
  /// object's top plus [z].
  String? on;

  /// The device or thing id whose telemetry it is; [alsoObserves] the other
  /// systems of a dual-boot machine.
  String? observes;
  final List<String> alsoObserves;

  /// A monitor's picture: the device whose screen it shows.
  String? shows;

  /// The model item it is (model/items/), if any.
  String? item;

  /// A rack's height in units, and what is in it.
  int? units;
  final List<RackSlot> slots;

  /// Placed by [starterRoom] from device files, not measured: the app
  /// asks the person to check it. Cleared when they move or size it.
  bool guess;

  /// The shape file it is drawn with (model/shapes/, built-in or an
  /// equipment set), stretched to [w] x [d] x [h]. Null: the shape named
  /// like its [kind].
  String? shape;

  /// Whose it is (Wilson 2026-12-03): `owned` (real gear he has), `buy`
  /// (could buy: wears a price tag) or `virtual` (decorative, not real).
  /// Null: not marked, read as [ownership]'s default.
  String? own;

  /// What it sells as: the product id its price tag reads (`product` in
  /// the file), else its shape.
  String? get product => extra['product'] is String ? extra['product'] as String : shape;

  /// [own], or `owned` when unmarked (what stood in a room before the
  /// store was his).
  String get ownership => own ?? 'owned';
  final Map<String, Object?> extra;

  static const _known = {'id', 'kind', 'name', 'at', 'size', 'rot', 'on', 'observes', 'alsoObserves', 'shows', 'item', 'units', 'slots', 'guess', 'shape', 'own'};

  static RoomObject? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], kind = j['kind'], at = j['at'], size = j['size'];
    if (id is! String || !validModelId(id) || kind is! String || kind.isEmpty) return null;
    List<double>? nums(Object? l, int n) => l is List && l.length >= n && l.take(n).every((x) => x is num && x.isFinite)
        ? [for (final x in l.take(n)) (x as num).toDouble()]
        : null;
    final p = nums(at, 2), s = nums(size, 3);
    if (p == null || s == null || s.any((x) => x <= 0)) return null;
    final z = at is List && at.length > 2 && at[2] is num ? (at[2] as num).toDouble() : 0.0;
    // A laptop saved at the old default size (lid straight up) was never
    // sized by hand: it takes today's, lid open the way a real one stands.
    if (kind == 'laptop' && s[0] == 330 && s[1] == 230 && s[2] == 220) s.setAll(0, [defaultSizes['laptop']!.$1, defaultSizes['laptop']!.$2, defaultSizes['laptop']!.$3]);
    String? str(String k) => j[k] is String && (j[k] as String).isNotEmpty ? j[k] as String : null;
    return RoomObject(
      id: id,
      kind: kind,
      name: str('name') ?? id,
      a: p[0],
      b: p[1],
      z: z,
      w: s[0],
      d: s[1],
      h: s[2],
      rot: j['rot'] is num ? (j['rot'] as num).toDouble() % 360 : 0,
      on: str('on'),
      observes: str('observes'),
      alsoObserves: [if (j['alsoObserves'] is List) for (final x in j['alsoObserves'] as List) if (x is String) x],
      shows: str('shows'),
      item: str('item'),
      units: j['units'] is int && (j['units'] as int) > 0 ? j['units'] as int : null,
      slots: [if (j['slots'] is List) ...(j['slots'] as List).map(RackSlot.fromJson).whereType<RackSlot>()],
      guess: j['guess'] == true,
      shape: str('shape') != null && validModelId(str('shape')!) ? str('shape') : null,
      own: ownStates.contains(j['own']) ? j['own'] as String : null,
      extra: {for (final e in j.entries) if (e.key is String && !_known.contains(e.key)) e.key as String: e.value},
    );
  }

  Map<String, Object?> toJson() => {
        ...extra,
        'id': id,
        'kind': kind,
        'name': name,
        'at': [_r(a), _r(b), if (z != 0) _r(z)],
        'size': [_r(w), _r(d), _r(h)],
        if (rot != 0) 'rot': _r(rot),
        if (on != null) 'on': on,
        if (observes != null) 'observes': observes,
        if (alsoObserves.isNotEmpty) 'alsoObserves': alsoObserves,
        if (shows != null) 'shows': shows,
        if (item != null) 'item': item,
        if (units != null) 'units': units,
        if (slots.isNotEmpty) 'slots': [for (final s in slots) s.toJson()],
        if (guess) 'guess': true,
        if (shape != null) 'shape': shape,
        if (own != null) 'own': own,
      };

  /// Every telemetry id this object stands for.
  Iterable<String> get ids => [if (observes != null) observes!, ...alsoObserves];

  /// Unit vector its front faces, in (a, b).
  (double, double) get front {
    final r = rot * math.pi / 180;
    return (math.sin(r), math.cos(r));
  }

  /// Unit vector across its front, left to right as you face it.
  (double, double) get across {
    // Standing in front of it and looking at it: for rot 0 that is toward -a.
    final (fa, fb) = front;
    return (-fb, fa);
  }

  /// The four floor corners of its footprint, (a, b).
  List<(double, double)> footprint() {
    final (fa, fb) = front;
    final (xa, xb) = across;
    final hw = w / 2, hd = d / 2;
    return [
      for (final (sx, sy) in const [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)])
        (a + xa * hw * sx + fa * hd * sy, b + xb * hw * sx + fb * hd * sy),
    ];
  }

  RoomObject copy() => RoomObject.fromJson(jsonDecode(jsonEncode(toJson())))!;
}

/// Rounds to 0.1 mm for the file.
num _r(double v) {
  final x = (v * 10).roundToDouble() / 10;
  return x == x.roundToDouble() ? x.round() : x;
}

/// A room: its size and everything in it.
class Room implements Versioned {
  Room({
    required this.id,
    required this.name,
    this.state = 'active',
    this.left = 3600,
    this.right = 3600,
    this.height = 2500,
    List<RoomObject>? objects,
    this.layout = 'corner',
    this.place = 'home',
    this.floor = 'planks-oak',
    this.wallLeft = 'paint-grey',
    this.wallRight = 'paint-grey',
    this.rev = 0,
    this.by,
    this.time,
    Map<String, Object?>? extra,
  })  : objects = objects ?? [],
        extra = extra ?? {};

  @override
  final String id;
  String name;

  /// Where this space is (Wilson 2026-12-01: his home now, his dorm later):
  /// `home` unless the file says otherwise. A new place is just new room
  /// files with its name; a device belongs to the place whose room has it,
  /// and moves by being placed in another place's room.
  String place;
  @override
  String state;

  /// Length of the left wall, the right wall, and the ceiling height (mm).
  double left, right, height;
  final List<RoomObject> objects;

  /// A space is laid out as a `corner` (two walls meeting where the camera
  /// looks: the main room) or `open` (a floor and nothing else: a project
  /// area, a workbench, a shelf of parts). [roomLayouts].
  String layout;

  /// Finishes (`finish` in the file): the floor and each wall, ids from
  /// [floorFinishes] and [wallFinishes].
  String floor, wallLeft, wallRight;

  @override
  int rev;
  @override
  String? by;
  @override
  DateTime? time;
  final Map<String, Object?> extra;

  static const _known = {'v', 'id', 'name', 'state', 'layout', 'place', 'size', 'objects', 'finish', 'rev', 'by', 't'};

  /// True when it has walls (the corner layout).
  bool get walled => layout != 'open';

  /// True when it has all four walls and a ceiling.
  bool get closed => layout == 'closed';

  /// The shapes objects are drawn with (not saved in the file): the app
  /// sets it from the shared folder; otherwise [ShapeLibrary.active].
  ShapeLibrary? shapes;
  ShapeLibrary get library => shapes ?? ShapeLibrary.active;

  RoomObject? object(String id) => objects.where((o) => o.id == id).firstOrNull;

  /// The object standing for telemetry id [id] (directly, or as the other
  /// system of a dual-boot machine), or the rack holding it.
  RoomObject? objectFor(String id) =>
      objects.where((o) => o.ids.contains(id)).firstOrNull ??
      objects.where((o) => o.slots.any((s) => s.observes == id)).firstOrNull;

  /// Bottom of [o] above the floor, following what it stands on.
  double baseOf(RoomObject o) {
    var z = o.z;
    var cur = o;
    final seen = <String>{o.id};
    while (cur.on != null) {
      final under = object(cur.on!);
      if (under == null || !seen.add(under.id)) break;
      z += under.z + (attachedHeight(this, under, cur) ?? levelOf(under, cur));
      cur = under;
    }
    return z;
  }

  /// The height of the surface something stands on, relative to its bottom:
  /// a desk's top, a shelf's top.
  double topOf(RoomObject o) {
    final def = library.forObject(o.shape, o.kind);
    final s = def.surfaces;
    return s.isEmpty ? o.h : s.first * o.h / def.size.$3;
  }

  /// Every height (mm above its bottom) things can stand at on or in [o],
  /// highest first: a bookshelf's top and each shelf inside it.
  List<double> levelsOf(RoomObject o) {
    final def = library.forObject(o.shape, o.kind);
    return def.surfaces.isEmpty ? [o.h] : [for (final s in def.surfaces) s * o.h / def.size.$3];
  }

  /// The height in [under] that [rider] stands at: its top, or the shelf
  /// inside it that [rider] was put on (`extra['level']`, 0 = the top).
  double levelOf(RoomObject under, RoomObject rider) {
    final l = levelsOf(under);
    final i = rider.extra['level'];
    return i is int && i > 0 && i < l.length ? l[i] : l.first;
  }

  static Room? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'];
    if (id is! String || !validModelId(id)) return null;
    final size = j['size'];
    final s = size is List && size.length >= 3 && size.take(3).every((x) => x is num && x > 0) ? [for (final x in size.take(3)) (x as num).toDouble()] : null;
    final t = j['t'];
    final fin = j['finish'] is Map ? j['finish'] as Map : const {};
    String fs(String k, String d) => fin[k] is String && (fin[k] as String).isNotEmpty ? fin[k] as String : d;
    return Room(
      layout: roomLayouts.contains(j['layout']) ? j['layout'] as String : 'corner',
      place: j['place'] is String && validModelId(j['place'] as String) ? j['place'] as String : 'home',
      floor: fs('floor', 'planks-oak'),
      wallLeft: fs('left', 'paint-grey'),
      wallRight: fs('right', 'paint-grey'),
      id: id,
      name: name is String && name.isNotEmpty ? name : id,
      state: roomStates.contains(j['state']) ? j['state'] as String : 'active',
      left: s?[0] ?? 3600,
      right: s?[1] ?? 3600,
      height: s?[2] ?? 2500,
      objects: [if (j['objects'] is List) ...(j['objects'] as List).map(RoomObject.fromJson).whereType<RoomObject>()],
      rev: (j['rev'] as num?)?.toInt() ?? 0,
      by: j['by'] is String ? j['by'] as String : null,
      time: t is num ? DateTime.fromMillisecondsSinceEpoch((t * 1000).round(), isUtc: true) : null,
      extra: {for (final e in j.entries) if (e.key is String && !_known.contains(e.key)) e.key as String: e.value},
    );
  }

  @override
  Map<String, Object?> toJson() => {
        ...extra,
        'v': 1,
        'id': id,
        'name': name,
        'state': state,
        if (layout != 'corner') 'layout': layout,
        if (place != 'home') 'place': place,
        'size': [_r(left), _r(right), _r(height)],
        'finish': {'floor': floor, 'left': wallLeft, 'right': wallRight},
        'objects': [for (final o in objects) o.toJson()],
        'rev': rev,
        if (by != null) 'by': by,
        if (time != null) 't': time!.millisecondsSinceEpoch / 1000,
      };

  Room copy() => Room.fromJson(jsonDecode(jsonEncode(toJson())))!;

  /// What doesn't add up, as plain sentences: duplicate ids, things outside
  /// the room or through a wall, standing on something missing, overlapping
  /// on the floor, rack slots that overlap or don't fit.
  List<String> check() {
    final out = <String>[];
    final seen = <String>{};
    for (final o in objects) {
      if (!seen.add(o.id)) out.add('Two things are called ${o.id}.');
    }
    for (final o in objects) {
      if (o.on != null) {
        final under = object(o.on!);
        if (under == null) {
          out.add('${o.name} stands on ${o.on}, which is not in the room.');
        }
        continue;
      }
      if (const {'door', 'window'}.contains(o.kind)) continue;
      for (final (pa, pb) in o.footprint()) {
        if (pa < -1 || pb < -1 || pa > left + 1 || pb > right + 1) {
          out.add('${o.name} reaches outside the room.');
          break;
        }
      }
      if (baseOf(o) + o.h > height + 1) out.add('${o.name} is taller than the room.');
    }
    // Nothing passes into anything else (the same rule the editor keeps).
    final said = <String>{};
    for (final o in objects) {
      for (final x in collisions(this, o)) {
        final key = ([o.id, x.id]..sort()).join('|');
        if (said.add(key)) out.add('${o.name} and ${x.name} overlap.');
      }
    }
    for (final o in objects) {
      if (!rackKinds.contains(o.kind)) continue;
      final n = o.units;
      final used = <int, String>{};
      for (final s in o.slots) {
        final label = s.name ?? s.observes ?? 'U${s.u.$1}';
        if (n != null && s.u.$2 > n) out.add('$label is above the top of ${o.name} (U$n).');
        for (var u = s.u.$1; u <= s.u.$2; u++) {
          final k = s.face == 'rear' ? -u : u;
          if (used[k] case final other?) {
            out.add('$label and $other both use U$u of ${o.name}.');
            break;
          }
          used[k] = label;
        }
      }
    }
    return out;
  }
}

const _under = {'desk', 'corner-desk', 'table'};

/// Kinds that always hang on a wall.
const wallKinds = {'door', 'window', 'poster', 'picture', 'clock', 'hanger'};

/// Whether [o] hangs on a wall: a wall kind, or something put up on one
/// (Wilson 2026-12-06: "it doesn't let me put things up on the walls").
bool hangs(RoomObject o) => wallKinds.contains(o.kind) || o.extra['mount'] == 'wall';

/// Whether [o] can be put up on a wall: wall kinds, and things light and
/// small enough to mount (a speaker, a shelf of boxes, a screen), never
/// furniture.
bool canHang(RoomObject o) => o.kind != 'rug' && (wallKinds.contains(o.kind) || (!_floorOnly.contains(o.kind) && o.kind != 'rack' && o.h <= 900 && o.w <= 1400));

/// Puts [o] up on [wall] ('left': the wall along a at b = 0; 'right': the
/// wall along b at a = 0), its middle [along] mm along it and [mid] mm up,
/// back flat against it, wholly on the wall.
void hangOn(Room room, RoomObject o, String wall, double along, double mid) {
  double snap(double v) => (v / 10).roundToDouble() * 10;
  final left = wall == 'left';
  o.rot = left ? 0 : 90;
  o.on = null;
  if (!wallKinds.contains(o.kind)) o.extra['mount'] = 'wall';
  final length = left ? room.left : room.right;
  final at = snap(along.clamp(o.w / 2, math.max(o.w / 2, length - o.w / 2)));
  // A door stands on the floor; it only slides along its wall.
  o.z = o.kind == 'door' ? 0 : snap((mid - o.h / 2).clamp(0.0, math.max(0.0, room.height - o.h)));
  if (left) {
    o.a = at;
    o.b = o.d / 2;
  } else {
    o.a = o.d / 2;
    o.b = at;
  }
}

/// Takes [o] down off its wall onto the floor (wall kinds stay hung).
void unhang(RoomObject o) {
  if (wallKinds.contains(o.kind) || o.extra.remove('mount') == null) return;
  o.z = 0;
}

/// ([a], [b]) moved so all of [o] stays inside [room]'s walls (Wilson
/// 2026-12-06: "I have no need for things to go behind the walls").
(double, double) insideWalls(Room room, RoomObject o, double a, double b) {
  if (!room.walled) return (a, b);
  final f = o.footprint();
  final ha = f.map((p) => (p.$1 - o.a).abs()).reduce(math.max), hb = f.map((p) => (p.$2 - o.b).abs()).reduce(math.max);
  return (a.clamp(ha, math.max(ha, room.left - ha)), b.clamp(hb, math.max(hb, room.right - hb)));
}

/// Moves everything that stands on the floor or hangs on a wall but has
/// got behind a wall (saved by an older app) back inside, with what stands
/// on it (Wilson 2026-12-07: "if something manages to get put behind a
/// wall ... I can't grab it to bring it back"). Doors and windows sit in
/// the wall and stay. Returns what moved.
List<RoomObject> bringInside(Room room) {
  final moved = <RoomObject>[];
  // Doors and windows added over and over at the same spot out in the
  // room, because nothing showed (Wilson's room had five windows on one
  // spot mid-floor): one of each is kept.
  final seen = <String>{};
  room.objects.removeWhere((o) {
    if (!isOpening(o) || !room.walled || openingWall(o) != null) return false;
    return !seen.add('${o.kind} ${o.a} ${o.b} ${o.w} ${o.h}');
  });
  for (final o in [...room.objects]) {
    if (isOpening(o)) {
      // A door or window out in the room (2.10 put them mid-floor, where
      // nothing drew them) goes onto a wall.
      if (room.walled && openingWall(o) == null) {
        placeOpening(room, o);
        moved.add(o);
      }
      continue;
    }
    if (o.on != null) continue;
    final (a, b) = insideWalls(room, o, o.a, o.b);
    if ((a - o.a).abs() < 0.5 && (b - o.b).abs() < 0.5) continue;
    final (da, db) = (a - o.a, b - o.b);
    o.a = a;
    o.b = b;
    carryRiders(room, o, da, db);
    moved.add(o);
  }
  return moved;
}

/// Doors and windows: openings in a wall, drawn as part of it.
bool isOpening(RoomObject o) => o.kind == 'door' || o.kind == 'window';

/// The wall a door or window is in ('left' or 'right'), or null when it is
/// out in the room.
String? openingWall(RoomObject o) => switch ((o.b < 150, o.a < 150)) {
      (true, true) => o.rot == 90 ? 'right' : 'left',
      (true, false) => 'left',
      (false, true) => 'right',
      _ => null,
    };

/// Puts door or window [o] in a wall: a window on the right wall with its
/// sill at 900 mm, a door on the left wall, each in the middle of the
/// longest free stretch of that wall, or [wall] at [along] when given.
void placeOpening(Room room, RoomObject o, {String? wall, double? along}) {
  final w = wall ?? (o.kind == 'window' ? 'right' : 'left');
  final length = w == 'left' ? room.left : room.right;
  var at = along;
  if (at == null) {
    // The longest stretch of this wall that no other opening uses.
    final spans = [
      for (final x in room.objects)
        if (x.id != o.id && isOpening(x) && openingWall(x) == w) ((w == 'left' ? x.a : x.b) - x.w / 2, (w == 'left' ? x.a : x.b) + x.w / 2)
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    var from = 0.0, best = (0.0, length);
    var bestLen = -1.0;
    for (final (lo, hi) in [...spans, (length, length)]) {
      if (lo - from > bestLen) {
        bestLen = lo - from;
        best = (from, lo);
      }
      from = math.max(from, hi);
    }
    at = (best.$1 + best.$2) / 2;
  }
  hangOn(room, o, w, at, o.kind == 'window' ? 900 + o.h / 2 : o.h / 2);
}

/// The door or window under ([along], [z]) on [wall], if any.
RoomObject? openingOn(Room room, String wall, double along, double z) {
  for (final o in room.objects.reversed) {
    if (!isOpening(o) || openingWall(o) != wall) continue;
    final at = wall == 'left' ? o.a : o.b;
    if ((along - at).abs() <= o.w / 2 && z >= o.z && z <= o.z + o.h) return o;
  }
  return null;
}

/// Flat things (rugs) and things on walls never block anything.
bool _blocks(Room room, RoomObject o) => o.on == null && !hangs(o) && o.kind != 'rug' && o.h > 20;

/// Things that never get in the way: flat on the floor or hung on a wall.
bool _passive(RoomObject o) => const {'door', 'window', 'rug', 'poster', 'picture', 'clock'}.contains(o.kind) || o.h <= 5;

/// The solid parts of [o] as footprints with their heights.
List<(List<(double, double)>, double, double)> _solids(Room room, RoomObject o) => [
      for (final b in boxesOf(room, o))
        if (b.pitch == 0)
          (
            RoomObject(id: '', kind: 'box', name: '', a: b.a, b: b.b, w: b.w, d: b.d, h: b.h, rot: b.rot).footprint(),
            b.z,
            b.z + b.h,
          )
        else
          _tipped(b),
    ];

/// A part tipped by a joint (a raised boom) as a solid: the box round its
/// corners, in its own heading, and the heights they span.
(List<(double, double)>, double, double) _tipped(SceneBox b) {
  final pts = [for (final f in b.faces()) ...f.corners];
  final t = b.rot * math.pi / 180;
  final (fa, fb) = (math.sin(t), math.cos(t));
  final (xa, xb) = (-fb, fa);
  double across((double, double, double) p) => (p.$1 - b.a) * xa + (p.$2 - b.b) * xb;
  double ahead((double, double, double) p) => (p.$1 - b.a) * fa + (p.$2 - b.b) * fb;
  final x0 = pts.map(across).reduce(math.min), x1 = pts.map(across).reduce(math.max);
  final y0 = pts.map(ahead).reduce(math.min), y1 = pts.map(ahead).reduce(math.max);
  (double, double) at(double x, double y) => (b.a + xa * x + fa * y, b.b + xb * x + fb * y);
  return ([at(x0, y0), at(x1, y0), at(x1, y1), at(x0, y1)], pts.map((p) => p.$3).reduce(math.min), pts.map((p) => p.$3).reduce(math.max));
}

/// The things [o] passes into where it is now (OBJECT-RULES: nothing
/// interpenetrates). Checked part by part, so things go under a desk's
/// top and between its legs, but not through them; a thing never
/// collides with what it stands on or with what stands on it.
List<RoomObject> collisions(Room room, RoomObject o) {
  if (_passive(o)) return const [];
  final skip = {o.id, for (final r in riders(room, o)) r.id};
  for (var on = o.on; on != null && skip.add(on);) {
    on = room.object(on)?.on;
  }
  final mine = _solids(room, o);
  return [
    for (final x in room.objects)
      if (!skip.contains(x.id) && !_passive(x) && _solids(room, x).any((p) => mine.any((q) => p.$2 < q.$3 - 1 && q.$2 < p.$3 - 1 && _overlap(p.$1, q.$1)))) x
  ];
}

/// Moves [o] toward ([a], [b]) as far as it can without passing into
/// anything (sliding along what it meets, like pushing furniture), and
/// says whether it moved at all. Something already stuck in another thing
/// moves freely until it is clear.
bool moveClear(Room room, RoomObject o, double a, double b) {
  final (a0, b0) = (o.a, o.b);
  (a, b) = insideWalls(room, o, a, b);
  // Over a stand made for it: it goes in, lifted over the stand's frame
  // (a bass dragged onto its stand is not stopped by the stand's feet).
  for (final x in room.objects) {
    if (x.id == o.id || !holds(room, x, o) || !_insidePoly(x.footprint(), a, b)) continue;
    o.a = a;
    o.b = b;
    final was = o.on;
    o.on = x.id;
    final clear = collisions(room, o).every((y) => y.id == x.id);
    o.on = was;
    if (clear) return true;
    o.a = a0;
    o.b = b0;
  }
  if (collisions(room, o).isNotEmpty) {
    o.a = a;
    o.b = b;
    return true;
  }
  bool clearAt(double x, double y) {
    o.a = x;
    o.b = y;
    final ok = collisions(room, o).isEmpty;
    o.a = a0;
    o.b = b0;
    return ok;
  }

  // As far along the way as it goes clear (to 10 mm), then the rest of the
  // way along whichever side is free.
  (double, double) furthest(double x, double y) {
    if (clearAt(x, y)) return (x, y);
    var lo = 0.0, hi = 1.0;
    for (var i = 0; i < 12; i++) {
      final m = (lo + hi) / 2;
      clearAt(a0 + (x - a0) * m, b0 + (y - b0) * m) ? lo = m : hi = m;
    }
    double snap(double v) => (v / 10).truncateToDouble() * 10;
    final p = (a0 + (x - a0) * lo, b0 + (y - b0) * lo);
    final s = (snap(p.$1 - a0) + a0, snap(p.$2 - b0) + b0);
    return clearAt(s.$1, s.$2) ? s : (a0, b0);
  }

  var (x, y) = furthest(a, b);
  if (x != a || y != b) {
    // Slide along what it met.
    final (sa, _) = furthest(a, y);
    x = sa;
    final (_, sb) = furthest(x, b);
    y = sb;
  }
  o.a = x;
  o.b = y;
  return x != a0 || y != b0;
}

/// Everything standing on [o], and on those, all the way up.
List<RoomObject> riders(Room room, RoomObject o) {
  final out = <RoomObject>[];
  final ids = {o.id};
  var grew = true;
  while (grew) {
    grew = false;
    for (final x in room.objects) {
      if (x.on != null && ids.contains(x.on) && ids.add(x.id)) {
        out.add(x);
        grew = true;
      }
    }
  }
  return out;
}

/// Moves what stands on [o] along with it: by ([da], [db]) mm, and turned
/// by [turn] degrees about [o]'s centre (Wilson 2026-12-03: moving the desk
/// left its monitors in the air).
void carryRiders(Room room, RoomObject o, double da, double db, {double turn = 0}) {
  final t = turn * math.pi / 180;
  for (final x in riders(room, o)) {
    var (ra, rb) = (x.a + da - o.a, x.b + db - o.b);
    if (turn != 0) {
      (ra, rb) = (ra * math.cos(t) + rb * math.sin(t), -ra * math.sin(t) + rb * math.cos(t));
      x.rot = (x.rot + turn) % 360;
    }
    x.a = o.a + ra;
    x.b = o.b + rb;
  }
}

bool _insidePoly(List<(double, double)> poly, double x, double y) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final (xi, yi) = poly[i];
    final (xj, yj) = poly[j];
    if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

const _floorOnly = {'rack', 'shelf', 'desk', 'corner-desk', 'table', 'file-cabinet', 'cabinet', 'bookcase', 'wardrobe', 'chair', 'sofa', 'bed'};

/// What [o] would stand on where it is now: the highest surface (a desk's
/// top, a shelf, a rack's top) under its centre that it fits on, or null
/// for the floor. Never itself or anything standing on it.
RoomObject? surfaceUnder(Room room, RoomObject o) {
  if (hangs(o)) return null;
  if (const {'door', 'window', 'poster', 'picture', 'clock', 'rug'}.contains(o.kind)) return null;
  // Furniture stands on the floor: a shelf dragged across the desk is on
  // its way to a wall, not climbing onto the desk.
  if (_floorOnly.contains(o.kind)) return null;
  final mine = {o.id, for (final r in riders(room, o)) r.id};
  RoomObject? best;
  var top = -1.0;
  for (final x in room.objects) {
    if (mine.contains(x.id) || const {'door', 'window', 'poster', 'picture', 'clock', 'rug'}.contains(x.kind)) continue;
    if (room.library.forObject(x.shape, x.kind).surfaces.isEmpty) continue;
    final held = holds(room, x, o);
    // Something tall only goes in a holder made for it (a bass in its
    // stand), never on a desk (Wilson 2026-12-07: "I can't even put the
    // bass on the bass stand").
    if (o.h >= 900 && !held) continue;
    // It has to fit: smaller than what it stands on, or held by it.
    if (!held && o.w * o.d >= x.w * x.d) continue;
    if (!_insidePoly(x.footprint(), o.a, o.b)) continue;
    final h = room.baseOf(x) + room.topOf(x);
    if (h > top) {
      top = h;
      best = x;
    }
  }
  return best;
}

/// A place [o] can be at where it stands on the plan: on the floor
/// ([on] null; [under] the thing it is under, if any) or on level [level]
/// of [on] (0 its top, then the shelves inside it), at [z] mm.
typedef Spot = ({String? on, int level, double z, String? under});

/// Every place [o] fits where it stands on the plan, lowest first: the
/// floor (under a desk or table when it is there), the top of what is
/// there and each shelf inside it that it fits in, never inside a solid
/// (Wilson 2026-12-07: "stack things or put things in/under/over other
/// things. Do not confuse "in" with "colliding"").
List<Spot> spotsFor(Room room, RoomObject o) {
  if (hangs(o) || isOpening(o) || const {'poster', 'picture', 'clock', 'rug'}.contains(o.kind)) return const [];
  final mine = {o.id, for (final r in riders(room, o)) r.id};
  final was = (o.on, o.extra['level'], o.z);
  final out = <Spot>[];
  bool fits(String? on, int level) {
    o.on = on;
    o.z = 0;
    if (level > 0) {
      o.extra['level'] = level;
    } else {
      o.extra.remove('level');
    }
    return collisions(room, o).isEmpty;
  }

  // Over what: the things whose footprint it stands in.
  final over = [
    for (final x in room.objects)
      if (!mine.contains(x.id) && !const {'door', 'window', 'poster', 'picture', 'clock', 'rug'}.contains(x.kind) && x.on == null && _insidePoly(x.footprint(), o.a, o.b)) x
  ];
  if (!_floorOnly.contains(o.kind) && fits(null, 0) || _floorOnly.contains(o.kind)) {
    final under = over.where((x) => room.library.forObject(x.shape, x.kind).surfaces.isNotEmpty).firstOrNull;
    out.add((on: null, level: 0, z: 0.0, under: under?.id));
  }
  if (!_floorOnly.contains(o.kind)) {
    for (final x in room.objects) {
      if (mine.contains(x.id) || !_insidePoly(x.footprint(), o.a, o.b)) continue;
      if (room.library.forObject(x.shape, x.kind).surfaces.isEmpty || const {'door', 'window', 'poster', 'picture', 'clock', 'rug'}.contains(x.kind)) continue;
      final held = holds(room, x, o);
      if (o.h >= 900 && !held) continue;
      if (!held && o.w * o.d >= x.w * x.d) continue;
      final levels = room.levelsOf(x);
      for (var i = 0; i < levels.length; i++) {
        // Inside, it has to fit under the shelf above.
        if (i > 0 && o.h > levels[i - 1] - levels[i] - 5) continue;
        if (!held && !fits(x.id, i)) continue;
        out.add((on: x.id, level: i, z: room.baseOf(x) + levels[i], under: null));
      }
    }
  }
  o.on = was.$1;
  o.z = was.$3;
  if (was.$2 == null) {
    o.extra.remove('level');
  } else {
    o.extra['level'] = was.$2;
  }
  out.sort((a, b) => a.z.compareTo(b.z));
  return out;
}

/// Where [o] is now among [spots], or -1.
int spotIndex(RoomObject o, List<Spot> spots) {
  final level = o.extra['level'] is int ? o.extra['level'] as int : 0;
  return spots.indexWhere((s) => s.on == o.on && (s.on == null || s.level == level));
}

/// Puts [o] at [s], and keeps it there while it is slid within what it
/// is in or under (`extra['placed']`), instead of rising onto the top.
void putAt(RoomObject o, Spot s) {
  o.on = s.on;
  o.z = 0;
  if (s.level > 0) {
    o.extra['level'] = s.level;
  } else {
    o.extra.remove('level');
  }
  final placed = s.on ?? s.under;
  if (placed != null && (s.level > 0 || s.on == null)) {
    o.extra['placed'] = placed;
  } else {
    o.extra.remove('placed');
  }
}

/// Moves [o] one place down ([dir] -1) or up (1) where it stands: from a
/// desk's top to under it, from a bookshelf's top into each shelf. Says
/// whether it moved.
bool stepLevel(Room room, RoomObject o, int dir) {
  final spots = spotsFor(room, o);
  final i = spotIndex(o, spots);
  final j = i < 0 ? (dir > 0 ? spots.length - 1 : 0) : i + dir;
  if (j < 0 || j >= spots.length || j == i) return false;
  putAt(o, spots[j]);
  return true;
}

/// Sets [o] on whatever is under it now (or the floor), keeping it where
/// it is on the plan. Says whether that changed.
bool landOn(Room room, RoomObject o) {
  // Over a mount that takes its fitting: it attaches (a mic onto its
  // stand's clip), and comes off when moved away.
  if (attachTarget(room, o) case (final holder, final m)) {
    final was = (o.on, o.extra['attach']);
    attachTo(room, holder, m, o);
    return was != (o.on, o.extra['attach']);
  }
  if (o.extra.remove('attach') != null) {
    o.on = null;
    o.z = 0;
  }
  // Put in or under something on purpose, it stays there while it is
  // slid about inside it.
  if (o.extra['placed'] case final String id) {
    final x = room.object(id);
    if (x != null && _insidePoly(x.footprint(), o.a, o.b)) {
      final spots = spotsFor(room, o);
      if (spotIndex(o, spots) >= 0) return false;
    }
    o.extra.remove('placed');
    o.extra.remove('level');
  }
  final x = surfaceUnder(room, o);
  final under = x?.id;
  if (x != null && holds(room, x, o)) seatIn(room, x, o);
  if (under == o.on) return false;
  o.on = under;
  o.z = 0;
  return true;
}

/// Whether [holder] is a stand or cradle made for [o]: its shape is tagged
/// a holder (stand, cradle, hanger, clip) and names what it holds the way
/// [o]'s shape names itself (a bass stand tagged `bass` holds a bass).
bool holds(Room room, RoomObject holder, RoomObject o) {
  final h = room.library.forObject(holder.shape, holder.kind);
  if (!h.tags.any(const {'holder', 'cradle', 'stand'}.contains) && !holder.kind.endsWith('-stand')) return false;
  if (holder.kind == '${o.kind}-stand') return true;
  final mine = {o.kind, ...room.library.forObject(o.shape, o.kind).tags};
  return h.tags.any((t) => !const {'holder', 'cradle', 'stand'}.contains(t) && mine.contains(t));
}

/// Sits [o] in [holder]'s cradle: centred on it and facing the same way,
/// the way it rests in a real stand.
void seatIn(Room room, RoomObject holder, RoomObject o) {
  final def = room.library.forObject(holder.shape, holder.kind);
  final snap = def.snaps.where((x) => x.kind == 'surface').fold<ShapeSnap?>(null, (b, x) => b == null || x.at.$3 > b.at.$3 ? x : b);
  final (fx, fy) = snap == null ? (0.0, 0.0) : (snap.at.$1 * holder.w / def.size.$1, snap.at.$2 * holder.d / def.size.$2);
  final (fa, fb) = holder.front;
  final (xa, xb) = holder.across;
  o.a = holder.a + xa * fx + fa * fy;
  o.b = holder.b + xb * fx + fb * fy;
  o.rot = holder.rot;
}

/// Moves things the app placed by guess (never ones you placed) out of
/// each other: sideways along their own width, a little at a time, staying
/// on the same surface. Rooms saved before the editor kept things apart
/// (two screens inside each other at the desk corner) come out clean.
/// Says whether anything moved.
bool untangleGuesses(Room room) {
  var moved = false;
  for (final o in room.objects) {
    if (!o.guess || collisions(room, o).isEmpty) continue;
    final (a0, b0) = (o.a, o.b);
    final (xa, xb) = o.across;
    var done = false;
    for (var step = 20.0; step <= 600 && !done; step += 20) {
      for (final sign in const [1.0, -1.0]) {
        o.a = a0 + sign * step * xa;
        o.b = b0 + sign * step * xb;
        final support = o.on == null ? null : room.object(o.on!);
        final stillOn = support == null || _insidePoly(support.footprint(), o.a, o.b);
        if (stillOn && collisions(room, o).isEmpty && o.footprint().every((p) => p.$1 >= -1 && p.$2 >= -1 && p.$1 <= room.left + 1 && p.$2 <= room.right + 1)) {
          done = true;
          break;
        }
      }
    }
    if (done) {
      moved = true;
    } else {
      o
        ..a = a0
        ..b = b0;
    }
  }
  return moved;
}

/// Pulls [o] flush against a neighbour whose side is within [reach] mm, so
/// things line up the way they would in a real room.
void snapToNeighbours(Room room, RoomObject o, {double reach = 60}) {
  if (!_blocks(room, o)) return;
  (double, double, double, double) box(RoomObject x) {
    final f = x.footprint();
    return (f.map((p) => p.$1).reduce(math.min), f.map((p) => p.$2).reduce(math.min), f.map((p) => p.$1).reduce(math.max), f.map((p) => p.$2).reduce(math.max));
  }

  final me = box(o);
  double? da, db;
  for (final x in room.objects) {
    if (x.id == o.id || !_blocks(room, x) || _under.contains(x.kind)) continue;
    final n = box(x);
    final overlapB = me.$2 < n.$4 && n.$2 < me.$4, overlapA = me.$1 < n.$3 && n.$1 < me.$3;
    if (overlapB) {
      for (final g in [n.$1 - me.$3, n.$3 - me.$1]) {
        if (g.abs() > 0.5 && g.abs() <= reach && (da == null || g.abs() < da.abs())) da = g;
      }
    }
    if (overlapA) {
      for (final g in [n.$2 - me.$4, n.$4 - me.$2]) {
        if (g.abs() > 0.5 && g.abs() <= reach && (db == null || g.abs() < db.abs())) db = g;
      }
    }
  }
  final (a0, b0) = (o.a, o.b);
  if (da != null) o.a += da;
  if (db != null) o.b += db;
  if (collisions(room, o).isNotEmpty) {
    o.a = a0;
    o.b = b0;
  }
}

/// True when two convex polygons overlap with some area (separating axis).
bool _overlap(List<(double, double)> p, List<(double, double)> q) {
  for (final poly in [p, q]) {
    for (var i = 0; i < poly.length; i++) {
      final (x1, y1) = poly[i];
      final (x2, y2) = poly[(i + 1) % poly.length];
      final nx = y2 - y1, ny = x1 - x2;
      double minP = double.infinity, maxP = -double.infinity, minQ = double.infinity, maxQ = -double.infinity;
      for (final (x, y) in p) {
        final v = x * nx + y * ny;
        minP = math.min(minP, v);
        maxP = math.max(maxP, v);
      }
      for (final (x, y) in q) {
        final v = x * nx + y * ny;
        minQ = math.min(minQ, v);
        maxQ = math.max(maxQ, v);
      }
      final len = math.sqrt(nx * nx + ny * ny);
      if (maxP <= minQ + len || maxQ <= minP + len) return false; // touching within 1 mm is fine
    }
  }
  return true;
}

/// Puts [o] back against a wall when it was dropped within [reach] mm of
/// one (its back flush, facing out), else in the corner when near both,
/// and keeps its footprint inside the room. Things standing on something
/// and doors/windows are left alone. Positions snap to 10 mm.
void settle(Room room, RoomObject o, {double reach = 150, bool keepTurn = false}) {
  double snap(double v) => (v / 10).roundToDouble() * 10;
  if (o.on != null || o.extra['mount'] == 'wall') {
    o.a = snap(o.a);
    o.b = snap(o.b);
    return;
  }
  bool facing(double rot) => ((o.rot - rot) % 360).abs() < 1 || ((o.rot - rot) % 360 - 360).abs() < 1;
  // Half its size along a and b, as it stands now.
  double halfA() => o.footprint().map((p) => (p.$1 - o.a).abs()).reduce(math.max);
  double halfB() => o.footprint().map((p) => (p.$2 - o.b).abs()).reduce(math.max);
  final nearLeft = room.walled && o.b - halfB() < reach, nearRight = room.walled && o.a - halfA() < reach;
  if (o.kind != 'corner-desk') {
    // Back to the nearer wall it is close to, turned to face out of it.
    if (nearLeft && (!nearRight || o.b - halfB() <= o.a - halfA())) {
      if (!keepTurn && !facing(0) && !facing(45)) o.rot = 0;
      o.b = halfB();
    } else if (nearRight) {
      if (!keepTurn && !facing(90) && !facing(45)) o.rot = 90;
      o.a = halfA();
    }
  } else if (nearLeft && nearRight && !keepTurn) {
    o.rot = 0;
    o.a = halfA();
    o.b = halfB();
  }
  // Snapped to 10 mm, then kept inside: a thing turned to an odd angle is
  // not a whole number of centimetres across, and must not poke through.
  double tidy(double v) => (v * 1000).roundToDouble() / 1000;
  o.a = tidy(snap(o.a).clamp(halfA(), math.max(halfA(), room.left - halfA())).toDouble());
  o.b = tidy(snap(o.b).clamp(halfB(), math.max(halfB(), room.right - halfB())).toDouble());
}

/// Rooms: `model/rooms/<id>/room.json`.
class RoomStore extends VersionedStore<Room> {
  RoomStore(String root, String deviceId)
      : super(root, deviceId, collection: 'rooms', fileBase: 'room', parse: Room.fromJson, validate: (r) {
          if (!roomStates.contains(r.state)) throw ArgumentError('invalid state ${r.state}');
          final ids = <String>{};
          for (final o in r.objects) {
            if (!ids.add(o.id)) throw ArgumentError('duplicate object id ${o.id}');
          }
        });

  @override
  List<Room> list({bool withRetired = false}) => [
        for (final r in super.list(withRetired: true))
          if (withRetired || r.state != 'archived') r
      ];

  /// Rooms are archived, never deleted.
  Room? archive(String id, {DateTime? now}) {
    final r = get(id);
    if (r == null) return null;
    return put(r..state = 'archived', now: now);
  }
}

/// A unique object id in [room] made from [base].
String roomObjectId(Room room, String base) {
  var s = base.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]+'), '-').replaceAll(RegExp(r'-+'), '-');
  s = s.replaceAll(RegExp(r'^-|-$'), '');
  if (s.isEmpty) s = 'thing';
  if (s.length > 56) s = s.substring(0, 56);
  var id = s;
  for (var n = 2; room.object(id) != null; n++) {
    id = '$s-$n';
  }
  return id;
}

/// Standard sizes (w, d, h in mm) the editor and [starterRoom] start from.
const defaultSizes = <String, (double, double, double)>{
  'rack': (600, 600, 640), // 12U open frame with top and feet
  'desk': (1400, 700, 740),
  'corner-desk': (1600, 1600, 740),
  'shelf': (800, 300, 1800),
  'table': (1200, 600, 740),
  'monitor': (610, 180, 420),
  'tower': (210, 450, 460),
  'laptop': (330, 300, 208), // open, lid at about 110°
  'phone': (80, 165, 10),
  'tablet': (250, 165, 8),
  'speaker': (180, 250, 300),
  'box': (300, 300, 300),
  'door': (850, 40, 2050),
  'window': (1200, 40, 1200),
  'poster': (600, 20, 850),
  'file-cabinet': (460, 620, 1330),
};

/// How high a poster hangs: its bottom edge above the floor.
const posterZ = 1150.0;

/// Height of a rack with [units] units: the units plus top and feet.
double rackHeightMm(int units) => units * rackUnitMm + 107;

/// A first room made from the device files, laid out the way Wilson's room
/// is: a corner desk in the corner, racks along the left and the right
/// wall. Every object is marked [RoomObject.guess] so the app asks the
/// person to check it.
///
/// - One object per physical machine (dual-boot systems share one).
/// - The machine a UPS is plugged into is the main computer: a tower beside
///   the desk with two monitors on the desk showing it.
/// - Other Linux machines without a screen are servers, in the right rack.
/// - UPS units and the main computer's audio interfaces go in the left rack.
/// - Laptops, phones and tablets lie on the desk.
///
/// [panels] are the names of drawn panels (`<root>/panels/<name>/`): a rack
/// slot whose name matches one ("MOTU 828" and `motu-828`) gets it.
Room starterRoom(Map<String, Report> reports, Map<String, Thing> things, {String id = 'room', String name = 'My room', Iterable<String> panels = const []}) {
  final room = Room(id: id, name: name);
  // Group by physical machine; the newest report names it.
  final machines = <String, List<Report>>{};
  for (final r in reports.values) {
    if (r.kind == 'thing') continue;
    machines.putIfAbsent(r.machine ?? r.id, () => []).add(r);
  }
  for (final l in machines.values) {
    l.sort((x, y) => y.time.compareTo(x.time));
  }
  String hostMachine(Thing t) => reports[t.report.node?.parent ?? t.host]?.machine ?? t.host;
  final ups = things.values.where((t) => t.report.node?.type == 'ups').toList()..sort((x, y) => x.id.compareTo(y.id));
  final mainKeys = {for (final t in ups) hostMachine(t)};
  // The same thing seen from both systems of a machine is one thing.
  List<Thing> unique(Iterable<Thing> ts) {
    final out = <String, Thing>{};
    for (final t in ts) {
      final k = t.id;
      if (!out.containsKey(k) || t.report.time.isAfter(out[k]!.report.time)) out[k] = t;
    }
    return out.values.toList()..sort((x, y) => x.id.compareTo(y.id));
  }

  // Corner desk in the corner.
  final (cw, cd, ch) = defaultSizes['corner-desk']!;
  final desk = RoomObject(id: 'desk', kind: 'corner-desk', name: 'Desk', a: cw / 2, b: cd / 2, w: cw, d: cd, h: ch, guess: true, extra: {'arm': 700});
  room.objects.add(desk);
  const rackUnits = 12;
  final rh = rackHeightMm(rackUnits);
  final leftRack = RoomObject(id: 'rack-left', kind: 'rack', name: 'Left rack', a: cw + 450, b: 320, w: 600, d: 600, h: rh, units: rackUnits, guess: true);
  final rightRack = RoomObject(id: 'rack-right', kind: 'rack', name: 'Right rack', a: 320, b: cd + 450, rot: 90, w: 600, d: 600, h: rh, units: rackUnits, guess: true);
  room.objects.addAll([leftRack, rightRack]);

  void stack(RoomObject rack, String name, String observes, int units) {
    final top = rack.slots.fold<int>(0, (m, s) => math.max(m, s.u.$2));
    if (top + units > (rack.units ?? 0)) return;
    rack.slots.add(RackSlot(u: (top + 1, top + units), name: name, observes: observes, panel: panelFor(name, panels)));
  }

  for (final t in unique(ups)) {
    stack(leftRack, t.report.name, t.id, 1);
  }
  var deskSpot = 0;
  // Spots along the desk's two arms, from the corner out.
  (double, double, double) spot() {
    const spots = [(1250.0, 350.0, 0.0), (350.0, 1250.0, 90.0), (950.0, 560.0, 0.0), (560.0, 950.0, 90.0), (1450.0, 420.0, 0.0), (420.0, 1450.0, 90.0)];
    return spots[deskSpot++ % spots.length];
  }

  final keys = machines.keys.toList()..sort();
  for (final key in keys) {
    final reps = machines[key]!;
    final r = reps.first;
    final also = [for (final x in reps.skip(1)) x.id];
    final display = r.name.replaceFirst(RegExp(r'^wc-'), '');
    final docker = (r.os ?? '').contains('in Docker');
    if (mainKeys.contains(key)) {
      // The main computer: a tower under the desk, two monitors on it.
      final (w, d, h) = defaultSizes['tower']!;
      room.objects.add(RoomObject(
          id: roomObjectId(room, display), kind: 'tower', name: display, a: 1300, b: 300, w: w, d: d, h: h, rot: 0, observes: r.id, alsoObserves: also, guess: true));
      final (mw, md, mh) = defaultSizes['monitor']!;
      room.objects.add(RoomObject(
          id: roomObjectId(room, '$display-screen-1'), kind: 'monitor', name: '$display screen', a: 720, b: 235, w: mw, d: md, h: mh, rot: 20, on: 'desk', shows: r.id, guess: true));
      room.objects.add(RoomObject(
          id: roomObjectId(room, '$display-screen-2'), kind: 'monitor', name: '$display screen 2', a: 235, b: 720, w: mw, d: md, h: mh, rot: 70, on: 'desk', shows: r.id, guess: true));
      // Its audio interfaces go in the left rack.
      for (final t in unique(things.values.where((t) => t.report.node?.type == 'audio-interface' && hostMachine(t) == key))) {
        stack(leftRack, t.report.name, t.id, 1);
      }
    } else if (r.kind == 'android') {
      final tablet = RegExp(r'tab|SM-X|SM-T|tablet', caseSensitive: false).hasMatch('${r.name} ${r.os}');
      final kind = tablet ? 'tablet' : 'phone';
      final (w, d, h) = defaultSizes[kind]!;
      final (sa, sb, rot) = spot();
      room.objects.add(RoomObject(
          id: roomObjectId(room, display), kind: kind, name: display, a: sa, b: sb, w: w, d: d, h: h, rot: rot, on: 'desk', observes: r.id, alsoObserves: also, guess: true));
    } else if (docker || (r.kind == 'linux' && r.battery == null && reps.every((x) => x.kind != 'windows'))) {
      stack(rightRack, display, r.id, 2);
    } else {
      final (w, d, h) = defaultSizes['laptop']!;
      final (sa, sb, rot) = spot();
      room.objects.add(RoomObject(
          id: roomObjectId(room, display), kind: 'laptop', name: display, a: sa, b: sb, w: w, d: d, h: h, rot: rot, on: 'desk', observes: r.id, alsoObserves: also, guess: true));
    }
  }
  // A poster for each computer that runs containers, on the wall behind it,
  // and a filing cabinet for the shared folder.
  final hosts = {
    for (final t in things.values)
      if (t.report.node?.type == 'container' || t.report.node?.type == 'compose-project') hostOf(t, things),
  }..remove(null);
  final (pw, pd, ph) = defaultSizes['poster']!;
  var leftAt = 700.0;
  // Where each computer is: an object, or the rack holding it.
  final places = [
    for (final o in room.objects) (o, o.ids.toList()),
    for (final rack in [leftRack, rightRack])
      for (final sl in rack.slots)
        if (sl.observes != null) (rack, [sl.observes!]),
  ];
  for (final (at, ids) in places) {
    final host = ids.where(hosts.contains).firstOrNull;
    if (host == null) continue;
    final name = '${reports[host]?.name.replaceFirst(RegExp(r'^wc-'), '') ?? host} containers';
    if (at.rot == 90) {
      room.objects.add(RoomObject(id: roomObjectId(room, 'poster'), kind: 'poster', name: name, a: pd / 2, b: at.b, z: posterZ, w: pw, d: pd, h: ph, rot: 90, observes: host, guess: true));
    } else {
      // On the left wall: above a rack, or above the desk for the main computer.
      final a = at.kind == 'rack' ? at.a : leftAt;
      if (at.kind != 'rack') leftAt += 700;
      room.objects.add(RoomObject(id: roomObjectId(room, 'poster'), kind: 'poster', name: name, a: a, b: pd / 2, z: posterZ, w: pw, d: pd, h: ph, observes: host, guess: true));
    }
  }
  final (fw, fd, fh) = defaultSizes['file-cabinet']!;
  // "The quantum files" (Wilson 2026-12-01): the FileBrowser Quantum
  // container, giving access to media on alpha and synced folders.
  final files = things.values
      .where((t) => t.report.node?.type == 'container' && RegExp('filebrowser|quantum', caseSensitive: false).hasMatch('${t.report.name} ${t.report.readings.where((r) => r.key == 'ct.image').firstOrNull?.value ?? ''}'))
      .firstOrNull;
  room.objects.add(RoomObject(id: 'file-cabinet', kind: 'file-cabinet', name: files == null ? 'Files' : 'The quantum files', observes: files?.id, a: fd / 2, b: rightRack.b + rightRack.w / 2 + 100 + fw / 2, w: fw, d: fd, h: fh, rot: 90, guess: true));
  return room;
}

/// The device a container or Compose project runs on (its project's host
/// for a container).
String? hostOf(Thing t, Map<String, Thing> things) {
  final p = t.report.node?.parent;
  if (p == null) return null;
  if (t.report.node?.type == 'container') {
    final proj = things[p];
    if (proj != null && proj.report.node?.type == 'compose-project') return proj.report.node?.parent;
  }
  return p;
}

/// The drawn panel among [panels] whose name matches [name]: the same
/// words, or one inside the other ("CPS UPS OR500" and `cyberpower-or500`
/// share "or500"). Null when none or more than one match.
String? panelFor(String name, Iterable<String> panels) {
  final words = name.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.length >= 3).toSet();
  final slug = words.join('-');
  final hits = <String>[];
  for (final p in panels) {
    if (p == slug) return p;
    final pw = p.split('-').where((w) => w.length >= 3).toSet();
    // A model number in common (has a digit) is enough; plain words need two.
    final common = words.intersection(pw);
    if (common.any((w) => w.contains(RegExp(r'[0-9]'))) || common.length >= 2) hits.add(p);
  }
  return hits.length == 1 ? hits.single : null;
}

/// What the room view needs from a panel's `panel.json` (FORMAT.md "Panel
/// art"): its size and the parts it can light up.
class PanelInfo {
  PanelInfo({required this.dir, required this.scale, required this.widthPx, required this.heightPx, required this.sizeMm, required this.parts});
  final String dir;
  final double scale;
  final int widthPx, heightPx;
  final (double, double) sizeMm;
  final List<PanelPart> parts;

  String get image => '$dir${Platform.pathSeparator}panel.png';

  static PanelInfo? read(String dir) {
    try {
      final j = jsonDecode(File('$dir${Platform.pathSeparator}panel.json').readAsStringSync());
      if (j is! Map) return null;
      final px = j['sizePx'], mm = j['sizeMm'];
      if (px is! List || px.length < 2 || mm is! List || mm.length < 2) return null;
      return PanelInfo(
        dir: dir,
        scale: (j['scale'] as num?)?.toDouble() ?? 2,
        widthPx: (px[0] as num).toInt(),
        heightPx: (px[1] as num).toInt(),
        sizeMm: ((mm[0] as num).toDouble(), (mm[1] as num).toDouble()),
        parts: [if (j['features'] is List) ...(j['features'] as List).map(PanelPart.fromJson).whereType<PanelPart>()],
      );
    } catch (_) {
      return null;
    }
  }
}

/// A panel part the room view paints live: LEDs and screens with a
/// `bind`, plus every LED (status lights follow the device's state).
class PanelPart {
  PanelPart({required this.id, required this.kind, required this.px, this.bind, this.on, this.off, this.text, this.ink, this.glass});
  final String id, kind;
  final (int, int, int, int) px;
  final String? bind, text;
  final int? on, off, ink, glass;

  static PanelPart? fromJson(Object? j) {
    if (j is! Map || j['kind'] is! String || j['px'] is! List) return null;
    final kind = j['kind'] as String;
    if (kind != 'led' && kind != 'screen') return null;
    final p = j['px'] as List;
    if (p.length < 4 || p.any((x) => x is! num)) return null;
    return PanelPart(
      id: (j['id'] as String?) ?? kind,
      kind: kind,
      px: ((p[0] as num).toInt(), (p[1] as num).toInt(), (p[2] as num).toInt(), (p[3] as num).toInt()),
      bind: j['bind'] as String?,
      on: _hex(j['on']),
      off: _hex(j['off']),
      text: j['text'] as String?,
      ink: _hex(j['ink']),
      glass: _hex(j['color']),
    );
  }
}

int? _hex(Object? v) {
  if (v is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(v)) return null;
  return int.parse(v.substring(1), radix: 16);
}

/// The folder holding the panel art for [slot], if it has been drawn:
/// `panels/<panel>/` or `model/products/<product>/panel/`.
String? panelDirFor(String root, RackSlot slot) {
  final sep = Platform.pathSeparator;
  String? check(String? id, String path) =>
      id != null && validModelId(id) && File('$path${sep}panel.json').existsSync() ? path : null;
  return check(slot.panel, '$root${sep}panels$sep${slot.panel}') ??
      check(slot.product, '$root$sep$modelDirName${sep}products$sep${slot.product}${sep}panel');
}
