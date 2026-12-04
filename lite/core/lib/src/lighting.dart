import 'dart:math' as math;

import 'room.dart';
import 'room_view.dart';

// Where light comes from in a room, and what reaches a point: soft
// shadows from real objects, darker corners and undersides. All in world
// millimetres and cached on a world grid, so a point is lit the same from
// every camera and nothing crawls as the view moves. The scene's light
// pass (paintScene) asks [RoomLighting] per pixel.

/// The lights a room has, from its things: lamps glow warm at their shade,
/// screens that are on glow cool off their glass, windows let daylight in.
/// [isOn] says whether a powered thing is on (a screen of a device that
/// isn't reporting is dark).
List<SceneLight> roomLights(Room room, {bool Function(RoomObject o)? isOn}) {
  final out = <SceneLight>[];
  for (final o in room.objects) {
    final on = isOn?.call(o) ?? true;
    switch (o.kind) {
      case 'lamp':
        if (!on) continue;
        // The bulb sits in the shade (its lower part), else under the top.
        final shade = boxesOf(room, o).where((b) => const ['shade', 'bulb', 'head'].any(b.part.contains)).firstOrNull;
        final top = room.baseOf(o) + o.h;
        final at = shade == null ? (o.a, o.b, top - math.min(80.0, o.h * .2)) : (shade.a, shade.b, shade.z + shade.h * .3);
        out.add(SceneLight(at, tint: (1.0, .82, .58), power: room.closed ? .9 : .32, range: 2200, radius: 35));
      case 'window':
        final n = _wallNormal(room, o);
        if (n == null) continue;
        // Daylight through the glass: a wide, soft panel light just inside.
        final z = room.baseOf(o) + o.h / 2;
        out.add(SceneLight((o.a + n.$1 * 60, o.b + n.$2 * 60, z), tint: (.82, .88, 1.0), power: .9, range: 5000, dir: (n.$1 * .8, n.$2 * .8, -.6), radius: math.max(o.w, o.h) / 2));
      default:
        if (!on) continue;
        // Anything with a lit screen.
        for (final b in boxesOf(room, o)) {
          for (final f in b.faces()) {
            if (!const {'glass', 'screen'}.contains(b.decorOn(f.side)) || f.width < 60 || f.height < 40) continue;
            final n = f.normal;
            final c = _add(f.origin, _add(_scale(f.right, .5), _scale(f.down, .5)));
            // A soft cool spill in front of the screen, mostly ahead.
            out.add(SceneLight(_add(c, _scale(n, 20)), tint: (.6, .78, 1.0), power: .16, range: 900, dir: n, cone: .35, radius: math.max(f.width, f.height) / 2));
          }
        }
    }
  }
  return out;
}

/// The way into the room from the wall [o] hangs on, or null when it is
/// not against a wall.
P3? _wallNormal(Room room, RoomObject o) {
  if (!room.walled) return null;
  // Walls at a = 0 and b = 0 (roomShell): the nearer one.
  final f = o.footprint();
  final toA = f.map((p) => p.$1).reduce(math.min), toB = f.map((p) => p.$2).reduce(math.min);
  if (math.min(toA, toB) > 120) return null;
  return toA <= toB ? (1.0, 0.0, 0.0) : (0.0, 1.0, 0.0);
}

/// What light reaches points of [room]: soft shadows and ambient occlusion
/// against the room's solid parts and its walls and floor. Answers are
/// cached on a [cell] mm grid and blended between grid points, so shadows
/// have soft, stable edges and a frame costs little once the room has been
/// seen. Make a new one when the room changes.
class RoomLighting {
  RoomLighting(this.room, this.lights, {this.cell = 20}) {
    for (final o in room.objects) {
      if (const {'window', 'door', 'poster', 'picture', 'rug'}.contains(o.kind)) continue;
      final parts = [
        for (final b in boxesOf(room, o))
          // Thin trim and tiny details cast nothing you'd see.
          if (math.max(b.w, math.max(b.d, b.h)) >= 25 && math.min(b.w, math.min(b.d, b.h)) >= 1.5) _Box.of(b),
      ];
      if (parts.isEmpty) continue;
      _groups.add(_Group(o.id, parts));
    }
    // Groups by the floor cells their bounds cover, so a ray tests only
    // what it passes near however many things the room holds.
    for (final (i, g) in _groups.indexed) {
      for (var x = (g.bounds.lo.$1 / _bin).floor(); x <= (g.bounds.hi.$1 / _bin).floor(); x++) {
        for (var y = (g.bounds.lo.$2 / _bin).floor(); y <= (g.bounds.hi.$2 / _bin).floor(); y++) {
          (_bins[_binKey(x, y)] ??= []).add(i);
        }
      }
    }
    _stamp = List.filled(_groups.length, 0);
    if (room.walled) {
      final (floor, lw, rw) = roomShell(room);
      _planes.addAll([floor, lw, rw]);
    } else {
      _planes.add(roomShell(room).$1);
    }
  }

