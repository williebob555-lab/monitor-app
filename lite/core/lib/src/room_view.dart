import 'dart:math' as math;

import 'room.dart';

/// The room view's geometry (no drawing): the camera, the boxes every
/// object is made of, which faces show, and the viewpoints the camera
/// glides between (room, object, rack slot). Pure maths, so it is tested
/// here and the app only paints what this returns.
///
/// The projection is orthographic (2.5D): parallel lines stay parallel and
/// every flat face is an affine image of its rectangle, so pixel-art
/// sprites (panels, textures) map onto faces with one matrix, and at a
/// front-on viewpoint (pitch 0) a panel is an upright rectangle drawn at a
/// whole-number scale.

/// A point in the room, mm: a along the left wall, b along the right wall,
/// z up.
typedef P3 = (double, double, double);

class RoomCamera {
  const RoomCamera({required this.target, required this.yaw, required this.pitch, required this.zoom});

  /// The room point at the centre of the screen.
  final P3 target;

  /// Which way the camera looks on the floor plan, degrees: 225 looks into
  /// the corner from the open side of the room.
  final double yaw;

  /// Degrees below the horizon: 0 looks straight at a front, 90 straight
  /// down on the floor plan.
  final double pitch;

  /// Screen pixels (logical) per millimetre.
  final double zoom;

  static const cornerYaw = 225.0;
  static const roomPitch = 32.0;

  /// Floor-plan unit vectors.
  (double, double) get forward {
    final y = yaw * math.pi / 180;
    return (math.cos(y), math.sin(y));
  }

  /// Screen position (logical px from the screen centre, y down) and depth
  /// (mm, larger is further) of [p].
  (double, double, double) project(P3 p) {
    final (fa, fb) = forward;
    final ph = pitch * math.pi / 180;
    final s = math.sin(ph), c = math.cos(ph);
    final da = p.$1 - target.$1, db = p.$2 - target.$2, dz = p.$3 - target.$3;
    final right = da * fb - db * fa;
    final up = (da * fa + db * fb) * s + dz * c;
    final depth = (da * fa + db * fb) * c - dz * s;
    return (right * zoom, -up * zoom, depth);
  }

  /// The camera's viewing direction in the room (unit, pointing away).
  P3 get look {
    final (fa, fb) = forward;
    final ph = pitch * math.pi / 180;
    return (fa * math.cos(ph), fb * math.cos(ph), -math.sin(ph));
  }

  /// The camera part way ([t] 0..1) from this one to [to]: yaw the short
  /// way round, everything else straight.
  RoomCamera lerp(RoomCamera to, double t) {
    var dy = (to.yaw - yaw) % 360;
    if (dy > 180) dy -= 360;
    double l(double x, double y) => x + (y - x) * t;
    // Zoom moves evenly in scale, not in size, so a long zoom feels even.
    final z = math.exp(l(math.log(zoom), math.log(to.zoom)));
    return RoomCamera(
      target: (l(target.$1, to.target.$1), l(target.$2, to.target.$2), l(target.$3, to.target.$3)),
      yaw: (yaw + dy * t) % 360,
      pitch: l(pitch, to.pitch),
      zoom: z,
    );
  }

  RoomCamera withZoom(double z) => RoomCamera(target: target, yaw: yaw, pitch: pitch, zoom: z);

  @override
  String toString() => 'RoomCamera(${target.$1.round()},${target.$2.round()},${target.$3.round()} yaw ${yaw.toStringAsFixed(1)} pitch ${pitch.toStringAsFixed(1)} zoom ${zoom.toStringAsFixed(3)})';
}

/// How far along the floor (mm, as (da, db)) a drag of ([dx], [dy])
/// screen px moves something, seen by [cam] (any pitch above 5 degrees).
(double, double) floorDelta(RoomCamera cam, double dx, double dy) {
  final (fa, fb) = cam.forward;
  final s = math.sin(math.max(5.0, cam.pitch) * math.pi / 180);
  final u = dx / cam.zoom, v = -dy / (cam.zoom * s);
  return (u * fb + v * fa, -u * fa + v * fb);
}

