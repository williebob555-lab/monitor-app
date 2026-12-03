import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'pixels.dart';

typedef SolidFace = ({
  Face geometry,
  Color colour,
  FacePixels? artwork,
  bool hairline,
  bool grain,
  (Color, Color)? glass,
});

/// Draws the visible surfaces on the scene's art grid. Depth is checked
/// at each pixel so a long part cannot cover a closer small part just
/// because its centre is closer to the camera.
void paintSolidArt(
  Canvas canvas,
  Size viewport,
  RoomCamera camera,
  Iterable<SolidFace> faces,
) {
  final projected = [
    for (final face in faces) ?_ProjectedFace.make(face, camera),
  ];
  if (projected.isEmpty) return;
  final frame = Rect.fromCenter(
    center: Offset.zero,
    width: viewport.width,
    height: viewport.height,
  );
  final rect = projected
      .map((p) => p.bounds)
      .reduce((a, b) => a.expandToInclude(b))
      .inflate(1)
      .intersect(frame);
  if (rect.isEmpty) return;
  final left = rect.left.floor(), top = rect.top.floor();
  final width = rect.right.ceil() - left, height = rect.bottom.ceil() - top;
  final words = Uint32List(width * height);
  final depths = Float64List(words.length)
    ..fillRange(0, words.length, double.infinity);
  final right = left + width, bottom = top + height;

  for (final face in projected) {
    final y0 = math.max(top, face.bounds.top.floor());
    final y1 = math.min(bottom, face.bounds.bottom.ceil());
    for (var y = y0; y < y1; y++) {
      final row = (y - top) * width;
      final crossings = face.crossings(y + .5);
      for (var i = 0; i + 1 < crossings.length; i += 2) {
        final start = crossings[i], end = crossings[i + 1];
        final x0 = math.max(left, (start - .5).ceil());
        final x1 = math.min(right, (end - .5).ceil());
        if (x1 > x0) {
          for (var x = x0; x < x1; x++) {
            face.sample(x, y, row + x - left, words, depths);
          }
        } else if (face.face.hairline) {
          final x = ((start + end) / 2).floor();
          if (x >= left && x < right) {
            face.sample(x, y, row + x - left, words, depths);
          }
        }
      }
    }
  }

  final runs = <int, Path>{};
  for (var y = 0; y < height; y++) {
    final row = y * width;
    var at = 0;
    while (at < width) {
      final x0 = at;
      final colour = _inkAt(words, width, height, row, at++, y);
      while (at < width && _inkAt(words, width, height, row, at, y) == colour) {
        at++;
      }
      if (colour != 0) {
        (runs[colour] ??= Path()).addRect(
          Rect.fromLTWH(
            (left + x0).toDouble(),
            (top + y).toDouble(),
            (at - x0).toDouble(),
            1,
          ),
        );
      }
    }
  }
  for (final MapEntry(key: ink, value: path) in runs.entries) {
    canvas.drawPath(path, fill(Color(ink)));
  }
}

int _inkAt(Uint32List words, int width, int height, int row, int x, int y) {
  final i = row + x;
  if (words[i] != 0) return words[i];
  if ((x > 0 && words[i - 1] != 0) ||
      (x + 1 < width && words[i + 1] != 0) ||
      (y > 0 && words[i - width] != 0) ||
      (y + 1 < height && words[i + width] != 0)) {
    return 0xff17131f;
  }
  return 0;
}

class _ProjectedFace {
  _ProjectedFace(
    this.face,
    this.bounds,
    this.points,
    this.origin,
    this.u,
    this.v,
    this.det,
    this.textureBlend,
  );
  final SolidFace face;
  final Rect bounds;
  final List<Offset> points;
  final P3 origin, u, v;
  final double det;
  final double textureBlend;

