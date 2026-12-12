import 'dart:math' as math;

import 'cables.dart';
import 'model_standard.dart';
import 'report.dart';
import 'room.dart';
import 'shape.dart';
import 'topology.dart';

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
  const RoomCamera({required this.target, required this.yaw, required this.pitch, required this.zoom, this.perspective = false});

  /// First person (Wilson 2026-12-03, the music store): a real perspective
  /// camera standing at [eye] looking along [yaw] / [pitch], with
  /// [focal] screen px for one mm at one mm away (from the field of view).
  /// Things shrink with distance and parallel lines meet at vanishing
  /// points. Faces behind the eye are clipped at [near].
  const RoomCamera.eye({required P3 eye, required this.yaw, required this.pitch, required double focal})
      : target = eye,
        zoom = focal,
        perspective = true;

  /// The eye at a vertical field of view of [fov] degrees on a screen
  /// [height] px tall.
  factory RoomCamera.firstPerson({required P3 eye, required double yaw, double pitch = 0, double fov = 60, required double height}) =>
      RoomCamera.eye(eye: eye, yaw: yaw, pitch: pitch, focal: height / 2 / math.tan(fov * math.pi / 360));

  /// The room point at the centre of the screen; in [perspective], where
  /// the eye is.
  final P3 target;

  /// Which way the camera looks on the floor plan, degrees: 225 looks into
  /// the corner from the open side of the room.
  final double yaw;

  /// Degrees below the horizon: 0 looks straight at a front, 90 straight
  /// down on the floor plan.
  final double pitch;

  /// Screen pixels (logical) per millimetre; in [perspective], the focal
  /// length in px (px per mm at 1 mm away).
  final double zoom;

  /// True for the first-person camera ([RoomCamera.eye]).
  final bool perspective;

  /// Nothing nearer the eye than this (mm) is drawn.
  static const near = 40.0;

  static const cornerYaw = 225.0;
  static const roomPitch = 32.0;

  /// Where the eye is ([target] in perspective).
  P3 get eye => target;

  /// Floor-plan unit vectors.
  (double, double) get forward {
    final y = yaw * math.pi / 180;
    return (math.cos(y), math.sin(y));
  }

  /// [p] in the camera's own axes: (right, up, depth), mm; depth is along
  /// the view, larger is further.
  P3 view(P3 p) {
    final (fa, fb) = forward;
    final ph = pitch * math.pi / 180;
    final s = math.sin(ph), c = math.cos(ph);
    final da = p.$1 - target.$1, db = p.$2 - target.$2, dz = p.$3 - target.$3;
    final along = da * fa + db * fb;
    return (da * fb - db * fa, along * s + dz * c, along * c - dz * s);
  }

  /// A direction (not a point) in the camera's axes.
  P3 viewDir(P3 v) {
    final o = view((target.$1 + v.$1, target.$2 + v.$2, target.$3 + v.$3));
    return o;
  }

  /// Screen position of a camera-space point (see [view]).
  (double, double, double) screen(P3 v) => perspective
      ? (v.$1 * zoom / v.$3, -v.$2 * zoom / v.$3, v.$3)
      : (v.$1 * zoom, -v.$2 * zoom, v.$3);

  /// Screen position (logical px from the screen centre, y down) and depth
  /// (mm, larger is further) of [p]. In [perspective], a point at or
  /// behind the eye lands nowhere useful: clip first ([clipNear]).
  (double, double, double) project(P3 p) {
    if (!perspective) {
      final (fa, fb) = forward;
      final ph = pitch * math.pi / 180;
      final s = math.sin(ph), c = math.cos(ph);
      final da = p.$1 - target.$1, db = p.$2 - target.$2, dz = p.$3 - target.$3;
      final right = da * fb - db * fa;
      final up = (da * fa + db * fb) * s + dz * c;
      final depth = (da * fa + db * fb) * c - dz * s;
      return (right * zoom, -up * zoom, depth);
    }
    final v = view(p);
    return screen((v.$1, v.$2, math.max(v.$3, near)));
  }

  /// The polygon [pts] cut to what lies in front of the near plane, in
  /// camera space (orthographic cameras keep everything).
  List<P3> clipNear(List<P3> pts) {
    final v = [for (final p in pts) view(p)];
    if (!perspective || v.every((p) => p.$3 >= near)) return v;
    final out = <P3>[];
    for (var i = 0; i < v.length; i++) {
      final a = v[i], b = v[(i + 1) % v.length];
      final ina = a.$3 >= near, inb = b.$3 >= near;
      if (ina) out.add(a);
      if (ina != inb) {
        final t = (near - a.$3) / (b.$3 - a.$3);
        out.add((a.$1 + (b.$1 - a.$1) * t, a.$2 + (b.$2 - a.$2) * t, near));
      }
    }
    return out;
  }

  /// The camera's viewing direction in the room (unit, pointing away).
  P3 get look {
    final (fa, fb) = forward;
    final ph = pitch * math.pi / 180;
    return (fa * math.cos(ph), fb * math.cos(ph), -math.sin(ph));
  }

  /// True when a surface through [at] with outward [normal] faces the
  /// camera: against the view for orthographic, toward the eye in
  /// perspective.
  bool faces(P3 normal, P3 at) {
    if (!perspective) return _dot(normal, look) < -1e-6;
    return _dot(normal, (at.$1 - eye.$1, at.$2 - eye.$2, at.$3 - eye.$3)) < -1e-6;
  }

  /// The ray from the eye through screen point ([x], [y]) (px from the
  /// centre), as a unit room direction. Orthographic: [look].
  P3 rayAt(double x, double y) {
    if (!perspective) return look;
    final (fa, fb) = forward;
    final ph = pitch * math.pi / 180;
    final s = math.sin(ph), c = math.cos(ph);
    final r = x / zoom, u = -y / zoom;
    // right = (fb, -fa, 0); up = (fa s, fb s, c); fwd = (fa c, fb c, -s)
    final d = (fb * r + fa * s * u + fa * c, -fa * r + fb * s * u + fb * c, c * u - s);
    final l = _len(d);
    return (d.$1 / l, d.$2 / l, d.$3 / l);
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
      perspective: t < 1 ? perspective && to.perspective : to.perspective,
    );
  }

  RoomCamera withZoom(double z) => RoomCamera(target: target, yaw: yaw, pitch: pitch, zoom: z, perspective: perspective);

  @override
  String toString() => 'RoomCamera(${perspective ? 'eye ' : ''}${target.$1.round()},${target.$2.round()},${target.$3.round()} yaw ${yaw.toStringAsFixed(1)} pitch ${pitch.toStringAsFixed(1)} zoom ${zoom.toStringAsFixed(3)})';
}

/// How far along the floor (mm, as (da, db)) a drag of ([dx], [dy])
/// screen px moves something, seen by [cam] (any pitch above 5 degrees).
(double, double) floorDelta(RoomCamera cam, double dx, double dy) {
  final (fa, fb) = cam.forward;
  final s = math.sin(math.max(5.0, cam.pitch) * math.pi / 180);
  final u = dx / cam.zoom, v = -dy / (cam.zoom * s);
  return (u * fb + v * fa, -u * fa + v * fb);
}

/// The floor point (a, b) under screen point ([x], [y]) (px from the
/// screen centre).
(double, double) floorAt(RoomCamera cam, double x, double y) {
  final t = cam.target;
  final (sx, sy, _) = cam.project((t.$1, t.$2, 0));
  final (da, db) = floorDelta(cam, x - sx, y - sy);
  return (t.$1 + da, t.$2 + db);
}