  final Room room;
  final List<SceneLight> lights;

  /// Grid spacing, mm.
  final double cell;

  final _groups = <_Group>[];
  static const _bin = 500.0;
  final _bins = <int, List<int>>{};
  late final List<int> _stamp;
  var _ray = 0;

  /// Cached answers, at most [cap] (then the cache starts over).
  static const cap = 1500000;

  /// How many rays have been cast (for the stress test and the perf log).
  int rays = 0;

  static int _binKey(int x, int y) => (x + 4096) * 8192 + (y + 4096);
  final _planes = <Face>[];
  final _shadow = <int, double>{};
  final _ambient = <int, double>{};

  /// How much of light [i] reaches [at] on a surface facing [normal], 0 to
  /// 1, before distance and angle: 1 in full view of the whole source, 0
  /// fully behind something, in between in the soft edge.
  double visibility(int i, P3 at, P3 normal) =>
      _trim(_shadow) ?? _fade(lights[i], at) * _blend(at, normal, (p, k) => _shadow[_key(p, k, i + 1)] ??= _visibleAt(lights[i], p, normal));

  /// Light thins out smoothly to nothing at its range, never stops at a
  /// hard edge.
  static double _fade(SceneLight l, P3 at) {
    final d = _len(_sub(l.at, at)) / l.range;
    if (d >= 1) return 0;
    final w = 1 - d * d;
    return w * w;
  }

  /// How open the sky over [at] is, 0 to 1: 1 on an open floor, less in a
  /// corner, under a desk, between close things.
  double ambient(P3 at, P3 normal) => _trim(_ambient) ?? _blend(at, normal, (p, k) => _ambient[_key(p, k, 0)] ??= _openAt(p, normal));

  final _shade = <int, (double, double, double, double)>{};

  /// Everything a pixel needs in one lookup: the light from every source
  /// (shadowed, faded) and the ambient share, worked out once per grid
  /// point and blended. This is what the light pass calls per pixel.
  (double, double, double, double) shade(P3 at, P3 normal) {
    if (_shade.length > cap) _shade.clear();
    final gx = at.$1 / cell, gy = at.$2 / cell, gz = at.$3 / cell;
    final x0 = gx.floor(), y0 = gy.floor(), z0 = gz.floor();
    final fx = gx - x0, fy = gy - y0, fz = gz - z0;
    final nk = _normalKey(normal);
    var r = 0.0, g = 0.0, b = 0.0, a = 0.0;
    for (var c = 0; c < 8; c++) {
      final dx = c & 1, dy = (c >> 1) & 1, dz = (c >> 2) & 1;
      final w = (dx == 1 ? fx : 1 - fx) * (dy == 1 ? fy : 1 - fy) * (dz == 1 ? fz : 1 - fz);
      if (w < 1e-6) continue;
      final v = _shade[_gridKey(x0 + dx, y0 + dy, z0 + dz, nk)] ??= () {
        final p = ((x0 + dx) * cell, (y0 + dy) * cell, (z0 + dz) * cell);
        final off = _dot(_sub(p, at), normal);
        final q = off < 2 ? _add(p, _scale(normal, 2 - off)) : p;
        final (lr, lg, lb) = _directAt(q, normal);
        return (lr, lg, lb, _openAt(q, normal));
      }();
      r += w * v.$1;
      g += w * v.$2;
      b += w * v.$3;
      a += w * v.$4;
    }
    return (r, g, b, a);
  }

  (double, double, double) _directAt(P3 at, P3 normal) {
    var r = 0.0, g = 0.0, b = 0.0;
    for (final l in lights) {
      final to = _sub(l.at, at);
      final dist = _len(to);
      if (dist >= l.range || dist < 1e-6) continue;
      final dir = _scale(to, 1 / dist);
      final lambert = _dot(dir, normal);
      if (lambert <= 0) continue;
      var k = l.power * lambert / (1 + dist * dist / 1e6);
      if (l.dir case final d?) {
        final c = -_dot(dir, d);
        if (c < l.cone) continue;
        k *= ((c - l.cone) / .08).clamp(0.0, 1.0);
      }
      if (k < .01) continue;
      k *= _visibleAt(l, at, normal) * _fade(l, at);
      r += k * l.tint.$1;
      g += k * l.tint.$2;
      b += k * l.tint.$3;
    }
    return (r, g, b);
  }