  static _ProjectedFace? make(SolidFace face, RoomCamera camera) {
    final f = face.geometry;
    final origin = camera.project(f.origin);
    final u = _sub(camera.project(_sum(f.origin, f.right)), origin);
    final v = _sub(camera.project(_sum(f.origin, f.down)), origin);
    final det = u.$1 * v.$2 - u.$2 * v.$1;
    if (det.abs() < 1e-7) return null;
    final points = [
      for (final p in f.corners)
        if (camera.project(p) case (final x, final y, _)) Offset(x, y),
    ];
    final bounds = Rect.fromLTRB(
      points.map((p) => p.dx).reduce(math.min),
      points.map((p) => p.dy).reduce(math.min),
      points.map((p) => p.dx).reduce(math.max),
      points.map((p) => p.dy).reduce(math.max),
    );
    final art = face.artwork;
    // Minification increases continuously as each screen pixel covers
    // more of the painted surface. Magnification keeps the source texel.
    final textureBlend = art == null
        ? 0.0
        : (math.max(
                        math.sqrt(v.$1 * v.$1 + v.$2 * v.$2) * art.width,
                        math.sqrt(u.$1 * u.$1 + u.$2 * u.$2) * art.height,
                      ) /
                      det.abs() -
                  1)
              .clamp(0.0, 1.0);
    return _ProjectedFace(
      face,
      bounds,
      points,
      origin,
      u,
      v,
      det,
      textureBlend,
    );
  }

  List<double> crossings(double y) {
    final hits = <double>[];
    for (var i = 0; i < points.length; i++) {
      final a = points[i], b = points[(i + 1) % points.length];
      if ((a.dy > y) == (b.dy > y)) continue;
      hits.add(a.dx + (b.dx - a.dx) * (y - a.dy) / (b.dy - a.dy));
    }
    return hits..sort();
  }

  void sample(int x, int y, int at, Uint32List words, Float64List depths, [Int32List? ids, int id = 0]) {
    final dx = x + .5 - origin.$1, dy = y + .5 - origin.$2;
    final s = (dx * v.$2 - dy * v.$1) / det;
    final t = (u.$1 * dy - u.$2 * dx) / det;
    final depth = origin.$3 + s * u.$3 + t * v.$3;
    if (depth >= depths[at]) return;
    final base = face.colour.toARGB32(), art = face.artwork;
    if (face.glass case (final panel, final light)) {
      words[at] = _glass(s, t, base, panel, light);
    } else {
      words[at] = art == null
          ? (face.grain ? _wood(s, t, base) : base)
          : _texture(art, s, t, base);
    }
    depths[at] = depth;
    if (ids != null) ids[at] = id;
  }

  int _glass(double s, double t, int base, Color panel, Color light) {
    final w = face.geometry.width, h = face.geometry.height;
    final margin = math.max(3.0, math.min(w, h) * .05);
    final x = s * w, y = t * h;
    if ((x - w / 2).abs() <= margin && y > .4 * margin && y < 1.2 * margin) {
      return light.toARGB32();
    }
    if (x > margin &&
        x < w - margin &&
        y > 1.6 * margin &&
        y < h - 1.6 * margin) {
      return panel.toARGB32();
    }
    return base;
  }

  int _texture(FacePixels art, double s, double t, int base) {
    final centre = art.sample(s, t, base);
    if (textureBlend == 0) return centre;
    final ds = .28 * v.$2 / det, dt = -.28 * u.$2 / det;
    final es = -.28 * v.$1 / det, et = .28 * u.$1 / det;
    final left = art.sample(s - ds - es, t - dt - et, base);
    final right = art.sample(s + ds + es, t + dt + et, base);
    final upper = art.sample(s + ds - es, t + dt - et, base);
    final lower = art.sample(s - ds + es, t - dt + et, base);
    int channel(int shift) {
      final target =
          (((left >> shift) & 255) +
              ((right >> shift) & 255) +
              ((upper >> shift) & 255) +
              ((lower >> shift) & 255)) /
          4;
      final source = (centre >> shift) & 255;
      return (source + (target - source) * textureBlend).round();
    }

    return 0xff000000 | (channel(16) << 16) | (channel(8) << 8) | channel(0);
  }

  int _wood(double s, double t, int base) {
    final a = s * face.geometry.width, b = t * face.geometry.height;
    final lane = ((a + math.sin(b / 24) * 1.6) / 3).floor();
    final tone = (lane * 19 + (b / 31).floor() * 7) % 13;
    final n = tone < 3 ? -13 : (tone > 10 ? 10 : 0);
    int ch(int shift) => (((base >> shift) & 255) + n).clamp(0, 255);
    return 0xff000000 | (ch(16) << 16) | (ch(8) << 8) | ch(0);
  }
}

