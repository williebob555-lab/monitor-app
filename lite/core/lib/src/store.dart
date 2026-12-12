import 'dart:math' as math;

import 'room.dart';
import 'room_view.dart';
import 'shape.dart';

/// The music store (Wilson 2026-12-03): a closed room you stand inside in
/// first person, stocked with gear from the shape catalog. Every piece of
/// stock is a [RoomObject] like anything in his room, so the same editor
/// rearranges it and the same rules keep it physical; what he could buy
/// wears a price tag (`own: buy`), fixtures and decor are `virtual`.
const storeId = 'music-store';

/// Eye height of a standing person, mm.
const eyeHeight = 1600.0;

/// A new music store, stocked from [lib]. Pieces whose shape is missing
/// from the catalog are left out.
Room musicStore(ShapeLibrary lib) {
  final r = Room(id: storeId, name: 'Music store', layout: 'closed', left: 10000, right: 8000, height: 4200, place: 'store', floor: 'planks-dark', wallLeft: 'paint-navy', wallRight: 'paint-navy');
  void put(String id, String shapeId, double a, double b, {double rot = 0, String? on, String own = 'buy', double z = 0}) {
    final s = lib[shapeId];
    if (s == null) return;
    final (w, d, h) = s.size;
    r.objects.add(RoomObject(id: id, shape: shapeId, kind: s.kind, name: s.name, a: a, b: b, z: z, w: w, d: d, h: h, rot: rot, on: on, own: own));
  }

  // The guitar wall: two slatwall panels along the left wall, acoustics
  // on the top row, electrics below, each hanging from its own hanger.
  for (final (i, a) in [(0, 1200.0), (1, 3600.0)]) {
    put('slatwall-${i + 1}', 'store-slatwall', a, 12.5, own: 'virtual');
  }
  const acoustics = ['store-acoustic-natural', 'store-acoustic-burst', 'store-acoustic-mahogany'];
  const electrics = ['store-electric-burst', 'store-electric-black', 'store-electric-red', 'store-electric-blue'];
  void hang(String id, String shapeId, double a, double top) {
    final g = lib[shapeId];
    if (g == null) return;
    // The neck drops between the hanger's prongs (72 mm apart, 65 to 140
    // mm off the panel) and the headstock rests on their pads, whose tops
    // are 49 mm above the hanger's base. The shape's `hang` snap is the
    // underside of its headstock; its neck's centre sets how far out the
    // guitar hangs.
    final hold = g.snaps.where((s) => s.id == 'hang').firstOrNull?.at.$3 ?? g.size.$3 - 140;
    final neckY = g.parts.where((p) => p.id == 'neck').firstOrNull?.at.$2 ?? 0;
    final z = top - g.size.$3;
    put('$id-hanger', 'store-guitar-hanger', a, 25 + 60, z: z + hold - 49, own: 'virtual');
    put(id, shapeId, a, 25 + 85 - neckY, z: z);
  }

  for (var k = 0; k < 10; k++) {
    hang('acoustic-${k + 1}', acoustics[k % 3], 300 + k * 460, 2300);
  }
  for (var k = 0; k < 12; k++) {
    hang('electric-${k + 1}', electrics[k % 4], 280 + k * 385, 1200);
  }
  // The rack cabinet against the right wall, rails facing into the room,
  // its gear screwed to the front rails from the bottom up.
  const cab = (a: 330.0, b: 1500.0);
  put('rack-cabinet', 'store-rack-cabinet-18u', cab.a, cab.b, rot: 90, own: 'virtual');
  if (r.object('rack-cabinet') != null) {
    var u = 0;
    for (final (id, shapeId, units) in [
      ('power-amp-1', 'store-power-amp-2u', 2),
      ('power-amp-2', 'store-power-amp-2u', 2),
      ('eq-1', 'store-eq-2u', 2),
      ('mixer-1', 'store-mixer-1u', 1),
      ('wireless-1', 'store-wireless-1u', 1),
      ('wireless-2', 'store-wireless-1u', 1),
      ('power-amp-3', 'store-power-amp-2u', 2),
      ('mixer-2', 'store-mixer-1u', 1),
    ]) {
      final g = lib[shapeId];
      if (g == null) continue;
      // Rails' front at 241.5 mm ahead of the cabinet's centre; the
      // unit's ears sit on them, 20 mm of controls proud of its middle.
      final front = g.size.$2 / 2 - 20;
      put(id, shapeId, cab.a + 241.5 + 4 - front, cab.b, rot: 90, z: 132 + u * rackUnitMm + 0.4);
      u += units + (u == 4 ? 1 : 0);
    }
  }
  // A lit glass case in front of the wall, pedals on its shelves and
  // practice amps on its deck.
  const caseAt = (a: 2400.0, b: 2300.0);
  put('glass-case', 'store-glass-case', caseAt.a, caseAt.b, own: 'virtual');
  if (r.object('glass-case') != null) {
    const pedals = ['store-pedal-drive', 'store-pedal-delay', 'store-pedal-fuzz', 'store-pedal-chorus', 'store-pedal-tuner', 'store-pedal-boost'];
    for (final (row, z) in [(0, 726.0), (1, 446.0)]) {
      for (var k = 0; k < 9; k++) {
        put('pedal-${row + 1}-${k + 1}', pedals[(k + row * 2) % pedals.length], caseAt.a - 760 + k * 190, caseAt.b + 60, z: z);
      }
    }
    for (var k = 0; k < 4; k++) {
      put('practice-amp-${k + 1}', k.isEven ? 'store-practice-amp' : 'store-practice-amp-orange', caseAt.a - 600 + k * 400, caseAt.b + 50, z: 132);
    }
  }
  // The ceiling: black open-web joists under the deck, track spots
  // aimed at the guitar wall and the rack, a truss ring over the case and
  // warehouse pendants over the open floor. Every lamp here lights the
  // room (scene lighting reads their `light` faces).
  final top = r.height;
  for (final b in [1600.0, 4000.0, 6400.0]) {
    for (final a in [2500.0, 7500.0]) {
      put('joist-${a ~/ 5000 + 1}-${b ~/ 2400}', 'store-ceiling-joist', a, b, z: top - 300, own: 'virtual');
    }
  }
  for (final (i, a) in [(0, 1200.0), (1, 3600.0)]) {
    put('track-wall-${i + 1}', 'store-track-light', a, 900, z: top - 260, own: 'virtual');
  }
  // Hung below the joists, on drop rods, where it crosses them.
  put('track-rack', 'store-track-light', 1000, 1500, rot: 90, z: top - 300 - 260, own: 'virtual');
  put('truss-ring', 'store-truss-ring', caseAt.a, caseAt.b, z: top - 1000, own: 'virtual');
  for (final (a, b) in [(6000.0, 2800.0), (6000.0, 5200.0), (8200.0, 2800.0), (8200.0, 5200.0)]) {
    put('pendant-${a ~/ 1000}-${b ~/ 1000}', 'store-pendant', a, b, z: top - 1100, own: 'virtual');
  }
  return r;
}