  // Starts a full cache over (returns null: carry on).
  static double? _trim(Map<int, double> cache) {
    if (cache.length > cap) cache.clear();
    return null;
  }

  /// The light (0..1 per channel, may exceed 1 near a source) reaching
  /// [at] on a surface facing [normal]: every source, faded with distance,
  /// angle and shadow.
  (double, double, double) direct(P3 at, P3 normal) {
    var r = 0.0, g = 0.0, b = 0.0;
    for (var i = 0; i < lights.length; i++) {
      final l = lights[i];
      final to = _sub(l.at, at);
      final dist = _len(to);
      if (dist >= l.range || dist < 1e-6) continue;
      final dir = _scale(to, 1 / dist);
      final lambert = _dot(dir, normal);
      if (lambert <= 0) continue;
      var k = l.power * lambert / (1 + dist * dist / 1e6);
      if (l.dir case final d?) {
        final c = -_dot(dir, d);
        if (c < l.cone) continue;
        k *= ((c - l.cone) / .08).clamp(0.0, 1.0);
      }
      if (k < .01) continue;
      k *= visibility(i, at, normal);
      r += k * l.tint.$1;
      g += k * l.tint.$2;
      b += k * l.tint.$3;
    }
    return (r, g, b);
  }

  // Trilinear blend of a cached value at the eight grid points round [at],
  // each moved onto the surface's side so it doesn't sample inside a
  // solid.
  double _blend(P3 at, P3 normal, double Function(P3 p, int k) f) {
    final gx = at.$1 / cell, gy = at.$2 / cell, gz = at.$3 / cell;
    final x0 = gx.floor(), y0 = gy.floor(), z0 = gz.floor();
    final fx = gx - x0, fy = gy - y0, fz = gz - z0;
    final nk = _normalKey(normal);
    var sum = 0.0;
    for (var c = 0; c < 8; c++) {
      final dx = c & 1, dy = (c >> 1) & 1, dz = (c >> 2) & 1;
      final w = (dx == 1 ? fx : 1 - fx) * (dy == 1 ? fy : 1 - fy) * (dz == 1 ? fz : 1 - fz);
      if (w < 1e-6) continue;
      final p = ((x0 + dx) * cell, (y0 + dy) * cell, (z0 + dz) * cell);
      // Lift onto the lit side of the surface's plane.
      final off = _dot(_sub(p, at), normal);
      final q = off < 2 ? _add(p, _scale(normal, 2 - off)) : p;
      sum += w * f(q, _gridKey(x0 + dx, y0 + dy, z0 + dz, nk));
    }
    return sum;
  }

  static int _normalKey(P3 n) {
    // 26 directions: each axis -1, 0 or 1.
    int s(double v) => v > .38 ? 2 : (v < -.38 ? 0 : 1);
    return s(n.$1) * 9 + s(n.$2) * 3 + s(n.$3);
  }

  static int _gridKey(int x, int y, int z, int n) => (((x & 0x3ff) * 1024 + (y & 0x3ff)) * 512 + (z & 0x1ff)) * 32 + n;

  static int _key(P3 p, int k, int light) => k * 64 + light;

  double _visibleAt(SceneLight l, P3 p, P3 n) {
    // Rays to points spread over the source: the share that gets there.
    final to = _sub(l.at, p);
    final dist = _len(to);
    if (dist < 1e-6) return 1;
    final w = _scale(to, 1 / dist);
    final u0 = _cross(w, w.$3.abs() < .9 ? (0.0, 0.0, 1.0) : (1.0, 0.0, 0.0));
    final u = _scale(u0, 1 / _len(u0)), v = _cross(w, u);
    var seen = 0;
    for (final (s, t) in _disc) {
      final target = _add(l.at, _add(_scale(u, s * l.radius), _scale(v, t * l.radius)));
      // A source doesn't shade itself (a bulb inside its shade).
      if (!_blocked(_add(p, _scale(n, 1.5)), target, except: _ownerOf(l))) seen++;
    }
    return seen / _disc.length;
  }