/// The wall under screen point ([x], [y]) (px from the screen centre) on
/// an overhead room view, when a wall is the first thing the eye meets
/// there: which wall ('left': along a at b = 0; 'right': along b at a = 0),
/// how far along it and how high (mm). Null over the floor, outside the
/// room, or in first person.
({String wall, double along, double z})? wallAt(Room room, RoomCamera cam, double x, double y) {
  if (cam.perspective || !room.walled) return null;
  final (fa, fb) = cam.forward;
  final ph = cam.pitch * math.pi / 180;
  final s = math.sin(ph), c = math.cos(ph);
  // The point on screen at depth 0, and the way the eye looks.
  final u = x / cam.zoom, v = -y / cam.zoom;
  final t0 = cam.target;
  final p = (t0.$1 + fb * u + fa * s * v, t0.$2 - fa * u + fb * s * v, t0.$3 + c * v);
  final f = (fa * c, fb * c, -s);
  ({String wall, double along, double z})? best;
  var bestT = double.infinity;
  void wall(String name, double pp, double ff, double alongP, double alongF, double length) {
    if (ff.abs() < 1e-9) return;
    final t = -pp / ff;
    final along = alongP + alongF * t, z = p.$3 + f.$3 * t;
    if (along < 0 || along > length || z < 0 || z > room.height || t >= bestT) return;
    bestT = t;
    best = (wall: name, along: along, z: z);
  }

  wall('left', p.$2, f.$2, p.$1, f.$1, room.left);
  wall('right', p.$1, f.$1, p.$2, f.$2, room.right);
  // The floor in front of the walls wins.
  if (f.$3.abs() > 1e-9) {
    final t = -p.$3 / f.$3;
    final a = p.$1 + f.$1 * t, b = p.$2 + f.$2 * t;
    if (t < bestT && a >= 0 && b >= 0 && a <= room.left && b <= room.right) return null;
  }
  return best;
}

/// The door or window under screen point ([x], [y]), seen through the
/// room (things in front of it are picked first by the caller).
RoomObject? pickOpening(Room room, RoomCamera cam, double x, double y) {
  final w = wallAt(room, cam, x, y);
  return w == null ? null : openingOn(room, w.wall, w.along, w.z);
}