P3 _sum(P3 a, P3 b) => (a.$1 + b.$1, a.$2 + b.$2, a.$3 + b.$3);
P3 _sub(P3 a, P3 b) => (a.$1 - b.$1, a.$2 - b.$2, a.$3 - b.$3);


// ---- the whole room on one depth buffer ----

/// One surface of the room for [paintScene]: how it looks ([look]), whose
/// it is ([owner]: an object's index, or -1 for walls and floor, which get
/// no outline), and, for surfaces whose detail is drawn with the canvas
/// (rack panels, screens, posters, wallpaper), [draw], called in the face's
/// own millimetres and clipped to exactly the pixels where this surface is
/// the nearest thing.
class SceneSurface {
  SceneSurface(this.look, this.owner, {this.draw});
  final SolidFace look;
  final int owner;
  final void Function(Canvas canvas)? draw;
}

/// What was drawn where, for picking with the same geometry the eye sees:
/// the owner of the nearest surface under each art pixel.
class SceneHits {
  SceneHits(this.left, this.top, this.width, this.height, this.owners, [this.scale = 1]);
  final int left, top, width, height;
  final Int32List owners;

  /// Grid pixels per logical px.
  final double scale;

  /// The owner at [x], [y] (logical px from the centre): -1 for the walls
  /// and floor, -2 for nothing at all.
  int at(double x, double y) {
    final i = (x * scale).floor() - left, j = (y * scale).floor() - top;
    if (i < 0 || j < 0 || i >= width || j >= height) return -2;
    return owners[j * width + i];
  }

  /// The owner at [x], [y], or the nearest object within a few pixels
  /// (fingers are wider than strings): [reach] over empty background,
  /// half that over a wall or the floor, so a tap on open floor is still
  /// the floor.
  int near(double x, double y, {int reach = 6}) {
    final hit = at(x, y);
    if (hit >= 0) return hit;
    final r0 = hit == -1 ? reach ~/ 2 : reach;
    for (var r = 1; r <= r0; r++) {
      for (var d = -r; d <= r; d++) {
        for (final (dx, dy) in [(d, -r), (d, r), (-r, d), (r, d)]) {
          final o = at(x + dx / scale, y + dy / scale);
          if (o >= 0) return o;
        }
      }
    }
    return hit;
  }
}

