// Making your own object in the room (Wilson's step 6): snap simple solids
// together, size them, colour them, and save the result as a shape file
// like any other. Pure data here; the app's maker page drives it.
import 'dart:math' as math;

import 'shape.dart';

/// One solid of a thing being made: a [prim] (box, rbox, cylinder, wedge)
/// standing at [at] (its bottom centre, mm: x across, y back, z up), of
/// [size], in a palette [colour] ("ramp.step").
class DraftPart {
  DraftPart(this.prim, this.at, this.size, this.colour);
  String prim;
  V3 at, size;
  String colour;

  DraftPart copy() => DraftPart(prim, at, size, colour);
}

/// Where a new part goes against the picked one.
enum Snap { top, right, left, front, back }

/// The solids a thing is made of while it is being made, with the picked
/// one. Every change keeps parts touching the ones they were snapped to
/// and nothing below the floor.
class ShapeDraft {
  ShapeDraft({List<DraftPart>? parts}) : parts = parts ?? [DraftPart('box', (0, 0, 0), (300, 300, 300), 'grey.6')];
  final List<DraftPart> parts;
  int picked = 0;

  static const prims = ['box', 'rbox', 'cylinder', 'wedge'];
  static const minMm = 5.0, maxMm = 3000.0;

  DraftPart get part => parts[picked];

  /// Adds a [prim] against the picked part on its [side], the same size
  /// across that side, and picks it.
  void add(String prim, Snap side) {
    final p = part;
    final (x, y, z) = p.at;
    final (w, d, h) = p.size;
    final s = switch (side) {
      Snap.top => (w, d, math.max(minMm, h / 2)),
      _ => (math.max(minMm, w / 2), math.max(minMm, d / 2), h),
    };
    final at = switch (side) {
      Snap.top => (x, y, z + h),
      Snap.right => (x + w / 2 + s.$1 / 2, y, z),
      Snap.left => (x - w / 2 - s.$1 / 2, y, z),
      Snap.back => (x, y + d / 2 + s.$2 / 2, z),
      Snap.front => (x, y - d / 2 - s.$2 / 2, z),
    };
    parts.add(DraftPart(prim, at, s, p.colour));
    picked = parts.length - 1;
  }

  /// Takes the picked part away (never the last one).
  void remove() {
    if (parts.length < 2) return;
    final gone = parts.removeAt(picked);
    picked = math.min(picked, parts.length - 1);
    // What stood on it comes down.
    final top = gone.at.$3 + gone.size.$3;
    for (final q in parts) {
      if ((q.at.$3 - top).abs() < .5 && _over(q, gone)) q.at = (q.at.$1, q.at.$2, gone.at.$3);
    }
  }

  /// Grows the picked part by ([dw], [dd], [dh]) mm, clamped. Its bottom and
  /// centre stay; parts standing on it rise or fall with its top, and parts
  /// beside it move out or in with its side.
  void resize(double dw, double dd, double dh) {
    final p = part;
    final (w, d, h) = p.size;
    final n = ((w + dw).clamp(minMm, maxMm), (d + dd).clamp(minMm, maxMm), (h + dh).clamp(minMm, maxMm));
    final (gw, gd, gh) = ((n.$1 - w) / 2, (n.$2 - d) / 2, n.$3 - h);
    final top = p.at.$3 + h;
    for (final q in parts) {
      if (identical(q, p)) continue;
      final (x, y, z) = q.at;
      if ((z - top).abs() < .5 && _over(q, p)) {
        q.at = (x, y, z + gh);
      } else if (_beside(q, p, 0)) {
        q.at = (x + (x > p.at.$1 ? gw : -gw), y, z);
      } else if (_beside(q, p, 1)) {
        q.at = (x, y + (y > p.at.$2 ? gd : -gd), z);
      }
    }
    p.size = n;
  }

  /// Slides the picked part by ([dx], [dy], [dz]) mm, never below the floor.
  void move(double dx, double dy, double dz) {
    final (x, y, z) = part.at;
    part.at = (x + dx, y + dy, math.max(0.0, z + dz));
  }

  /// Whether [q]'s centre is over [p]'s footprint.
  static bool _over(DraftPart q, DraftPart p) => (q.at.$1 - p.at.$1).abs() <= p.size.$1 / 2 + .5 && (q.at.$2 - p.at.$2).abs() <= p.size.$2 / 2 + .5;