/// Which surface of the room shell is under ([x], [y]): 'floor',
/// 'left-wall', 'right-wall', or null.
String? pickSurface(Room room, RoomCamera cam, double x, double y) {
  final (floor, lw, rw) = roomShell(room);
  for (final f in [floor, lw, rw]) {
    if (f.side != 'floor' && (cam.pitch > 80 || !room.walled)) continue;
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
  Face(this.side, this.origin, this.right, this.down, {this.poly});

  /// top, bottom, front, back, left, right (as you face the box's front).
  final String side;
  final P3 origin, right, down;

  /// The outline when the face is not the whole rectangle (a cylinder's
  /// top, a wedge's side): points in the face's plane, inside the
  /// rectangle.
  final List<P3>? poly;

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
  bool visibleFor(RoomCamera cam) => cam.faces(normal, origin);

  List<P3> get corners => poly ?? [
        origin,
        _add(origin, right),
        _add(_add(origin, right), down),
        _add(origin, down),
      ];
}

/// One part of an object in the room (a desk's top, a monitor's screen),
/// placed: a primitive from its shape file at its size and position.
/// A light in the room, world space (mm): a point light at [at], or a
/// spot when [dir] (unit, the way it shines) is set, with [cone] the
/// cosine of its half angle. [power] is its brightness 1 m away (1 adds a
/// surface's own colour again), falling off with distance and gone past
/// [range]; [tint] its colour as RGB multipliers; [radius] the size of
/// the lamp, for soft shadows.
class SceneLight {
  const SceneLight(this.at, {this.dir, this.cone = 0, this.power = 1, this.range = 6000, this.tint = (1.0, .96, .86), this.radius = 30});
  final P3 at;
  final P3? dir;
  final double cone, power, range, radius;
  final (double, double, double) tint;
}

/// How a lit scene is lit: [ambient] everywhere plus [lights], cut into
/// [steps] bands per unit (pixel-art banding). [visibility] (0..1, soft
/// shadows) and [ambientAt] (occlusion: darker corners, undersides) are
/// optional per-point hooks.
class SceneLighting {
  const SceneLighting(this.lights, {this.ambient = .6, this.steps = 6, this.visibility, this.ambientAt});
  final List<SceneLight> lights;
  final double ambient;
  final int steps;
  final double Function(P3 at, P3 normal, SceneLight light)? visibility;
  final double Function(P3 at, P3 normal)? ambientAt;
}

class SceneBox {
  SceneBox({
    required this.object,
    required this.part,
    required this.a,
    required this.b,
    required this.z,
    required this.w,
    required this.d,
    required this.h,
    required this.rot,
    this.prim = 'box',
    this.ink = ('grey', 6),
    this.decor = const {},
    this.r = 0,
    this.sides = 12,
    this.low = 0,
    this.taper = 1,
    this.lean = 0,
    this.pitch = 0,
    this.inner = const {},
    this.color = 'body',
  });
  final RoomObject object;

  /// The palette name the part is painted with (steel, glass, body ...):
  /// what it is made of, for how it catches light ([shineOf]).
  final String color;

  /// The part's id in its shape: body, top, leg-left, screen ...
  final String part;

  /// Centre of its bottom (a, b, z) and its size, mm; [rot] as objects.
  final double a, b, z, w, d, h, rot;

  /// box, rbox, cylinder, wedge or panel ([shapePrims]).
  final String prim;

  /// Its palette colour.
  final Ink3 ink;

  /// Face name -> decoration (the shape file's `faces`).
  final Map<String, String> decor;
  final double r, low;

  /// The top's size as a fraction of the bottom's (1 straight).
  final double taper;
  final int sides;

  /// Degrees its top tips toward its front ([ShapePart.lean]).
  final double lean;

  /// Degrees it is tipped forward about its own x axis through the centre
  /// of its bottom ([ShapePart.pitch], from joints): a raised boom.
  final double pitch;

  /// Faces that look into a hollow part ([ShapePart.open]): drawn in shadow.
  final Set<String> inner;

  P3 get centre => _at(0, 0, h / 2);

  /// The decoration on face [side], if any (`all` applies to every face).
  String? decorOn(String side) => decor[side] ?? (side == 'edge' ? null : decor['all']);

  /// A point in the part's own frame (x across its front, y toward its
  /// front, from the centre of its bottom) in the room.
  P3 _at(double x, double y, double up) {
    if (lean != 0) y += up * math.tan(lean * math.pi / 180);
    if (pitch != 0) {
      final p = pitch * math.pi / 180, c = math.cos(p), s = math.sin(p);
      (y, up) = (y * c + up * s, -y * s + up * c);
    }
    final t = rot * math.pi / 180;
    final f = (math.sin(t), math.cos(t));
    final xs = (-f.$2, f.$1);
    return (a + xs.$1 * x + f.$1 * y, b + xs.$2 * x + f.$2 * y, z + up);
  }

  /// Every face. Boxes and panels have six named ones; a wedge's top
  /// slopes down to its front; cylinders and rounded boxes are prisms
  /// whose round sides are `side` (cylinder) or `edge` (rounded corners).
  List<Face> faces() => switch (prim) {
        'wedge' => _wedge(),
        'cylinder' => _prism(_ellipse()),
        'rbox' when r >= 1 => _prism(_rounded()),
        'box' || 'rbox' || 'panel' when (taper - 1).abs() > 1e-3 => _prism([(w / 2, d / 2), (-w / 2, d / 2), (-w / 2, -d / 2), (w / 2, -d / 2)]),
        _ => _box(),
      };

  List<Face> _box() {
    final hw = w / 2, hd = d / 2;
    final flt = _at(-hw, hd, h), frt = _at(hw, hd, h), flb = _at(-hw, hd, 0);
    final blt = _at(-hw, -hd, h), brt = _at(hw, -hd, h), blb = _at(-hw, -hd, 0), brb = _at(hw, -hd, 0), frb = _at(hw, hd, 0);
    return [
      Face('front', flt, _sub(frt, flt), _sub(flb, flt)),
      Face('back', brt, _sub(blt, brt), _sub(brb, brt)),
      Face('left', blt, _sub(flt, blt), _sub(blb, blt)),
      Face('right', frt, _sub(brt, frt), _sub(frb, frt)),
      Face('top', blt, _sub(brt, blt), _sub(flt, blt)),
      Face('bottom', flb, _sub(frb, flb), _sub(blb, flb)),
    ];
  }

  List<Face> _wedge() {
    final hw = w / 2, hd = d / 2, hl = h * low.clamp(0.0, 1.0);
    final blt = _at(-hw, -hd, h), brt = _at(hw, -hd, h), blb = _at(-hw, -hd, 0), brb = _at(hw, -hd, 0);
    final flt = _at(-hw, hd, hl), frt = _at(hw, hd, hl), flb = _at(-hw, hd, 0), frb = _at(hw, hd, 0);
    final fltFull = _at(-hw, hd, h), frtFull = _at(hw, hd, h);
    return [
      if (hl > 0.5) Face('front', flt, _sub(frt, flt), _sub(flb, flt)),
      Face('back', brt, _sub(blt, brt), _sub(brb, brt)),
      Face('left', blt, _sub(fltFull, blt), _sub(blb, blt), poly: [blt, if (hl > 0.5) flt, flb, blb]),
      Face('right', frtFull, _sub(brt, frtFull), _sub(frb, frtFull), poly: [if (hl > 0.5) frt, brt, brb, frb]),
      Face('top', blt, _sub(brt, blt), _sub(flt, blt)),
      Face('bottom', flb, _sub(frb, flb), _sub(blb, flb)),
    ];
  }

  /// A cylinder's outline (an ellipse in w x d), [sides] corners, with a
  /// flat side facing the front.
  List<(double, double)> _ellipse() {
    final n = sides.clamp(6, 24);
    return [
      for (var i = 0; i < n; i++)
        (w / 2 * math.cos(2 * math.pi * (i + 0.5) / n - math.pi / 2 + math.pi), d / 2 * math.sin(2 * math.pi * (i + 0.5) / n - math.pi / 2 + math.pi))
    ];
  }

  /// A rounded box's outline: each corner cut in two steps.
  List<(double, double)> _rounded() {
    final rr = math.min(r, math.min(w, d) / 2 - 0.5);
    final hw = w / 2, hd = d / 2;
    final out = <(double, double)>[];
    for (final (cx, cy, a0) in [(hw - rr, hd - rr, 0.0), (-hw + rr, hd - rr, 90.0), (-hw + rr, -hd + rr, 180.0), (hw - rr, -hd + rr, 270.0)]) {
      for (final t in const [0.0, 45.0, 90.0]) {
        final ang = (a0 + t) * math.pi / 180;
        out.add((cx + rr * math.cos(ang), cy + rr * math.sin(ang)));
      }
    }
    return out;
  }

  /// One side of a prism between outline points [p] and [q]: a rectangle,
  /// or with a [taper] a trapezoid (its top edge scaled about the centre)
  /// inside the rectangle of its longer edge.
  Face _side(String side, (double, double) p, (double, double) q) {
    final t = taper;
    final t0 = _at(p.$1 * t, p.$2 * t, h), t1 = _at(q.$1 * t, q.$2 * t, h);
    final b0 = _at(p.$1, p.$2, 0), b1 = _at(q.$1, q.$2, 0);
    if ((t - 1).abs() < 1e-3) return Face(side, t0, _sub(t1, t0), _sub(b0, t0));
    // Down: from the top edge's line to the bottom edge's, square to them.
    final along = _sub(b1, b0);
    final u = _scale(along, 1 / math.max(1e-9, _len(along)));
    final tb = _sub(b0, t0);
    final down = _sub(tb, _scale(u, _dot(tb, u)));
    final poly = [t0, t1, b1, b0];
    if (t <= 1) {
      // The bottom is the wider edge: the rectangle over it.
      return Face(side, _sub(b0, down), along, down, poly: poly);
    }
    final top = _sub(t1, t0);
    return Face(side, t0, top, down, poly: poly);
  }

  List<Face> _prism(List<(double, double)> outline) {
    final hw = w / 2, hd = d / 2;
    final out = <Face>[];
    final centre = _at(0, 0, h / 2);
    for (var i = 0; i < outline.length; i++) {
      var (p, q) = (outline[i], outline[(i + 1) % outline.length]);
      final len = math.sqrt(math.pow(q.$1 - p.$1, 2) + math.pow(q.$2 - p.$2, 2));
      if (len < 0.01) continue;
      // Long flat sides of a rounded box keep their names, so a front can
      // carry a decoration; the rest are its round edges.
      final mx = (p.$1 + q.$1) / 2, my = (p.$2 + q.$2) / 2;
      final side = prim == 'cylinder'
          ? 'side'
          : (p.$2 - q.$2).abs() < 0.01 && (my - hd).abs() < 0.01
              ? 'front'
              : (p.$2 - q.$2).abs() < 0.01 && (my + hd).abs() < 0.01
                  ? 'back'
                  : (p.$1 - q.$1).abs() < 0.01 && (mx + hw).abs() < 0.01
                      ? 'left'
                      : (p.$1 - q.$1).abs() < 0.01 && (mx - hw).abs() < 0.01
                          ? 'right'
                          : 'edge';
      var f = _side(side, p, q);
      if (_dot(f.normal, _sub(_at(mx, my, h / 2), centre)) < 0) {
        (p, q) = (q, p);
        f = _side(side, p, q);
      }
      out.add(f);
    }
    final t = taper;
    final blt = _at(-hw * t, -hd * t, h), brt = _at(hw * t, -hd * t, h), flt = _at(-hw * t, hd * t, h);
    final flb = _at(-hw, hd, 0), frb = _at(hw, hd, 0), blb = _at(-hw, -hd, 0);
    out.add(Face('top', blt, _sub(brt, blt), _sub(flt, blt), poly: [for (final (x, y) in outline) _at(x * t, y * t, h)]));
    out.add(Face('bottom', flb, _sub(frb, flb), _sub(blb, flb), poly: [for (final (x, y) in outline) _at(x, y, 0)]));
    return out;
  }

  /// The faces the camera sees (facing it), in no particular order: a
  /// convex part's visible faces never overlap each other.
  List<Face> visibleFaces(RoomCamera cam) {
    return [
      for (final f in faces())
        if (f.visibleFor(cam)) f
    ];
  }
}

/// The scale factors from [o]'s shape to its size in the room.
(double, double, double) _scaleOf(RoomObject o, ShapeDef def) {
  var k = (o.w / def.size.$1, o.d / def.size.$2, o.h / def.size.$3);
  // Laptops saved before shapes (2.x room files) were 20 mm tall, closed;
  // they are drawn open, at the shape's height.
  if (o.kind == 'laptop' && o.shape == null && o.h < 60) k = (k.$1, k.$2, 1.0);
  return k;
}

/// The gear shape for rack slot [s]: its product's shape, or the library
/// shape named like it, when that shape has ears to mount by.
ShapeDef? rackGearShape(ShapeLibrary lib, RackSlot s) {
  for (final d in [lib.shapes[s.product], lib.forRackSlot(product: s.product, name: s.name, face: s.face)]) {
    if (d != null && rackEars(d) != null) return d;
  }
  return null;
}

/// Where the gear in an open-frame rack's slots is, as objects of their
/// own: each gear's ears against the rack's `rails` snap (the front
/// mounting faces) in its units, and a rack screw in every rail hole its
/// ears use (`x-rack.screws`). Empty for a rack that is not open-frame or
/// has no rails snap. Ids are `<rack>/u<n>` and `<rack>/u<n>/screw<i>`;
/// [RoomObject.extra] `in-rack` names the rack.
List<RoomObject> rackGear(Room room, RoomObject rack) {
  final def = room.library.forObject(rack.shape, rack.kind);
  if (!def.tags.contains('open-frame')) return const [];
  final rails = def.snaps.where((x) => x.id == 'rails').firstOrNull;
  if (rails == null) return const [];
  final screw = room.library.shapes['rack-screw-10-32'];
  final k = _scaleOf(rack, def);
  final base = room.baseOf(rack);
  final (fa, fb) = rack.front;
  final (xa, xb) = rack.across;
  // In the rack's shape frame, as boxesOf places parts.
  P3 at(double x, double y, double z) => (rack.a + xa * x + fa * y, rack.b + xb * x + fb * y, base + z);
  final plane = rails.at.$2 * k.$2;
  final out = <RoomObject>[];
  for (final s in rack.slots) {
    if (s.face != 'front') continue;
    final g = rackGearShape(room.library, s);
    final ears = g == null ? null : rackEars(g);
    if (g == null || ears == null) continue;
    final bottom = rails.at.$3 * k.$3 + (s.u.$1 - 1) * rackUnitMm;
    final (a, b, z) = at(-ears.$1, plane - ears.$2, bottom);
    final id = '${rack.id}/u${s.u.$1}';
    out.add(RoomObject(
        id: id, kind: g.kind, name: s.name ?? g.name, a: a, b: b, z: z, w: g.size.$1, d: g.size.$2, h: g.size.$3,
        rot: rack.rot, observes: s.observes, shape: g.id, extra: {'in-rack': rack.id}));
    if (screw == null) continue;
    for (final (i, (sx, sz)) in rackScrews(g).indexed) {
      // The head sits on the ear's front face: the front of the part the
      // screw passes through at the mounting plane.
      var face = ears.$2;
      for (final p in g.parts) {
        final (px, py, pz) = p.at;
        if ((sx - px).abs() <= p.size.$1 / 2 && sz >= pz && sz <= pz + p.size.$3 &&
            py - p.size.$2 / 2 <= ears.$2 + .5 && py + p.size.$2 / 2 > ears.$2) {
          face = math.max(face, py + p.size.$2 / 2);
        }
      }
      final (sa, sb, szz) = at(sx - ears.$1, plane + (face - ears.$2) + screw.size.$2 / 2, bottom + sz - screw.size.$3 / 2 - .16);
      out.add(RoomObject(
          id: '$id/screw$i', kind: 'screw', name: screw.name, a: sa, b: sb, z: szz,
          w: screw.size.$1, d: screw.size.$2, h: screw.size.$3, rot: rack.rot, shape: screw.id, extra: {'in-rack': rack.id}));
    }
  }
  return out;
}

/// What is wrong with how gear sits in an open-frame [rack]: a chassis
/// that would hit the rear uprights (rear clearance from the `rails` to
/// the `rear-rails` snap), and two pieces of gear in the same unit.
List<String> checkRackAssembly(Room room, RoomObject rack) {
  final def = room.library.forObject(rack.shape, rack.kind);
  if (!def.tags.contains('open-frame')) return const [];
  final rails = def.snaps.where((x) => x.id == 'rails').firstOrNull;
  final rear = def.snaps.where((x) => x.id == 'rear-rails').firstOrNull;
  final out = <String>[];
  final taken = <int, String>{};
  for (final s in rack.slots.where((s) => s.face == 'front')) {
    final name = s.name ?? s.product ?? 'U${s.u.$1}';
    for (var u = s.u.$1; u <= s.u.$2; u++) {
      if (taken[u] case final other?) out.add('${rack.name}: $name and $other are both in U$u.');
      taken[u] = name;
    }
    final g = rackGearShape(room.library, s);
    if (g == null || rails == null || rear == null) continue;
    final room_ = rails.at.$2 - rear.at.$2;
    final depth = depthBehindEars(g);
    // A shelf's back supports reach the rear uprights' front faces: touching is fine.
    if (depth > room_ + .5) {
      out.add('${rack.name}: $name reaches ${depth.round()} mm behind the rails, but the rear uprights are ${room_.round()} mm behind them.');
    }
  }
  return out;
}

/// The parts [o] is drawn as: its shape file ([RoomObject.shape], else the
/// shape named like its kind, else a plain box), stretched to its size.
/// How [o]'s joints are posed in the room (`extra['joints']`: part id ->
/// degrees).
Map<String, double> jointAngles(RoomObject o) => switch (o.extra['joints']) {
      final Map m => {for (final e in m.entries) if (e.key is String && e.value is num) e.key as String: (e.value as num).toDouble()},
      _ => const {},
    };

List<SceneBox> boxesOf(Room room, RoomObject o, {bool open = false}) {
  final def = room.library.forObject(o.shape, o.kind);
  final k = _scaleOf(o, def);
  final z0 = room.baseOf(o);
  final t = o.rot * math.pi / 180;
  final f = (math.sin(t), math.cos(t));
  final x = (-f.$2, f.$1);
  SceneBox box(ShapePart p, ShapePart from) => SceneBox(
        object: o,
        part: p.id,
        a: o.a + x.$1 * p.at.$1 + f.$1 * p.at.$2,
        b: o.b + x.$2 * p.at.$1 + f.$2 * p.at.$2,
        z: z0 + p.at.$3,
        w: p.size.$1,
        d: p.size.$2,
        h: p.size.$3,
        rot: (o.rot + p.rot) % 360,
        prim: p.shape,
        ink: def.inkOf(from),
        color: from.color,
        decor: p.faces,
        r: p.r,
        sides: p.sides,
        low: p.low,
        taper: p.taper,
        lean: p.lean,
        pitch: p.pitch,
      );
  return [
    for (final part in def.posed(jointAngles(o)))
      for (final p in part.scaled(k).copies(open: open))
        if (p.open == null) box(p, part) else ..._shell(box(p, part), p.open!, p.shell)
  ];
}

/// An open part as thin walls: the side opposite the opening first, then
/// the rest, each carrying only its own outer face's decoration, its inside
/// face marked [SceneBox.inner].
List<SceneBox> _shell(SceneBox whole, String open, double t) {
  const names = [('left', 'right'), ('back', 'front'), ('bottom', 'top')];
  final axis = names.indexWhere((n) => n.$1 == open || n.$2 == open);
  final atHi = names[axis].$2 == open;
  // Bounds in the part's frame: x across, y toward its front, z up.
  final lo = [-whole.w / 2, -whole.d / 2, 0.0], hi = [whole.w / 2, whole.d / 2, whole.h];
  final t2 = [math.min(t, whole.w / 3), math.min(t, whole.d / 3), math.min(t, whole.h / 3)];
  final out = <SceneBox>[];
  void slab(List<double> l, List<double> h, String outer, String inside) {
    final (cx, cy) = ((l[0] + h[0]) / 2, (l[1] + h[1]) / 2);
    final at = whole._at(cx, cy, l[2]);
    final d = whole.decor[outer] ?? whole.decor['all'];
    out.add(SceneBox(
      object: whole.object,
      part: whole.part,
      a: at.$1,
      b: at.$2,
      z: at.$3,
      w: h[0] - l[0],
      d: h[1] - l[1],
      h: h[2] - l[2],
      rot: whole.rot,
      ink: whole.ink,
      decor: {if (d != null) outer: d},
      lean: whole.lean,
      pitch: whole.pitch,
      inner: {inside},
      color: whole.color,
    ));
  }

  // The far wall, whole.
  {
    final l = [...lo], h = [...hi];
    if (atHi) {
      h[axis] = lo[axis] + t2[axis];
    } else {
      l[axis] = hi[axis] - t2[axis];
    }
    slab(l, h, atHi ? names[axis].$1 : names[axis].$2, open);
  }
  final l0 = [...lo], h0 = [...hi];
  if (atHi) {
    l0[axis] += t2[axis];
  } else {
    h0[axis] -= t2[axis];
  }
  final others = [for (var i = 0; i < 3; i++) if (i != axis) i];
  for (final (n, ax) in others.indexed) {
    final l = [...l0], h = [...h0];
    if (n == 1) {
      l[others[0]] += t2[others[0]];
      h[others[0]] -= t2[others[0]];
    }
    slab([...l]..[ax] = lo[ax], [...h]..[ax] = lo[ax] + t2[ax], names[ax].$1, names[ax].$2);
    slab([...l]..[ax] = hi[ax] - t2[ax], [...h]..[ax] = hi[ax], names[ax].$2, names[ax].$1);
  }
  return out;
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

/// A closed room's other two walls and its ceiling, as seen from inside:
/// the far wall along a at b = [Room.right] ('front-wall'), the far wall
/// along b at a = [Room.left] ('back-wall'), and the ceiling. Empty for
/// other layouts.
List<Face> roomEnclosure(Room room) {
  if (!room.closed) return const [];
  final l = room.left, r = room.right, h = room.height;
  return [
    Face('front-wall', (0, r, h), (l, 0, 0), (0, 0, -h)),
    Face('back-wall', (l, r, h), (0, -r, 0), (0, 0, -h)),
    Face('ceiling', (0, 0, h), (l, 0, 0), (0, r, 0)),
  ];
}

/// Every box in the room in drawing order: objects furthest first (by the
/// centre of each object), anything standing on another object after it,
/// and each object's own boxes furthest first.
List<SceneBox> sceneOrder(Room room, RoomCamera cam, {Set<String> hidden = const {}, bool Function(RoomObject o)? open}) {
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
  // Every part of every object ordered together: a chair under a desk, a
  // rack beside a cabinet, a pillow on a bed are drawn by where they really
  // are, not by their objects' centres (Wilson 2026-12-01: "sometimes
  // things are rendered over other things even though they are behind").
  return partOrder([
    for (final o in objs) ...boxesOf(room, o, open: open?.call(o) ?? false)
  ], cam);
}

/// True when [a] and [b] really cover each other as [cam] sees them.
bool coverOnScreen(SceneBox a, SceneBox b, RoomCamera cam) {
  List<(double, double)> h(SceneBox x) => _hull([for (final f in x.faces()) for (final c in f.corners) if (cam.project(c) case (final px, final py, _)) (px, py)]);
  return _cover(h(a), h(b));
}

/// The convex outline of [pts] (counter-clockwise).
List<(double, double)> _hull(List<(double, double)> pts) {
  final p = [...pts]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  if (p.length < 3) return p;
  double cross((double, double) o, (double, double) a, (double, double) b) => (a.$1 - o.$1) * (b.$2 - o.$2) - (a.$2 - o.$2) * (b.$1 - o.$1);
  final lower = <(double, double)>[], upper = <(double, double)>[];
  for (final q in p) {
    while (lower.length >= 2 && cross(lower[lower.length - 2], lower.last, q) <= 1e-9) {
      lower.removeLast();
    }
    lower.add(q);
  }
  for (final q in p.reversed) {
    while (upper.length >= 2 && cross(upper[upper.length - 2], upper.last, q) <= 1e-9) {
      upper.removeLast();
    }
    upper.add(q);
  }
  return [...lower.sublist(0, lower.length - 1), ...upper.sublist(0, upper.length - 1)];
}

/// True when two convex outlines overlap by more than a hair (sharing an
/// edge is not covering).
bool _cover(List<(double, double)> p, List<(double, double)> q) {
  if (p.length < 3 || q.length < 3) return false;
  for (final poly in [p, q]) {
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i], b = poly[(i + 1) % poly.length];
      final nx = b.$2 - a.$2, ny = a.$1 - b.$1;
      final len = math.sqrt(nx * nx + ny * ny);
      if (len < 1e-9) continue;
      var minP = double.infinity, maxP = -double.infinity, minQ = double.infinity, maxQ = -double.infinity;
      for (final (x, y) in p) {
        final v = (x * nx + y * ny) / len;
        minP = math.min(minP, v);
        maxP = math.max(maxP, v);
      }
      for (final (x, y) in q) {
        final v = (x * nx + y * ny) / len;
        minQ = math.min(minQ, v);
        maxQ = math.max(maxQ, v);
      }
      if (maxP <= minQ + 0.05 || maxQ <= minP + 0.05) return false;
    }
  }
  return true;
}