/// Draws every surface of the room on one art grid with one depth buffer,
/// so a desk, a rack, a bass and the wall behind them hide each other per
/// pixel, whatever order they come in. Then the canvas detail of each
/// surface that has some, clipped to where that surface won; then a one
/// pixel outline where an object meets something farther away, in
/// [edge]'s colour for that owner (null: no outline).
SceneHits paintScene(
  Canvas canvas,
  Size viewport,
  RoomCamera camera,
  List<SceneSurface> surfaces, {
  double scale = 1,
  required int? Function(int owner) edge,
  void Function(Canvas canvas, Path Function(bool Function(SceneSurface s) which) region)? between,
}) {
  // The grid is [scale] pixels to a logical px: the art's own pixels, so
  // nothing is computed finer than it is shown.
  camera = camera.withZoom(camera.zoom * scale);
  viewport = viewport * scale;
  final left = (-viewport.width / 2).floor(), top = (-viewport.height / 2).floor();
  final width = viewport.width.ceil() + 1, height = viewport.height.ceil() + 1;
  final right = left + width, bottom = top + height;
  final words = Uint32List(width * height);
  final depths = Float64List(words.length)..fillRange(0, words.length, double.infinity);
  final ids = Int32List(words.length)..fillRange(0, words.length, -1);

  for (final (index, surface) in surfaces.indexed) {
    final face = _ProjectedFace.make(surface.look, camera);
    if (face == null) continue;
    if (face.bounds.right < left || face.bounds.left > right || face.bounds.bottom < top || face.bounds.top > bottom) continue;
    final y0 = math.max(top, face.bounds.top.floor());
    final y1 = math.min(bottom, face.bounds.bottom.ceil());
    for (var y = y0; y < y1; y++) {
      final row = (y - top) * width;
      final crossings = face.crossings(y + .5);
      for (var i = 0; i + 1 < crossings.length; i += 2) {
        final start = crossings[i], end = crossings[i + 1];
        final x0 = math.max(left, (start - .5).ceil());
        final x1 = math.min(right, (end - .5).ceil());
        if (x1 > x0) {
          for (var x = x0; x < x1; x++) {
            face.sample(x, y, row + x - left, words, depths, ids, index);
          }
        } else if (surface.look.hairline) {
          final x = ((start + end) / 2).floor();
          if (x >= left && x < right) face.sample(x, y, row + x - left, words, depths, ids, index);
        }
      }
    }
  }

  // Owners per pixel, and the outline where an object meets something
  // farther away (or nothing).
  final owners = Int32List(words.length)..fillRange(0, words.length, -2);
  for (var i = 0; i < ids.length; i++) {
    if (ids[i] >= 0) owners[i] = surfaces[ids[i]].owner;
  }
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final i = y * width + x, o = owners[i];
      if (o < 0) continue;
      final ink = edge(o);
      if (ink == null) continue;
      bool farther(int j) => owners[j] != o && (ids[j] < 0 || depths[j] > depths[i]);
      if ((x > 0 && farther(i - 1)) || (x + 1 < width && farther(i + 1)) || (y > 0 && farther(i - width)) || (y + 1 < height && farther(i + width))) {
        words[i] = ink;
        ids[i] = -2 - ids[i]; // still this surface's, but drawn as outline
      }
    }
  }

  Path runsWhere(bool Function(int i) take) {
    final path = Path();
    for (var y = 0; y < height; y++) {
      final row = y * width;
      var x = 0;
      while (x < width) {
        if (!take(row + x)) {
          x++;
          continue;
        }
        final x0 = x;
        while (x < width && take(row + x)) {
          x++;
        }
        path.addRect(Rect.fromLTWH((left + x0).toDouble(), (top + y).toDouble(), (x - x0).toDouble(), 1));
      }
    }
    return path;
  }

  canvas.save();
  canvas.scale(1 / scale);
  // Flat colours, one path per colour.
  final runs = <int, Path>{};
  for (var y = 0; y < height; y++) {
    final row = y * width;
    var at = 0;
    while (at < width) {
      final x0 = at;
      final colour = words[row + at++];
      while (at < width && words[row + at] == colour) {
        at++;
      }
      if (colour != 0) {
        (runs[colour] ??= Path()).addRect(Rect.fromLTWH((left + x0).toDouble(), (top + y).toDouble(), (at - x0).toDouble(), 1));
      }
    }
  }
  for (final MapEntry(key: ink, value: path) in runs.entries) {
    canvas.drawPath(path, fill(Color(ink)));
  }

  // Detail drawn with the canvas, only where its surface is in front: one
  // pass over the grid collects every such surface's runs.
  final regions = <int, Path>{};
  for (var y = 0; y < height; y++) {
    final row = y * width;
    var x = 0;
    while (x < width) {
      final id = ids[row + x];
      final x0 = x++;
      while (x < width && ids[row + x] == id) {
        x++;
      }
      if (id >= 0 && surfaces[id].draw != null) {
        (regions[id] ??= Path()).addRect(Rect.fromLTWH((left + x0).toDouble(), (top + y).toDouble(), (x - x0).toDouble(), 1));
      }
    }
  }
  for (final index in regions.keys.toList()..sort()) {
    canvas.save();
    canvas.clipPath(regions[index]!, doAntiAlias: false);
    canvas.scale(scale);
    surfaces[index].draw!(canvas);
    canvas.restore();
  }
  canvas.scale(scale);
  between?.call(canvas, (which) {
    final hit = [for (final s in surfaces) which(s)];
    return runsWhere((i) => ids[i] >= 0 && hit[ids[i]]).transform(Matrix4.diagonal3Values(1 / scale, 1 / scale, 1).storage);
  });
  canvas.scale(1 / scale);
  // Outlines last, over any detail.
  final inks = <int, Path>{};
  for (var y = 0; y < height; y++) {
    final row = y * width;
    for (var x = 0; x < width; x++) {
      final i = row + x;
      if (ids[i] > -2) continue;
      (inks[words[i]] ??= Path()).addRect(Rect.fromLTWH((left + x).toDouble(), (top + y).toDouble(), 1, 1));
    }
  }
  for (final MapEntry(key: ink, value: path) in inks.entries) {
    canvas.drawPath(path, fill(Color(ink)));
  }
  canvas.restore();
  return SceneHits(left, top, width, height, owners, scale);
}