/// Which surface of the room shell is under ([x], [y]): 'floor',
/// 'left-wall', 'right-wall', or null.
String? pickSurface(Room room, RoomCamera cam, double x, double y) {
  final (floor, lw, rw) = roomShell(room);
  for (final f in [floor, lw, rw]) {
    if (f.side != 'floor' && cam.pitch > 80) continue;
    if (_inside([for (final c in f.corners) cam.project(c)], x, y)) return f.side;
  }
  return null;
}

/// Smooth start and stop for glides.
double easeInOut(double t) => t < 0.5 ? 4 * t * t * t : 1 - math.pow(-2 * t + 2, 3) / 2;

/// One rectangular face of a box: [origin] is its top-left as you face it,
/// [right] and [down] its edges (mm vectors). Point (u, v) mm on the face is
/// origin + right * u/width + down * v/height.
class Face {
  Face(this.side, this.origin, this.right, this.down);

  /// top, bottom, front, back, left, right (as you face the box's front).
  final String side;
  final P3 origin, right, down;

  double get width => _len(right);
  double get height => _len(down);

  /// Outward normal.
  P3 get normal {
    // down x right points out of a face seen from outside (right-handed,
    // z up), checked in tests for every side.
    final n = _cross(down, right);
    final l = _len(n);
    return (n.$1 / l, n.$2 / l, n.$3 / l);
  }

  /// True when it faces the camera.
  bool visibleFor(RoomCamera cam) => _dot(normal, cam.look) < -1e-6;

  List<P3> get corners => [
        origin,
        _add(origin, right),
        _add(_add(origin, right), down),
        _add(origin, down),
      ];
}

/// A box in the room: an object, or one part of it (a desk's top).
class SceneBox {
  SceneBox({required this.object, required this.part, required this.a, required this.b, required this.z, required this.w, required this.d, required this.h, required this.rot});
  final RoomObject object;

  /// body, top, leg, stand, screen, arm ...
  final String part;
  final double a, b, z, w, d, h, rot;

  P3 get centre => (a, b, z + h / 2);

  /// All six faces.
  List<Face> faces() {
    final r = rot * math.pi / 180;
    final f = (math.sin(r), math.cos(r)); // front
    final x = (-f.$2, f.$1); // left to right, facing the front
    P3 at(double sx, double sy, double sz) =>
        (a + x.$1 * w / 2 * sx + f.$1 * d / 2 * sy, b + x.$2 * w / 2 * sx + f.$2 * d / 2 * sy, z + h / 2 + h / 2 * sz);
    P3 vec(P3 p, P3 q) => (q.$1 - p.$1, q.$2 - p.$2, q.$3 - p.$3);
    final flt = at(-1, 1, 1), frt = at(1, 1, 1), flb = at(-1, 1, -1);
    final blt = at(-1, -1, 1), brt = at(1, -1, 1), blb = at(-1, -1, -1), brb = at(1, -1, -1), frb = at(1, 1, -1);
    return [
      Face('front', flt, vec(flt, frt), vec(flt, flb)),
      Face('back', brt, vec(brt, blt), vec(brt, brb)),
      Face('left', blt, vec(blt, flt), vec(blt, blb)),
      Face('right', frt, vec(frt, brt), vec(frt, frb)),
      Face('top', blt, vec(blt, brt), vec(blt, flt)),
      Face('bottom', flb, vec(flb, frb), vec(flb, blb)),
    ];
  }

  /// The faces the camera sees (facing it), in no particular order: a box's
  /// visible faces never overlap each other.
  List<Face> visibleFaces(RoomCamera cam) {
    return [
      for (final f in faces())
        if (f.visibleFor(cam)) f
    ];
  }
}