/// Viewpoints for pictures of the store: name, eye, yaw, pitch.
List<(String, P3, double, double)> storeViews(Room r) => [
      ('1-corner', (4300.0, 5200.0, eyeHeight), 228.0, 8.0),
      ('2-guitar-wall', (2600.0, 3600.0, eyeHeight), 262.0, 6.0),
      ('3-case', (2500.0, 3300.0, eyeHeight), 270.0, 28.0),
      ('4-rack', (1500.0, 1600.0, eyeHeight), 180.0, 18.0),
      ('5-rack-close', (950.0, 1500.0, 1300.0), 180.0, 10.0),
      ('6-guitar-close', (1400.0, 900.0, eyeHeight), 268.0, 10.0),
    ];

// ---- standing and walking in a closed room (first person) ----

/// How far from walls and things a standing person keeps, mm.
const standClearance = 280.0;

/// The focal length (px) for a first-person view on a [w] x [h] screen:
/// about 75 degrees across, but never under 50 degrees top to bottom
/// (a phone held upright still sees the floor and the shelves).
double firstPersonFocal(double w, double h) => math.min(w / 2 / math.tan(37.5 * math.pi / 180), h / 2 / math.tan(25 * math.pi / 180));

/// True when a person can stand at ([a], [b]): inside the walls and clear
/// of everything standing on the floor that they would bump into.
bool standable(Room r, double a, double b, {double clearance = standClearance}) {
  if (a < clearance || b < clearance || a > r.left - clearance || b > r.right - clearance) return false;
  for (final o in r.objects) {
    if (o.on != null || r.baseOf(o) > 1900 || o.kind == 'rug') continue;
    // In the object's own frame: across its front and front to back.
    final (fa, fb) = o.front;
    final (xa, xb) = o.across;
    final da = a - o.a, db = b - o.b;
    final x = da * xa + db * xb, y = da * fa + db * fb;
    if (x.abs() < o.w / 2 + clearance && y.abs() < o.d / 2 + clearance) return false;
  }
  return true;
}