/// Left, top, right, bottom on screen.
typedef Rect2 = (double, double, double, double);

/// An object's parts in drawing order, furthest first. Parts that are
/// apart along x, y or z (a pillow on a mattress, a shelf's side and its
/// books) are ordered by which side the camera is on, which sorting by
/// centres alone gets wrong for long thin parts; the rest by centre.
List<SceneBox> partOrder(List<SceneBox> boxes, RoomCamera cam) {
  final n = boxes.length;
  final depth = [for (final b in boxes) cam.project(b.centre).$3];
  final idx = List.generate(n, (i) => i)..sort((x, y) => depth[y].compareTo(depth[x]));
  if (n < 2 || n > 2000) return [for (final i in idx) boxes[i]];
  final look = cam.look;
  final bounds = <(List<double>, List<double>)>[];
  final screen = <Rect2>[];
  final hulls = <List<(double, double)>>[];
  for (final b in boxes) {
    var r = (double.infinity, double.infinity, -double.infinity, -double.infinity);
    for (final f in b.faces()) {
      for (final c in f.corners) {
        final (x, y, _) = cam.project(c);
        r = (math.min(r.$1, x), math.min(r.$2, y), math.max(r.$3, x), math.max(r.$4, y));
      }
    }
    screen.add(r);
    hulls.add(_hull([for (final f in b.faces()) for (final c in f.corners) if (cam.project(c) case (final x, final y, _)) (x, y)]));
    final lo = [double.infinity, double.infinity, double.infinity], hi = [-double.infinity, -double.infinity, -double.infinity];
    for (final f in b.faces()) {
      for (final c in f.corners) {
        final v = [c.$1, c.$2, c.$3];
        for (var k = 0; k < 3; k++) {
          lo[k] = math.min(lo[k], v[k]);
          hi[k] = math.max(hi[k], v[k]);
        }
      }
    }
    bounds.add((lo, hi));
  }
  final lk = [look.$1, look.$2, look.$3];
  // after[i]: the parts that must be drawn after i (in front of it).
  final after = List.generate(n, (_) => <int>[]);
  final waiting = List.filled(n, 0);
  void behind(int far, int near) {
    after[far].add(near);
    waiting[near]++;
  }

  for (var i = 0; i < n; i++) {
    final si = screen[i];
    final (li, hi) = bounds[i];
    for (var j = i + 1; j < n; j++) {
      // Only parts that cover each other on screen need an order; ordering
      // the rest too can only make loops.
      final sj = screen[j];
      if (si.$3 <= sj.$1 + 0.01 || sj.$3 <= si.$1 + 0.01 || si.$4 <= sj.$2 + 0.01 || sj.$4 <= si.$2 + 0.01) continue;
      // Their outlines must really cover each other, not just their
      // rectangles: two planes can disagree about parts that never touch,
      // and those disagreements are what make loops.
      if (!_cover(hulls[i], hulls[j])) continue;
      final (lj, hj) = bounds[j];
      // A plane between them, across the axis the camera looks most along.
      var best = -1;
      var score = 0.0;
      for (var k = 0; k < 3; k++) {
        if (lk[k].abs() < 1e-6) continue;
        if (hi[k] <= lj[k] + 0.5 || hj[k] <= li[k] + 0.5) {
          if (lk[k].abs() > score) {
            score = lk[k].abs();
            best = k;
          }
        }
      }
      if (best < 0) continue;
      final iLow = hi[best] <= lj[best] + 0.5;
      // Looking toward +axis: the higher one is further.
      final iFurther = lk[best] > 0 ? !iLow : iLow;
      iFurther ? behind(i, j) : behind(j, i);
    }
  }
  // Furthest ready part first; on a loop, the furthest left.
  final rank = List.filled(n, 0);
  for (final (r, i) in idx.indexed) {
    rank[i] = r;
  }
  final out = <SceneBox>[];
  final done = List.filled(n, false);
  final ready = <int>{for (var i = 0; i < n; i++) if (waiting[i] == 0) i};
  var cursor = 0;
  while (out.length < n) {
    int picked;
    if (ready.isNotEmpty) {
      picked = ready.reduce((x, y) => rank[x] < rank[y] ? x : y);
      ready.remove(picked);
    } else {
      while (done[idx[cursor]]) {
        cursor++;
      }
      picked = idx[cursor];
    }
    done[picked] = true;
    out.add(boxes[picked]);
    for (final j in after[picked]) {
      if (--waiting[j] == 0 && !done[j]) ready.add(j);
    }
  }
  return out;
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
  final parts = boxesOf(room, rack);
  final body = parts.where((b) => b.decor.containsValue('rack')).firstOrNull ?? parts.first;
  final front = body.faces().firstWhere((f) => f.side == (s.face == 'rear' ? 'back' : 'front'));
  final (top, bottom) = slotSpan(rack, s, front.height);
  P3 at(double u, double v) => _add(_add(front.origin, _scale(front.right, u / front.width)), _scale(front.down, v / front.height));
  // 19 in panels inside the rack's posts: rails 482.6 mm apart, centred.
  final pw = math.min(482.6, front.width - 20);
  final x0 = (front.width - pw) / 2;
  return [at(x0, top), at(x0 + pw, top), at(x0 + pw, bottom), at(x0, bottom)];
}