/// The boxes [o] is drawn as. Kinds with a shape of their own get it; any
/// other kind is one box.
List<SceneBox> boxesOf(Room room, RoomObject o) {
  final z0 = room.baseOf(o);
  SceneBox box(String part, double da, double db, double z, double w, double d, double h, [double? rot]) {
    // (da, db) is an offset in the object's own frame: da across (left to
    // right facing it), db toward its front.
    final r = o.rot * math.pi / 180;
    final f = (math.sin(r), math.cos(r));
    final x = (-f.$2, f.$1);
    return SceneBox(
        object: o, part: part, a: o.a + x.$1 * da + f.$1 * db, b: o.b + x.$2 * da + f.$2 * db, z: z0 + z, w: w, d: d, h: h, rot: rot ?? o.rot);
  }

  switch (o.kind) {
    case 'desk' || 'table':
      const top = 30.0, leg = 40.0;
      return [
        box('leg', -o.w / 2 + leg / 2, 0, 0, leg, o.d - 20, o.h - top),
        box('leg', o.w / 2 - leg / 2, 0, 0, leg, o.d - 20, o.h - top),
        box('top', 0, 0, o.h - top, o.w, o.d, top),
      ];
    case 'corner-desk':
      // An L along its back and its right side as you face it: set in the
      // corner with rot 0, that is along both walls.
      final arm = ((o.extra['arm'] as num?)?.toDouble() ?? 700).clamp(200.0, math.min(o.w, o.d)).toDouble();
      const top = 30.0, leg = 40.0;
      final legH = o.h - top;
      return [
        box('leg', -o.w / 2 + leg / 2 + 10, -o.d / 2 + arm / 2, 0, leg, arm - 20, legH),
        box('leg', o.w / 2 - arm / 2, o.d / 2 - leg / 2 - 10, 0, arm - 20, leg, legH),
        box('leg', o.w / 2 - leg / 2 - 10, -o.d / 2 + leg / 2 + 10, 0, leg, leg, legH),
        box('top', 0, -o.d / 2 + arm / 2, o.h - top, o.w, arm, top),
        box('top', o.w / 2 - arm / 2, arm / 2, o.h - top, arm, o.d - arm, top),
      ];
    case 'monitor':
      final standH = math.min(120.0, o.h * 0.3);
      return [
        box('stand', 0, -o.d / 2 + 40, 0, o.w * 0.35, 80, 10),
        box('stand', 0, -o.d / 2 + 40, 0, 50, 25, standH + 10),
        box('screen', 0, o.d / 2 - 15, standH, o.w, 30, o.h - standH),
      ];
    case 'shelf':
      const board = 20.0;
      final n = math.max(2, (o.h / 400).round());
      return [
        box('side', -o.w / 2 + board / 2, 0, 0, board, o.d, o.h),
        box('side', o.w / 2 - board / 2, 0, 0, board, o.d, o.h),
        for (var i = 0; i < n; i++) box('board', 0, 0, i * (o.h - board) / (n - 1), o.w - 2 * board, o.d, board),
      ];
    case 'laptop':
      return [
        box('base', 0, 0, 0, o.w, o.d, math.max(8.0, o.h * 0.6)),
        box('screen', 0, -o.d / 2 + 6, math.max(8.0, o.h * 0.6), o.w, 8, o.d * 0.9),
      ];
    default:
      return [box('body', 0, 0, 0, o.w, o.d, o.h)];
  }
}

/// The walls and floor: (floor, left wall, right wall) as faces, seen from
/// inside the room.
(Face, Face, Face) roomShell(Room room) {
  final l = room.left, r = room.right, h = room.height;
  return (
    Face('floor', (0, 0, 0), (l, 0, 0), (0, r, 0)),
    // Left wall runs along a at b = 0; seen from inside, its left edge is
    // far along a.
    Face('left-wall', (l, 0, h), (-l, 0, 0), (0, 0, -h)),
    Face('right-wall', (0, 0, h), (0, r, 0), (0, 0, -h)),
  );
}

/// Every box in the room in drawing order: objects furthest first (by the
/// centre of each object), anything standing on another object after it,
/// and each object's own boxes furthest first.
List<SceneBox> sceneOrder(Room room, RoomCamera cam, {Set<String> hidden = const {}}) {
  final objs = [
    for (final o in room.objects)
      if (!hidden.contains(o.id) && !const {'door', 'window'}.contains(o.kind)) o
  ];
  final keys = <String, double>{};
  double key(RoomObject o, [int guard = 0]) {
    final k = keys[o.id];
    if (k != null) return k;
    var d = cam.project((o.a, o.b, room.baseOf(o) + o.h / 2)).$3;
    final under = o.on == null ? null : room.object(o.on!);
    if (under != null && guard < 16) d = math.min(d, key(under, guard + 1) - 1e-3);
    return keys[o.id] = d;
  }

  objs.sort((x, y) => key(y).compareTo(key(x)));
  return [
    for (final o in objs)
      ...(boxesOf(room, o)..sort((x, y) => cam.project(y.centre).$3.compareTo(cam.project(x.centre).$3)))
  ];
}