/// Where a walk from [from] toward [to] ends: [to] when the way is clear,
/// else the last clear spot before the first thing in the way (people
/// walk up to a display case, not through it).
(double, double) walkTarget(Room r, (double, double) from, (double, double) to) {
  final (a0, b0) = from;
  final (a1, b1) = to;
  final len = math.sqrt((a1 - a0) * (a1 - a0) + (b1 - b0) * (b1 - b0));
  final steps = math.max(1, (len / 40).ceil());
  var last = from;
  for (var i = 1; i <= steps; i++) {
    final t = i / steps;
    final p = (a0 + (a1 - a0) * t, b0 + (b1 - b0) * t);
    if (!standable(r, p.$1, p.$2)) {
      // Started somewhere tight (a spot in front of a rack): leaving is
      // allowed, so only a step that enters something stops the walk.
      if (i == 1 && !standable(r, a0, b0)) {
        last = p;
        continue;
      }
      break;
    }
    last = p;
  }
  return last;
}

/// The way a person walks from [from] to [to]: the turns of a path around
/// whatever stands in the way (shelves, cases, amps), ending at [to], or
/// at the nearest spot to it a person can stand on when [to] is inside
/// something. Searched on a [cell] mm grid, then pulled straight wherever
/// the way is clear, so an open floor is one straight walk. Empty when
/// there is no way there (walled in), so the walk falls back to
/// [walkTarget].
List<(double, double)> walkPath(Room r, (double, double) from, (double, double) to, {double cell = 100}) {
  bool clear((double, double) p, (double, double) q) {
    final len = math.sqrt((q.$1 - p.$1) * (q.$1 - p.$1) + (q.$2 - p.$2) * (q.$2 - p.$2));
    final n = math.max(1, (len / 40).ceil());
    for (var i = 1; i <= n; i++) {
      final t = i / n;
      if (!standable(r, p.$1 + (q.$1 - p.$1) * t, p.$2 + (q.$2 - p.$2) * t)) return false;
    }
    return true;
  }

  final startFree = standable(r, from.$1, from.$2);
  if (startFree && standable(r, to.$1, to.$2) && clear(from, to)) return [to];
  final nx = (r.left / cell).ceil(), ny = (r.right / cell).ceil();
  if (nx <= 0 || ny <= 0 || nx * ny > 400000) return const [];
  final ok = List<bool>.generate(nx * ny, (i) => standable(r, (i % nx + .5) * cell, (i ~/ nx + .5) * cell));
  int idx((double, double) p) => (p.$2 / cell).floor().clamp(0, ny - 1) * nx + (p.$1 / cell).floor().clamp(0, nx - 1);
  (double, double) at(int i) => ((i % nx + .5) * cell, (i ~/ nx + .5) * cell);
  // The goal cell: the free cell nearest the tapped spot.
  var goal = idx(to);
  if (!ok[goal]) {
    var best = -1, bestD = double.infinity;
    for (var i = 0; i < ok.length; i++) {
      if (!ok[i]) continue;
      final (a, b) = at(i);
      final d = (a - to.$1) * (a - to.$1) + (b - to.$2) * (b - to.$2);
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    if (best < 0) return const [];
    goal = best;
  }
  // Starting somewhere tight (up against a rack): start from the nearest
  // free cell next to it.
  var start = idx(from);
  if (!ok[start]) {
    var best = -1, bestD = double.infinity;
    for (var i = 0; i < ok.length; i++) {
      if (!ok[i]) continue;
      final (a, b) = at(i);
      final d = (a - from.$1) * (a - from.$1) + (b - from.$2) * (b - from.$2);
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    if (best < 0) return const [];
    start = best;
  }
  // A* over the 8 neighbours (no corner cutting).
  final g = List<double>.filled(ok.length, double.infinity);
  final came = List<int>.filled(ok.length, -1);
  final done = List<bool>.filled(ok.length, false);
  final (ga, gb) = at(goal);
  double h(int i) {
    final (a, b) = at(i);
    return math.sqrt((a - ga) * (a - ga) + (b - gb) * (b - gb));
  }

  final open = <(double, int)>[(h(start), start)];
  g[start] = 0;
  var found = false;
  while (open.isNotEmpty) {
    var m = 0;
    for (var k = 1; k < open.length; k++) {
      if (open[k].$1 < open[m].$1) m = k;
    }
    final (_, i) = open.removeAt(m);
    if (done[i]) continue;
    done[i] = true;
    if (i == goal) {
      found = true;
      break;
    }
    final x = i % nx, y = i ~/ nx;
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        if (dx == 0 && dy == 0) continue;
        final x2 = x + dx, y2 = y + dy;
        if (x2 < 0 || y2 < 0 || x2 >= nx || y2 >= ny) continue;
        final j = y2 * nx + x2;
        if (!ok[j] || done[j]) continue;
        if (dx != 0 && dy != 0 && (!ok[y * nx + x2] || !ok[y2 * nx + x])) continue;
        final cost = g[i] + (dx != 0 && dy != 0 ? cell * math.sqrt2 : cell);
        if (cost < g[j]) {
          g[j] = cost;
          came[j] = i;
          open.add((cost + h(j), j));
        }
      }
    }
  }
  if (!found) return const [];
  final cells = <(double, double)>[];
  for (var i = goal; i != -1; i = came[i]) {
    cells.add(at(i));
  }
  // From where they stand, through the cells (the start cell only when
  // they stand off the grid's free cells), to the tapped spot itself when
  // it can be stood on, else to the goal cell.
  final mid = cells.reversed.toList()..removeLast();
  if (startFree && mid.isNotEmpty) mid.removeAt(0);
  final end = standable(r, to.$1, to.$2) ? to : at(goal);
  final pts = [from, ...mid, end];
  // Pull it straight: from each turn, go to the farthest point in clear view.
  final out = <(double, double)>[];
  var k = 0;
  while (k < pts.length - 1) {
    var j = pts.length - 1;
    while (j > k + 1 && !clear(pts[k], pts[j])) {
      j--;
    }
    out.add(pts[j]);
    k = j;
  }
  return out;
}