  /// Whether [q] touches [p]'s side across [axis] (0 = x, 1 = y).
  static bool _beside(DraftPart q, DraftPart p, int axis) {
    final gap = axis == 0 ? (q.at.$1 - p.at.$1).abs() - (q.size.$1 + p.size.$1) / 2 : (q.at.$2 - p.at.$2).abs() - (q.size.$2 + p.size.$2) / 2;
    final zOverlap = q.at.$3 < p.at.$3 + p.size.$3 && p.at.$3 < q.at.$3 + q.size.$3;
    return gap.abs() < .5 && zOverlap;
  }

  /// The made thing as a shape: centred, standing on the floor, its size
  /// the box around its parts, a surface on its highest flat top that is
  /// big enough to stand things on, tagged `made` and [own].
  ShapeDef toShape({required String id, required String name, String kind = 'box', String own = 'virtual'}) {
    double lo(int i) => parts.map((p) => _axis(p.at, i) - (i == 2 ? 0 : _axis(p.size, i) / 2)).reduce(math.min);
    double hi(int i) => parts.map((p) => _axis(p.at, i) + (i == 2 ? _axis(p.size, i) : _axis(p.size, i) / 2)).reduce(math.max);
    final (x0, y0, z0) = (lo(0), lo(1), lo(2));
    final (x1, y1, z1) = (hi(0), hi(1), hi(2));
    final (cx, cy) = ((x0 + x1) / 2, (y0 + y1) / 2);
    double r(double v) => (v * 10).roundToDouble() / 10;
    final palette = <String, String>{};
    String key(String colour) => palette.entries.where((e) => e.value == colour).firstOrNull?.key ?? (palette['c${palette.length + 1}'] = colour, 'c${palette.length}').$2;
    final out = [
      for (final (i, p) in parts.indexed)
        ShapePart(
          id: 'part-${i + 1}',
          shape: p.prim,
          at: (r(p.at.$1 - cx), r(p.at.$2 - cy), r(p.at.$3 - z0)),
          size: (r(p.size.$1), r(p.size.$2), r(p.size.$3)),
          color: key(p.colour),
          r: p.prim == 'rbox' ? r(math.min(p.size.$1, p.size.$2) / 8) : 0,
        ),
    ];
    // The widest top among the highest flat-topped parts.
    final flat = [for (final p in out) if (p.shape != 'wedge' && p.size.$1 >= 100 && p.size.$2 >= 100) p]
      ..sort((a, b) => (b.at.$3 + b.size.$3).compareTo(a.at.$3 + a.size.$3) != 0 ? (b.at.$3 + b.size.$3).compareTo(a.at.$3 + a.size.$3) : (b.size.$1 * b.size.$2).compareTo(a.size.$1 * a.size.$2));
    final top = flat.firstOrNull;
    return ShapeDef(
      id: id,
      name: name,
      kind: kind,
      size: (r(x1 - x0), r(y1 - y0), r(z1 - z0)),
      parts: out,
      palette: palette,
      snaps: [if (top != null) ShapeSnap(id: 'top', kind: 'surface', at: (top.at.$1, top.at.$2, top.at.$3 + top.size.$3), size: (top.size.$1, top.size.$2))],
      tags: ['made', own],
    );
  }

  /// A draft of an existing made shape, to change it.
  static ShapeDraft of(ShapeDef s) => ShapeDraft(parts: [
        for (final p in s.parts) DraftPart(prims.contains(p.shape) ? p.shape : 'box', p.at, p.size, s.palette[p.color] ?? (p.color.contains('.') ? p.color : 'grey.6')),
      ]);

  static double _axis(V3 v, int i) => i == 0 ? v.$1 : (i == 1 ? v.$2 : v.$3);
}

/// An id for a made thing called [name] that no shape in [taken] uses.
String madeShapeId(String name, Set<String> taken) {
  var base = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  if (base.isEmpty) base = 'thing';
  base = 'made-${base.length > 50 ? base.substring(0, 50) : base}';
  var id = base;
  for (var n = 2; taken.contains(id); n++) {
    id = '$base-$n';
  }
  return id;
}