/// The object whose drawn box is on top at screen point ([x], [y]) (logical
/// px from the screen centre), or null.
RoomObject? pick(Room room, RoomCamera cam, double x, double y) {
  final order = sceneOrder(room, cam);
  for (final b in order.reversed) {
    for (final f in b.visibleFaces(cam)) {
      final pts = [for (final c in f.corners) cam.project(c)];
      if (_inside(pts, x, y)) return b.object;
    }
  }
  return null;
}

/// The rack slot under ([x], [y]) on [rack]'s front, as seen by [cam].
RackSlot? pickSlot(Room room, RoomObject rack, RoomCamera cam, double x, double y) {
  for (final s in rack.slots) {
    final q = slotQuad(room, rack, s);
    if (q == null) continue;
    if (_inside([for (final c in q) cam.project(c)], x, y)) return s;
  }
  return null;
}

/// The four corners (top-left, top-right, bottom-right, bottom-left as you
/// face it) of rack slot [s] on [rack]'s front face.
List<P3>? slotQuad(Room room, RoomObject rack, RackSlot s) {
  final front = boxesOf(room, rack).first.faces().firstWhere((f) => f.side == (s.face == 'rear' ? 'back' : 'front'));
  final (top, bottom) = slotSpan(rack, s);
  P3 at(double u, double v) => _add(_add(front.origin, _scale(front.right, u / front.width)), _scale(front.down, v / front.height));
  // 19 in panels inside the rack's posts: rails 482.6 mm apart, centred.
  final pw = math.min(482.6, front.width - 20);
  final x0 = (front.width - pw) / 2;
  return [at(x0, top), at(x0 + pw, top), at(x0 + pw, bottom), at(x0, bottom)];
}

/// Top and bottom (mm down from the rack's top) of slot [s].
(double, double) slotSpan(RoomObject rack, RackSlot s) {
  const foot = 60.0;
  final bottom = rack.h - foot - (s.u.$1 - 1) * rackUnitMm;
  final top = rack.h - foot - s.u.$2 * rackUnitMm;
  return (top, bottom);
}

/// The view of the whole room into its corner, fitted to a [w] x [h]
/// screen: everything in the room and the corner itself fill the screen;
/// the walls run on past its edges when the screen is narrow. [whole]
/// fits the entire floor and walls instead (the floor plan for editing).
RoomCamera roomViewpoint(Room room, double w, double h, {double yaw = RoomCamera.cornerYaw, double pitch = RoomCamera.roomPitch, bool whole = false}) {
  final (floor, lw, rw) = roomShell(room);
  final pts = <P3>[(0, 0, 0), (0, 0, math.min(room.height, 1900))];
  if (whole || room.objects.isEmpty) pts.addAll([...floor.corners, ...lw.corners, ...rw.corners]);
  for (final o in room.objects) {
    for (final b in boxesOf(room, o)) {
      for (final f in b.faces()) {
        pts.addAll(f.corners);
      }
    }
  }
  return _fit(pts, yaw, pitch, w, h, margin: whole ? 0.06 : 0.1);
}

/// Walking up to [o]: facing its front, close enough to fill the screen.
/// Racks and monitors are seen straight on (pitch 0) so their panels and
/// screens are upright rectangles; desks and the rest from a little above.
RoomCamera objectViewpoint(Room room, RoomObject o, double w, double h) {
  final yaw = _facingYaw(o.rot);
  final flat = rackKinds.contains(o.kind) || o.kind == 'monitor';
  final pts = <P3>[for (final b in boxesOf(room, o)) for (final f in b.faces()) ...f.corners];
  return _fit(pts, yaw, flat ? 0 : 35, w, h, margin: flat ? 0.08 : 0.12);
}