  final _owners = Map<SceneLight, String?>.identity();

  // The thing a light sits in (a bulb in its shade, a fixture's face).
  String? _ownerOf(SceneLight l) => _owners.putIfAbsent(l, () {
        for (final g in _groups) {
          final (lo, hi) = (g.bounds.lo, g.bounds.hi);
          if (l.at.$1 >= lo.$1 - 30 && l.at.$1 <= hi.$1 + 30 && l.at.$2 >= lo.$2 - 30 && l.at.$2 <= hi.$2 + 30 && l.at.$3 >= lo.$3 - 30 && l.at.$3 <= hi.$3 + 30) return g.id;
        }
        return null;
      });

  double _openAt(P3 p, P3 n) {
    // Rays over the hemisphere, out to a hand's span: the share that
    // escape. Corners and undersides come out darker.
    final u0 = _cross(n, n.$3.abs() < .9 ? (0.0, 0.0, 1.0) : (1.0, 0.0, 0.0));
    final u = _scale(u0, 1 / _len(u0)), v = _cross(n, u);
    final from = _add(p, _scale(n, 1.5));
    var open = 0.0, total = 0.0;
    for (final (s, t, up) in _hemisphere) {
      final d = _add(_add(_scale(u, s), _scale(v, t)), _scale(n, up));
      total += up;
      if (!_blocked(from, _add(from, _scale(d, 260)))) open += up;
    }
    return open / total;
  }

  bool _blocked(P3 from, P3 to, {String? except}) {
    rays++;
    final d = _sub(to, from);
    // Walk the floor cells under the segment (Amanatides and Woo).
    final ray = ++_ray;
    var cx = (from.$1 / _bin).floor(), cy = (from.$2 / _bin).floor();
    final ex = (to.$1 / _bin).floor(), ey = (to.$2 / _bin).floor();
    final sx = d.$1 > 0 ? 1 : -1, sy = d.$2 > 0 ? 1 : -1;
    final ddx = d.$1.abs() < 1e-12 ? double.infinity : _bin / d.$1.abs(), ddy = d.$2.abs() < 1e-12 ? double.infinity : _bin / d.$2.abs();
    var tx = d.$1.abs() < 1e-12 ? double.infinity : ((sx > 0 ? (cx + 1) * _bin - from.$1 : from.$1 - cx * _bin) / d.$1.abs());
    var ty = d.$2.abs() < 1e-12 ? double.infinity : ((sy > 0 ? (cy + 1) * _bin - from.$2 : from.$2 - cy * _bin) / d.$2.abs());
    for (var steps = 0; steps < 4096; steps++) {
      for (final i in _bins[_binKey(cx, cy)] ?? const <int>[]) {
        if (_stamp[i] == ray) continue;
        _stamp[i] = ray;
        final g = _groups[i];
        if (g.id == except || !g.bounds.hits(from, d)) continue;
        for (final b in g.parts) {
          if (b.hits(from, d)) return true;
        }
      }
      if (cx == ex && cy == ey) break;
      if (tx < ty) {
        if (tx > 1) break;
        cx += sx;
        tx += ddx;
      } else {
        if (ty > 1) break;
        cy += sy;
        ty += ddy;
      }
    }
    for (final f in _planes) {
      if (_hitsFace(f, from, d)) return true;
    }
    return false;
  }

  static bool _hitsFace(Face f, P3 from, P3 d) {
    final n = f.normal;
    final den = _dot(n, d);
    if (den.abs() < 1e-9) return false;
    final t = _dot(n, _sub(f.origin, from)) / den;
    if (t <= 1e-4 || t >= 1) return false;
    final p = _sub(_add(from, _scale(d, t)), f.origin);
    final s = _dot(p, f.right) / _dot(f.right, f.right), r = _dot(p, f.down) / _dot(f.down, f.down);
    return s >= 0 && s <= 1 && r >= 0 && r <= 1;
  }

  // Fixed sample patterns (the same every frame).
  static const _disc = [(0.0, 0.0), (.7, 0.0), (-.7, 0.0), (0.0, .7), (0.0, -.7), (.5, .5), (-.5, -.5), (.5, -.5), (-.5, .5)];
  static final _hemisphere = [
    for (var i = 0; i < 12; i++)
      for (final up in const [.35, .8])
        (math.cos(i * math.pi / 6 + up) * math.sqrt(1 - up * up), math.sin(i * math.pi / 6 + up) * math.sqrt(1 - up * up), up),
    (0.0, 0.0, 1.0),
  ];
}