/// Top and bottom (mm down from the top of the rack's front, [height] mm
/// tall: the rails' face, or the whole rack) of slot [s].
(double, double) slotSpan(RoomObject rack, RackSlot s, [double? height]) {
  final h = height ?? rack.h;
  final (foot, _) = rackMargins(h, rack.units);
  final bottom = h - foot - (s.u.$1 - 1) * rackUnitMm;
  final top = h - foot - s.u.$2 * rackUnitMm;
  return (top, bottom);
}

/// The plain space below U1 and above the top unit on a rack front [h] mm
/// tall holding [units]: 60 and at least 40 mm when there is room, less
/// when the rack's units fill its front (a 12U rack 640 mm tall), so U1 is
/// never pushed off the bottom of the face.
(double, double) rackMargins(double h, int? units) {
  if (units == null) return (60, h - 60 - ((h - 100) / rackUnitMm).floor() * rackUnitMm);
  final slack = math.max(0.0, h - units * rackUnitMm);
  final foot = math.min(60.0, slack * .6);
  return (foot, slack - foot);
}

/// The view of the whole room into its corner, fitted to a [w] x [h]
/// screen: everything in the room and the corner itself fill the screen;
/// the walls run on past its edges when the screen is narrow. [whole]
/// fits the entire floor and walls instead (the floor plan for editing).
RoomCamera roomViewpoint(Room room, double w, double h, {double yaw = RoomCamera.cornerYaw, double pitch = RoomCamera.roomPitch, bool whole = false}) {
  final (floor, lw, rw) = roomShell(room);
  final pts = <P3>[(0, 0, 0), if (room.walled) (0, 0, math.min(room.height, 1900))];
  if (whole || room.objects.isEmpty) pts.addAll([...floor.corners, if (room.walled) ...[...lw.corners, ...rw.corners]]);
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

/// [o] from any direction ([yaw], [pitch]), filling the screen: the
/// shape preview's turntable.
RoomCamera objectViewpointFrom(Room room, RoomObject o, double w, double h, {required double yaw, required double pitch}) =>
    _fit([for (final b in boxesOf(room, o)) for (final f in b.faces()) ...f.corners], yaw, pitch, w, h, margin: 0.12);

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

P3 _sub(P3 p, P3 q) => (p.$1 - q.$1, p.$2 - q.$2, p.$3 - q.$3);
P3 _add(P3 p, P3 q) => (p.$1 + q.$1, p.$2 + q.$2, p.$3 + q.$3);
P3 _scale(P3 p, double k) => (p.$1 * k, p.$2 * k, p.$3 * k);
double _dot(P3 p, P3 q) => p.$1 * q.$1 + p.$2 * q.$2 + p.$3 * q.$3;
double _len(P3 p) => math.sqrt(_dot(p, p));
P3 _cross(P3 p, P3 q) => (p.$2 * q.$3 - p.$3 * q.$2, p.$3 * q.$1 - p.$1 * q.$3, p.$1 * q.$2 - p.$2 * q.$1);

// ---- cables between things in the room ----

/// The links drawn as cables: physical ones a person could trace by hand.
/// Not drawn: dual-boot and docker (not cables), sata and pcie (inside the
/// box), bluetooth (no wire). Network cables are drawn once a file declares
/// one; reachability (`peers`) never is.
const cableVias = {'usb', 'power', 'audio', 'network', 'thunderbolt', 'serial'};

/// One cable in the room: declared in the room file (`cables`, with its
/// ports, length and clips) or reported by a device file's `node.links`
/// (nothing guessed but its route). [path] is where it settles, hanging
/// from its plugs ([settleCable]).
class RoomCable {
  RoomCable({required this.fromId, required this.toId, required this.via, this.detail, required this.from, required this.to, this.fromSlot, this.toSlot, required this.path, required this.live, this.id, this.fromPort, this.toPort, this.route, this.reported = true});
  final String fromId, toId, via;
  final String? detail;
  final RoomObject from, to;
  final RackSlot? fromSlot, toSlot;
  final List<P3> path;

  /// False when either end says it is unplugged (`connected: false`).
  final bool live;

  /// The declared cable's id (null for one only reported).
  final String? id;

  /// The ports it is plugged into, when declared.
  final String? fromPort, toPort;

  /// Its length, where that came from, and whether it is too short.
  final CableRoute? route;

  /// True when a device reports this link; false for one only planned in
  /// the room file.
  final bool reported;
}

/// The cables between objects in [room]: every cable the room file
/// declares, and every physical link in the `node.links` of [reports]
/// (devices and things) that no declared cable already covers. A link
/// whose ends aren't both in the room is left out; a link declared from
/// both ends is drawn once.
List<RoomCable> roomCables(Room room, Iterable<Report> reports) {
  final byId = {for (final r in reports) r.id: r};
  (RoomObject, RackSlot?)? locate(String id) {
    final o = room.objects.where((o) => o.ids.contains(id)).firstOrNull;
    if (o != null) return (o, null);
    for (final rack in room.objects) {
      final s = rack.slots.where((s) => s.observes == id).firstOrNull;
      if (s != null) return (rack, s);
    }
    return null;
  }

  String end((RoomObject, RackSlot?) e) => '${e.$1.id}/${e.$2?.u.$1 ?? '-'}/${e.$2?.face ?? '-'}';
  final seen = <String>{};
  final out = <RoomCable>[];
  final perPair = <String, int>{};
  int lane(RoomObject a, RoomObject b) {
    final pair = ([a.id, b.id]..sort()).join('|');
    return perPair[pair] = (perPair[pair] ?? -1) + 1;
  }

  (P3, P3, PlugSize) plug((RoomObject, RackSlot?) e, String? port, double off) {
    if (port != null && e.$2 == null) {
      final p = portInRoom(room, e.$1, port);
      final kind = shapePorts(room.library.forObject(e.$1.shape, e.$1.kind)).where((q) => q.id == port).firstOrNull?.kind;
      if (p != null) return (p.$1, p.$2, plugSize(kind));
    }
    final at = _cableEnd(room, e.$1, e.$2, off);
    final (fa, fb) = e.$1.front;
    return (at, (-fa, -fb, 0.0), plugSize(null));
  }

  // Each socket takes one plug.
  final taken = <String, Set<String>>{};
  final problems = cableProblems(room);
  for (final c in roomCableDecls(room)) {
    final ao = room.object(c.from.object), bo = room.object(c.to.object);
    if (ao == null || bo == null) continue;
    // A cable that can't physically be there isn't drawn
    // ([cableProblems] says why).
    if (problems.containsKey(c.id)) continue;
    for (final e in [c.from, c.to]) {
      if (e.port != null) (taken[e.object] ??= {}).add(e.port!);
    }
    final a = (ao, null as RackSlot?), b = (bo, null as RackSlot?);
    final n = lane(ao, bo);
    final (pa, da, sa) = plug(a, c.from.port, n * 25.0);
    final (pb, db, sb) = plug(b, c.to.port, n * 25.0);
    final route = settleCable(room, pa, da, pb, db, length: c.length, lengthSrc: c.lengthSrc, clips: c.clips, radius: (c.diameter ?? 6) / 2, aPlug: sa, bPlug: sb);
    final ends = [end(a), end(b)]..sort();
    seen.add('${ends[0]}|${ends[1]}|${c.via}');
    final reportFrom = byId[ao.observes ?? ''], reportTo = byId[bo.observes ?? ''];
    out.add(RoomCable(
      id: c.id,
      fromId: ao.observes ?? ao.id,
      toId: bo.observes ?? bo.id,
      via: c.via,
      from: ao,
      to: bo,
      fromPort: c.from.port,
      toPort: c.to.port,
      path: route.points,
      route: route,
      live: reportFrom?.connected != false && reportTo?.connected != false,
      reported: false,
    ));
  }

  for (final r in reports) {
    for (final l in r.node?.links ?? const <NodeLink>[]) {
      if (!cableVias.contains(l.via)) continue;
      final a = locate(r.id), b = locate(l.to);
      if (a == null || b == null) continue;
      if (a.$1.id == b.$1.id && a.$2 == b.$2) continue;
      // Once per pair of room ends: both systems of a dual-boot machine
      // declare the same UPS cable, and so do both ends of a link.
      final ends = [end(a), end(b)]..sort();
      if (!seen.add('${ends[0]}|${ends[1]}|${l.via}')) continue;
      final n = lane(a.$1, b.$1);
      final live = r.connected != false && byId[l.to]?.connected != false;
      // A reported cable goes into a free socket that takes it, when the
      // shape has one.
      String? pick((RoomObject, RackSlot?) e) {
        if (e.$2 != null) return null;
        final p = portFor(room.library.forObject(e.$1.shape, e.$1.kind), l.via, taken[e.$1.id] ?? const {});
        if (p != null) (taken[e.$1.id] ??= {}).add(p.id);
        return p?.id;
      }

      final portA = pick(a), portB = pick(b);
      final (pa, da, sa) = plug(a, portA, n * 25.0);
      final (pb, db, sb) = plug(b, portB, n * 25.0);
      final route = settleCable(room, pa, da, pb, db, radius: 3, aPlug: sa, bPlug: sb);
      out.add(RoomCable(
        fromId: r.id,
        toId: l.to,
        via: l.via,
        detail: l.detail,
        from: a.$1,
        to: b.$1,
        fromSlot: a.$2,
        toSlot: b.$2,
        fromPort: portA,
        toPort: portB,
        path: route.points,
        route: route,
        live: live,
      ));
    }
  }
  return out;
}

/// Where a cable leaves [o] (or slot [s] of a rack): the middle of its back,
/// a little above its bottom (or at the slot's height), nudged by [off]
/// along the back.
P3 _cableEnd(Room room, RoomObject o, RackSlot? s, double off) {
  final (fa, fb) = o.front;
  final (xa, xb) = o.across;
  var a = o.a - fa * o.d / 2 + xa * off, b = o.b - fb * o.d / 2 + xb * off;
  // A hand's width off the walls: cables don't run flat against them.
  if (room.walled) {
    a = math.max(a, 60.0);
    b = math.max(b, 60.0);
  }
  final base = room.baseOf(o);
  final (top, bottom) = s == null ? (0.0, 0.0) : slotSpan(o, s);
  final z = s == null ? base + math.min(o.h / 3, 60.0) : base + o.h - (top + bottom) / 2;
  return (a, b, z);
}

/// How sharply a part catches light, from what it is made of: 0 for matte
/// paint, wood, cloth and plastic; higher for metal and glass, the sharper
/// the glint. Read from the part's palette name ([SceneBox.color]) and its
/// face's decoration.
double shineOf(String color, [String? decor]) {
  if (decor == 'glass' || decor == 'screen' || decor == 'clear') return 60;
  const metal = {'steel', 'chrome', 'nickel', 'metal', 'silver', 'brass', 'gold', 'screw', 'bolt', 'fret', 'frets', 'string', 'strings', 'hardware', 'aluminium', 'aluminum'};
  if (color == 'glass' || color == 'lens') return 60;
  if (metal.contains(color)) return 24;
  return 0;
}

// ---- mounting gear in a rack (Wilson 2026-12-07: "I also can't find a
// good way to put equipment on rackmounts or rearrange their mounting") ----

/// Whether [o] goes in a 19-inch rack: its shape is rack gear
/// ([isRackGear]), or a rack panel's width with a front panel.
bool mountsInRack(Room room, RoomObject o) {
  if (o.kind == 'rack') return false;
  if (o.extra['rack-unit'] is Map) return true;
  final d = room.library.forObject(o.shape, o.kind);
  return isRackGear(d) || (o.w >= 400 && o.w <= 483 && room.library.forRackSlot(product: o.shape) != null);
}

/// How many units [o] takes in a rack.
int rackUnitsOf(RoomObject o) => switch (o.extra['rack-unit']) {
      {'units': final int n} when n > 0 => n,
      _ => math.max(1, (o.h / rackUnitMm - 0.05).ceil()),
    };

/// The unit of [rack]'s front under screen point ([x], [y]), or null.
int? rackUnitAt(Room room, RoomObject rack, RoomCamera cam, double x, double y) {
  final n = rack.units;
  if (n == null) return null;
  for (var u = 1; u <= n; u++) {
    final q = slotQuad(room, rack, RackSlot(u: (u, u)));
    if (q != null && _inside([for (final c in q) cam.project(c)], x, y)) return u;
  }
  return null;
}

/// Whether units [lo] to [hi] of [rack]'s front are free (but for [except]).
bool rackFree(RoomObject rack, int lo, int hi, {RackSlot? except, String face = 'front'}) {
  if (lo < 1 || hi > (rack.units ?? 0)) return false;
  return rack.slots.every((s) => identical(s, except) || s.face != face || s.u.$2 < lo || s.u.$1 > hi);
}

/// The units [count] tall nearest to [at] (its bottom unit) that are
/// free on [rack]'s front, or null when none are.
(int, int)? rackSpotNear(RoomObject rack, int at, int count, {RackSlot? except}) {
  final n = rack.units ?? 0;
  for (var d = 0; d < n; d++) {
    for (final lo in [at - d, at + d]) {
      if (rackFree(rack, lo, lo + count - 1, except: except)) return (lo, lo + count - 1);
    }
  }
  return null;
}

/// Mounts [o] in [rack] at units [u]: it becomes one of the rack's slots,
/// keeping its name, what it observes and its model.
RackSlot mountInRack(Room room, RoomObject rack, RoomObject o, (int, int) u) {
  final was = o.extra['rack-unit'];
  final s = RackSlot(
      u: u, name: o.name, observes: o.observes, product: o.shape,
      panel: was is Map ? was['panel'] as String? : null);
  rack.slots.add(s);
  room.objects.removeWhere((x) => x.id == o.id);
  return s;
}

/// Takes [s] out of [rack] and stands it on the floor at ([a], [b]) as a
/// thing of its own.
RoomObject unmountFromRack(Room room, RoomObject rack, RackSlot s, double a, double b) {
  final d = rackGearShape(room.library, s) ?? (s.product == null ? null : room.library.shapes[s.product]);
  rack.slots.remove(s);
  final o = RoomObject(
      id: roomObjectId(room, d?.kind ?? 'box'), kind: d?.kind ?? 'box', name: s.name ?? d?.name ?? 'Rack unit', a: a, b: b,
      w: d?.size.$1 ?? 482.6, d: d?.size.$2 ?? 300, h: d?.size.$3 ?? s.units * rackUnitMm, rot: rack.rot, observes: s.observes, shape: d?.id,
      // Out of the rack it is still rack gear: it remembers its height in
      // units and its panel art, so it can go back in as it was.
      extra: {'rack-unit': {'units': s.units, if (s.panel != null) 'panel': s.panel}});
  room.objects.add(o);
  return o;
}


// ---- attaching: mounts (`kind: mount` snaps) ----

/// A mount on [o] where it is in the room: its point, the way it faces
/// out and the way is up on it, posed by [o]'s joints.
({P3 at, P3 dir, P3 up}) mountPose(Room room, RoomObject o, ShapeSnap m) {
  final def = room.library.forObject(o.shape, o.kind);
  final k = _scaleOf(o, def);
  final angles = jointAngles(o);
  final p = def.posedPoint(angles, m.part, m.at);
  final d = def.posedDir(angles, m.part, m.dir ?? (0, 1, 0)), u = def.posedDir(angles, m.part, m.up ?? (0, 0, 1));
  final t = o.rot * math.pi / 180;
  final f = (math.sin(t), math.cos(t)), x = (-f.$2, f.$1);
  P3 turn(P3 v) => (x.$1 * v.$1 + f.$1 * v.$2, x.$2 * v.$1 + f.$2 * v.$2, v.$3);
  final at = turn((p.$1 * k.$1, p.$2 * k.$2, p.$3 * k.$3));
  return (at: (o.a + at.$1, o.b + at.$2, room.baseOf(o) + at.$3), dir: turn(d), up: turn(u));
}

/// The fitting [o] attaches by (a mount snap with `fits`), if any.
ShapeSnap? fittingOf(Room room, RoomObject o) =>
    room.library.forObject(o.shape, o.kind).snaps.where((s) => s.kind == 'mount' && s.fits != null).firstOrNull;

/// The free mount near [o] that takes its fitting: on what (holder) and
/// which snap. Near is within [reach] mm on the plan of where [o]'s own
/// fitting is now.
(RoomObject, ShapeSnap)? attachTarget(Room room, RoomObject o, {double reach = 150}) {
  final fit = fittingOf(room, o);
  if (fit == null) return null;
  final mine = {o.id, for (final r in riders(room, o)) r.id};
  final here = mountPose(room, o, fit).at;
  (RoomObject, ShapeSnap)? best;
  var bestD = reach;
  for (final x in room.objects) {
    if (mine.contains(x.id)) continue;
    for (final m in room.library.forObject(x.shape, x.kind).snaps) {
      if (m.kind != 'mount' || !m.accepts.contains(fit.fits)) continue;
      if (room.objects.any((y) => y.id != o.id && y.on == x.id && y.extra['attach'] == m.id)) continue; // taken
      final at = mountPose(room, x, m).at;
      final d = math.sqrt(math.pow(at.$1 - here.$1, 2) + math.pow(at.$2 - here.$2, 2));
      if (d < bestD) {
        bestD = d;
        best = (x, m);
      }
    }
  }
  return best;
}

/// Attaches [o] to mount [m] of [holder]: turned so its fitting faces the
/// mount's way with up matching, its fitting on the mount's point. It then
/// stands on [holder] (`on`, `extra['attach']`) and follows it.
void attachTo(Room room, RoomObject holder, ShapeSnap m, RoomObject o) {
  final fit = fittingOf(room, o)!;
  final pose = mountPose(room, holder, m);
  // Heading of a horizontal direction: rot turns (0, 1) in the shape's
  // frame to (sin rot, cos rot) on the plan.
  double heading(double a, double b) => math.atan2(a, b) * 180 / math.pi;
  final def = room.library.forObject(o.shape, o.kind);
  final fd = fit.dir ?? (0, -1, 0), fu = fit.up ?? (0, 0, 1);
  // Match whichever of the mount's out and up lies flatter: a plug faces
  // into its socket (its dir against the mount's), up stays up.
  final flatDir = math.sqrt(pose.dir.$1 * pose.dir.$1 + pose.dir.$2 * pose.dir.$2), flatUp = math.sqrt(pose.up.$1 * pose.up.$1 + pose.up.$2 * pose.up.$2);
  final (want, mine) = flatDir >= flatUp ? ((-pose.dir.$1, -pose.dir.$2), fd) : ((pose.up.$1, pose.up.$2), fu);
  if ((mine.$1 * mine.$1 + mine.$2 * mine.$2) > 1e-6 && (want.$1 * want.$1 + want.$2 * want.$2) > 1e-6) {
    o.rot = ((heading(want.$1, want.$2) - heading(-mine.$1, mine.$2)) % 360 + 360) % 360;
  }
  o
    ..on = holder.id
    ..z = 0;
  o.extra
    ..['attach'] = m.id
    ..remove('level')
    ..remove('placed')
    ..remove('mount');
  // Its fitting on the mount's point.
  final k = _scaleOf(o, def);
  final p = def.posedPoint(jointAngles(o), fit.part, fit.at);
  final t = o.rot * math.pi / 180;
  final f = (math.sin(t), math.cos(t)), x = (-f.$2, f.$1);
  o.a = pose.at.$1 - (x.$1 * p.$1 * k.$1 + f.$1 * p.$2 * k.$2);
  o.b = pose.at.$2 - (x.$2 * p.$1 * k.$1 + f.$2 * p.$2 * k.$2);
}

/// Puts everything attached to [holder] back on its mounts (after its
/// joints moved or it turned).
void reseatAttached(Room room, RoomObject holder) {
  final snaps = room.library.forObject(holder.shape, holder.kind).snaps;
  for (final o in [...room.objects]) {
    if (o.on != holder.id || o.extra['attach'] is! String) continue;
    final m = snaps.where((s) => s.id == o.extra['attach']).firstOrNull;
    if (m == null) {
      o.extra.remove('attach');
      continue;
    }
    attachTo(room, holder, m, o);
    reseatAttached(room, o);
  }
}

/// How high above [holder]'s bottom [o]'s bottom is when attached: the
/// mount's height less its own fitting's.
double? attachedHeight(Room room, RoomObject holder, RoomObject o) {
  final id = o.extra['attach'];
  if (id is! String) return null;
  final m = room.library.forObject(holder.shape, holder.kind).snaps.where((s) => s.id == id && s.kind == 'mount').firstOrNull;
  final fit = fittingOf(room, o);
  if (m == null || fit == null) return null;
  final hd = room.library.forObject(holder.shape, holder.kind), od = room.library.forObject(o.shape, o.kind);
  final mz = hd.posedPoint(jointAngles(holder), m.part, m.at).$3 * _scaleOf(holder, hd).$3;
  final fz = od.posedPoint(jointAngles(o), fit.part, fit.at).$3 * _scaleOf(o, od).$3;
  return mz - fz;
}