/// Walking up to [o]: where to stand, which way to look and how far down,
/// so the whole of it fills about three quarters of a [w] x [h] screen,
/// standing in front of its front.
({double a, double b, double eye, double yaw, double pitch}) standBefore(Room r, RoomObject o, double w, double h) {
  final f = firstPersonFocal(w, h);
  final base = r.baseOf(o);
  final centre = base + o.h / 2;
  // Distance at which its width and its height fit, with a margin.
  final fit = math.max(o.w / 2 / (w / 2 / f), o.h / 2 / (h / 2 / f)) / .78;
  final dist = math.max(fit, 450.0) + o.d / 2;
  final (fa, fb) = o.front;
  var a = o.a + fa * dist, b = o.b + fb * dist;
  // Not through a wall: come in closer along the same line if needed.
  for (var k = 0; k < 40 && !(a > 150 && b > 150 && a < r.left - 150 && b < r.right - 150); k++) {
    a -= fa * dist / 40;
    b -= fb * dist / 40;
  }
  final eye = centre.clamp(900.0, eyeHeight + 100);
  final yaw = math.atan2(-fb, -fa) * 180 / math.pi;
  final pitch = math.atan2(eye - centre, dist - o.d / 2 + o.d / 2) * 180 / math.pi;
  return (a: a, b: b, eye: eye, yaw: yaw % 360, pitch: pitch);
}

/// The floor point under screen point ([x], [y]) (px from the centre) for
/// a first-person [cam], or null when that ray never reaches the floor.
(double, double)? floorUnder(RoomCamera cam, double x, double y) {
  final d = cam.rayAt(x, y);
  if (d.$3 > -1e-4) return null;
  final t = -cam.eye.$3 / d.$3;
  return (cam.eye.$1 + d.$1 * t, cam.eye.$2 + d.$2 * t);
}