/// A solid part as an oriented box (leaning parts sheared).
class _Box {
  _Box(this.a, this.b, this.z, this.hw, this.hd, this.h, this.c, this.s, this.lean);

  factory _Box.of(SceneBox x) {
    final t = x.rot * math.pi / 180;
    return _Box(x.a, x.b, x.z, x.w / 2, x.d / 2, x.h, math.cos(t), math.sin(t), math.tan(x.lean * math.pi / 180));
  }

  final double a, b, z, hw, hd, h, c, s, lean;

  /// True when the segment from [p] along [d] (t in 0..1) passes through
  /// it. A segment that starts inside doesn't count (a point on a round
  /// part sits inside the box round it).
  bool hits(P3 p, P3 d) {
    // Into the box's frame: x across (-cos, sin), y toward its front
    // (sin, cos), z up; then undo the lean.
    final px = p.$1 - a, py = p.$2 - b, pz = p.$3 - z;
    var lx = -c * px + s * py, ly = s * px + c * py;
    final dx = -c * d.$1 + s * d.$2;
    var dy = s * d.$1 + c * d.$2;
    final lz = pz, dz = d.$3;
    ly -= lz * lean;
    dy -= dz * lean;
    var t0 = 0.0, t1 = 1.0;
    var inside = true;
    for (final (o, v, lo, hi) in [(lx, dx, -hw, hw), (ly, dy, -hd, hd), (lz, dz, 0.0, h)]) {
      if (o < lo || o > hi) inside = false;
      if (v.abs() < 1e-12) {
        if (o < lo || o > hi) return false;
        continue;
      }
      var ta = (lo - o) / v, tb = (hi - o) / v;
      if (ta > tb) (ta, tb) = (tb, ta);
      if (ta > t0) t0 = ta;
      if (tb < t1) t1 = tb;
      if (t0 > t1) return false;
    }
    return !inside;
  }
}

/// One object's parts with an axis-aligned box round them all.
class _Group {
  _Group(this.id, this.parts) : bounds = _Aabb.round(parts);
  final String id;
  final List<_Box> parts;
  final _Aabb bounds;
}

class _Aabb {
  _Aabb(this.lo, this.hi);

  factory _Aabb.round(List<_Box> parts) {
    var lo = (double.infinity, double.infinity, double.infinity), hi = (-double.infinity, -double.infinity, -double.infinity);
    for (final p in parts) {
      final r = p.hw.abs() + p.hd.abs() + p.h * p.lean.abs();
      lo = (math.min(lo.$1, p.a - r), math.min(lo.$2, p.b - r), math.min(lo.$3, p.z));
      hi = (math.max(hi.$1, p.a + r), math.max(hi.$2, p.b + r), math.max(hi.$3, p.z + p.h));
    }
    return _Aabb(lo, hi);
  }

  final P3 lo, hi;

  bool hits(P3 p, P3 d) {
    var t0 = 0.0, t1 = 1.0;
    for (final (o, v, l, h) in [(p.$1, d.$1, lo.$1, hi.$1), (p.$2, d.$2, lo.$2, hi.$2), (p.$3, d.$3, lo.$3, hi.$3)]) {
      if (v.abs() < 1e-12) {
        if (o < l || o > h) return false;
        continue;
      }
      var ta = (l - o) / v, tb = (h - o) / v;
      if (ta > tb) (ta, tb) = (tb, ta);
      if (ta > t0) t0 = ta;
      if (tb < t1) t1 = tb;
      if (t0 > t1) return false;
    }
    return true;
  }
}

P3 _add(P3 a, P3 b) => (a.$1 + b.$1, a.$2 + b.$2, a.$3 + b.$3);
P3 _sub(P3 a, P3 b) => (a.$1 - b.$1, a.$2 - b.$2, a.$3 - b.$3);
P3 _scale(P3 a, double k) => (a.$1 * k, a.$2 * k, a.$3 * k);
double _dot(P3 a, P3 b) => a.$1 * b.$1 + a.$2 * b.$2 + a.$3 * b.$3;
double _len(P3 a) => math.sqrt(_dot(a, a));
P3 _cross(P3 a, P3 b) => (a.$2 * b.$3 - a.$3 * b.$2, a.$3 * b.$1 - a.$1 * b.$3, a.$1 * b.$2 - a.$2 * b.$1);