/// Closer still: one rack slot filling the width.
RoomCamera slotViewpoint(Room room, RoomObject rack, RackSlot s, double w, double h) {
  final q = slotQuad(room, rack, s)!;
  return _fit(q, _facingYaw(rack.rot), 0, w, h, margin: 0.05);
}

/// A monitor's screen filling the view.
RoomCamera screenViewpoint(Room room, RoomObject monitor, double w, double h) {
  final screen = boxesOf(room, monitor).firstWhere((b) => b.part == 'screen', orElse: () => boxesOf(room, monitor).last);
  final front = screen.faces().firstWhere((f) => f.side == 'front');
  return _fit(front.corners, _facingYaw(monitor.rot), 0, w, h, margin: 0.02);
}

/// The yaw that looks straight at a front facing [rot].
double _facingYaw(double rot) {
  final r = rot * math.pi / 180;
  return (math.atan2(-math.cos(r), -math.sin(r)) * 180 / math.pi) % 360;
}

/// The camera at [yaw]/[pitch] that fits every point in [pts] on a [w] x [h]
/// screen with [margin] (fraction of the screen) around.
RoomCamera _fit(List<P3> pts, double yaw, double pitch, double w, double h, {double margin = 0.05}) {
  // Project at zoom 1 around the origin, find the box, then centre and scale.
  final probe = RoomCamera(target: (0, 0, 0), yaw: yaw, pitch: pitch, zoom: 1);
  var minX = double.infinity, maxX = -double.infinity, minY = double.infinity, maxY = -double.infinity;
  for (final p in pts) {
    final (x, y, _) = probe.project(p);
    minX = math.min(minX, x);
    maxX = math.max(maxX, x);
    minY = math.min(minY, y);
    maxY = math.max(maxY, y);
  }
  final zoom = math.min(w * (1 - 2 * margin) / math.max(1, maxX - minX), h * (1 - 2 * margin) / math.max(1, maxY - minY));
  // The point that projects to the middle of that box: undo the projection
  // in the screen plane (any depth works for an orthographic camera).
  final cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;
  final (fa, fb) = probe.forward;
  final ph = pitch * math.pi / 180;
  final s = math.sin(ph), c = math.cos(ph);
  // right axis = (fb, -fa, 0); up axis = (fa*s, fb*s, c).
  final up = -cy;
  final target = (cx * fb + up * fa * s, -cx * fa + up * fb * s, up * c);
  return RoomCamera(target: target, yaw: yaw, pitch: pitch, zoom: zoom);
}

/// A zoom at which a panel drawn at [artPerMm] pixels per mm lands on
/// whole device pixels: 1, 2, 3 ... device pixels per panel pixel, or
/// 1/2, 1/3 ... when the panel is bigger than the screen. It rounds up when
/// that stays within [upTo] times [zoom] (eating into the margin), else
/// down.
double crispZoom(double zoom, double devicePixelRatio, {double artPerMm = 2, double upTo = 1.0}) {
  final perArt = zoom * devicePixelRatio / artPerMm; // device px per art px
  double k;
  if (perArt >= 1) {
    k = perArt.ceilToDouble();
    if (k > perArt * upTo + 1e-9) k = perArt.floorToDouble();
  } else {
    k = 1 / (1 / perArt).floorToDouble();
    if (k > perArt * upTo + 1e-9) k = 1 / (1 / perArt).ceilToDouble();
  }
  return k * artPerMm / devicePixelRatio;
}

bool _inside(List<(double, double, double)> poly, double x, double y) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final (xi, yi, _) = poly[i];
    final (xj, yj, _) = poly[j];
    if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

P3 _add(P3 p, P3 q) => (p.$1 + q.$1, p.$2 + q.$2, p.$3 + q.$3);
P3 _scale(P3 p, double k) => (p.$1 * k, p.$2 * k, p.$3 * k);
double _dot(P3 p, P3 q) => p.$1 * q.$1 + p.$2 * q.$2 + p.$3 * q.$3;
double _len(P3 p) => math.sqrt(_dot(p, p));
P3 _cross(P3 p, P3 q) => (p.$2 * q.$3 - p.$3 * q.$2, p.$3 * q.$1 - p.$1 * q.$3, p.$1 * q.$2 - p.$2 * q.$1);
