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

  /// In perspective: the face's plane in camera space (origin, right,
  /// down) and the camera's focal length, for solving each pixel's ray.
  P3? _o, _r, _d, _n;
  double _focal = 1;

  /// Perforated sheet: the artwork's see-through texels are holes, so the
  /// depth pass looks through them at whatever is behind. Holes are cut
  /// only while a screen pixel covers at most [_holeFootprint] texels;
  /// farther away the sheet is drawn solid in its own colour, so small
  /// holes never shimmer as the camera moves.
  bool cutout = false;
  static const _holeFootprint = 1.6;

  static _ProjectedFace? make(SolidFace face, RoomCamera camera) {
    final f = face.geometry;
    if (camera.perspective) return _makePerspective(face, camera);
    final origin = camera.project(f.origin);
    final u = _sub(camera.project(_sum(f.origin, f.right)), origin);
    final v = _sub(camera.project(_sum(f.origin, f.down)), origin);
    final det = u.$1 * v.$2 - u.$2 * v.$1;
    if (det.abs() < 1e-7) return null;
    final points = [
      for (final p in f.corners)
        if (camera.project(p) case (final x, final y, _)) Offset(x, y),
    ];
    return _finish(face, points, origin, u, v, det);
  }

  static _ProjectedFace? _finish(SolidFace face, List<Offset> points, P3 origin, P3 u, P3 v, double det) {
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

  /// A face seen by the first-person camera: cut at the near plane, its
  /// outline projected, and each pixel later solved by casting the eye's
  /// ray onto the face's plane (perspective-correct texture and depth).
  static _ProjectedFace? _makePerspective(SolidFace face, RoomCamera camera) {
    final f = face.geometry;
    final clipped = camera.clipNear(f.corners);
    if (clipped.length < 3) return null;
    final points = [for (final c in clipped) if (camera.screen(c) case (final x, final y, _)) Offset(x, y)];
    final o = camera.view(f.origin);
    final r = _sub(camera.view(_sum(f.origin, f.right)), o);
    final d = _sub(camera.view(_sum(f.origin, f.down)), o);
    // The plane seen edge-on draws nothing.
    final n = _cross(r, d);
    if ((n.$1 * o.$1 + n.$2 * o.$2 + n.$3 * o.$3).abs() < 1e-6 * _len(n) * _len(o)) return null;
    // Screen-space edges near the face's nearest visible point, for texture
    // filtering only.
    final at = clipped.reduce((a, b) => a.$3 < b.$3 ? a : b);
    final sa = camera.screen(at);
    final fu = (at.$1 + r.$1 / f.width, at.$2 + r.$2 / f.width, at.$3 + r.$3 / f.width);
    final fd = (at.$1 + d.$1 / f.height, at.$2 + d.$2 / f.height, at.$3 + d.$3 / f.height);
    final su = camera.screen(fu), sd = camera.screen(fd);
    final u = ((su.$1 - sa.$1) * f.width, (su.$2 - sa.$2) * f.width, 0.0);
    final v = ((sd.$1 - sa.$1) * f.height, (sd.$2 - sa.$2) * f.height, 0.0);
    var det = u.$1 * v.$2 - u.$2 * v.$1;
    if (det.abs() < 1e-7) det = 1e-7;
    final out = _finish(face, points, camera.screen(o), u, v, det);
    if (out == null) return null;
    final nl = _len(n);
    out
      .._o = o
      .._r = r
      .._d = d
      .._n = (n.$1 / nl, n.$2 / nl, n.$3 / nl)
      .._focal = camera.zoom;
    return out;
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
    final double s, t, depth;
    if (_o case final o?) {
      // The eye's ray through this pixel, (x/f, -y/f, 1), meets the plane
      // o + s r + t d at depth k: solve the 3x3 by Cramer's rule.
      final r = _r!, d = _d!;
      final rx = (x + .5) / _focal, ry = -(y + .5) / _focal;
      // s r + t d - k ray = -o
      final det3 = _det(r, d, (-rx, -ry, -1.0));
      if (det3.abs() < 1e-12) return;
      final m = (-o.$1, -o.$2, -o.$3);
      s = _det(m, d, (-rx, -ry, -1.0)) / det3;
      t = _det(r, m, (-rx, -ry, -1.0)) / det3;
      depth = _det(r, d, m) / det3;
      if (depth < RoomCamera.near) return;
      if (face.artwork case final art? when cutout) {
        final n = _n!;
        final cos = (n.$1 * rx + n.$2 * ry + n.$3).abs() / math.sqrt(rx * rx + ry * ry + 1);
        final foot = depth / _focal / math.max(cos, .08);
        final texel = face.geometry.width / art.width;
        if (foot / texel <= _holeFootprint && art.holeAt(s, t)) return;
      }
      if (face.artwork case final TiledPixels tiled) {
        // How much of the face this pixel covers: depth / focal mm across,
        // stretched by how obliquely the ray meets the face.
        final n = _n!;
        final cos = (n.$1 * rx + n.$2 * ry + n.$3).abs() / math.sqrt(rx * rx + ry * ry + 1);
        final foot = depth / _focal / math.max(cos, .08);
        if (depth >= depths[at]) return;
        words[at] = tiled.sampleCovering(s, t, foot / tiled.mm);
        depths[at] = depth;
        if (ids != null) ids[at] = id;
        return;
      }
    } else {
      final dx = x + .5 - origin.$1, dy = y + .5 - origin.$2;
      s = (dx * v.$2 - dy * v.$1) / det;
      t = (u.$1 * dy - u.$2 * dx) / det;
      depth = origin.$3 + s * u.$3 + t * v.$3;
      if (face.artwork case final art? when cutout) {
        final g = face.geometry;
        final foot = math.sqrt(g.width * g.height / det.abs());
        if (foot / (g.width / art.width) <= _holeFootprint && art.holeAt(s, t)) return;
      }
    }
    if (depth >= depths[at]) return;
    final base = face.colour.toARGB32(), art = face.artwork;
    if (art is TiledPixels) {
      // Orthographic: every pixel covers the same area of the face.
      final g = face.geometry;
      words[at] = art.sampleCovering(s, t, math.sqrt(g.width * g.height / det.abs()) / art.mm);
      depths[at] = depth;
      if (ids != null) ids[at] = id;
      return;
    }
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

  /// Clear glass over pixel [at] when it is in front of what is there: a
  /// light tint, and a soft diagonal highlight band fixed on the pane.
  void tint(int x, int y, int at, Uint32List words, Float64List depths) {
    final (s, t, depth) = _solve(x, y);
    if (depth.isNaN || depth >= depths[at] || words[at] == 0) return;
    final g = face.geometry;
    // One soft reflection band about every 1.2 m along the pane.
    final band = ((s * g.width + t * g.height * .6) / 150) % 8;
    final f = band < .9 ? .17 : .07;
    final tint = face.colour.toARGB32();
    final under = words[at];
    int ch(int shift) => ((((under >> shift) & 255) * (1 - f)) + (((tint >> shift) & 255) * f)).round();
    words[at] = 0xff000000 | (ch(16) << 16) | (ch(8) << 8) | ch(0);
  }

  /// Face coordinates and depth under pixel ([x], [y]); depth NaN when the
  /// eye's ray misses the face's plane in front of it.
  (double, double, double) _solve(int x, int y) {
    if (_o case final o?) {
      final r = _r!, d = _d!;
      final rx = (x + .5) / _focal, ry = -(y + .5) / _focal;
      final det3 = _det(r, d, (-rx, -ry, -1.0));
      if (det3.abs() < 1e-12) return (0, 0, double.nan);
      final m = (-o.$1, -o.$2, -o.$3);
      final depth = _det(r, d, m) / det3;
      if (depth < RoomCamera.near) return (0, 0, double.nan);
      return (_det(m, d, (-rx, -ry, -1.0)) / det3, _det(r, m, (-rx, -ry, -1.0)) / det3, depth);
    }
    final dx = x + .5 - origin.$1, dy = y + .5 - origin.$2;
    final s = (dx * v.$2 - dy * v.$1) / det;
    final t = (u.$1 * dy - u.$2 * dx) / det;
    return (s, t, origin.$3 + s * u.$3 + t * v.$3);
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
P3 _cross(P3 a, P3 b) => (a.$2 * b.$3 - a.$3 * b.$2, a.$3 * b.$1 - a.$1 * b.$3, a.$1 * b.$2 - a.$2 * b.$1);
double _len(P3 a) => math.sqrt(a.$1 * a.$1 + a.$2 * a.$2 + a.$3 * a.$3);

/// The determinant of the matrix with columns [a], [b], [c].
double _det(P3 a, P3 b, P3 c) =>
    a.$1 * (b.$2 * c.$3 - b.$3 * c.$2) - b.$1 * (a.$2 * c.$3 - a.$3 * c.$2) + c.$1 * (a.$2 * b.$3 - a.$3 * b.$2);


// ---- the whole room on one depth buffer ----

/// One surface of the room for [paintScene]: how it looks ([look]), whose
/// it is ([owner]: an object's index, or -1 for walls and floor, which get
/// no outline), and, for surfaces whose detail is drawn with the canvas
/// (rack panels, screens, posters, wallpaper), [draw], called in the face's
/// own millimetres and clipped to exactly the pixels where this surface is
/// the nearest thing.
class SceneSurface {
  SceneSurface(this.look, this.owner, {this.draw, this.clear = false, this.glow = false, this.shine = 0, this.cutout = false});

  /// Its artwork's see-through texels are holes ([_ProjectedFace.cutout]).
  final bool cutout;

  /// How sharply it catches a light ([shineOf]): 0 matte; metal and glass
  /// get a banded glint where a lamp's reflection meets the eye.
  final double shine;

  /// Gives off its own light (a bulb, an LED strip): never shaded.
  final bool glow;
  final SolidFace look;
  final int owner;

  /// Clear glass: drawn after everything solid, tinting what is behind it
  /// without hiding it (a display case's panes).
  final bool clear;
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

  /// The owner at [x], [y]; over empty background, the nearest object
  /// within [reach] pixels (fingers are wider than strings). A tap on a
  /// wall or the floor is the wall or the floor.
  int near(double x, double y, {int reach = 6}) {
    final hit = at(x, y);
    if (hit != -2) return hit;
    for (var r = 1; r <= reach; r++) {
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

const _bayer = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];

/// Lights every pixel of the depth pass: its point in the room is rebuilt
/// from its depth, its normal is its surface's, and the light reaching it
/// from each lamp (Lambert, a spot's cone, falloff with distance) is added
/// to the ambient. The total is cut into [SceneLighting.steps] bands,
/// dithered with a 4 x 4 pattern laid on the surface in 25 mm cells, so a
/// light pool on the floor keeps its pixels as the camera walks.
void _light(SceneLighting l, RoomCamera cam, List<SceneSurface> surfaces, Uint32List words, Float64List depths, Int32List ids, int left, int top, int width, int height) {
  final (fa, fb) = cam.forward;
  final ph = cam.pitch * math.pi / 180;
  final sn = math.sin(ph), cs = math.cos(ph);
  final right = (fb, -fa, 0.0), up = (fa * sn, fb * sn, cs), fwd = (fa * cs, fb * cs, -sn);
  final o = cam.target;
  final normals = <int, P3>{};
  final axes = <int, (P3, P3, P3)>{};
  for (var j = 0; j < height; j++) {
    for (var i = 0; i < width; i++) {
      final k = j * width + i, id = ids[k];
      if (id < 0) continue;
      final surface = surfaces[id];
      if (surface.glow) continue;
      final depth = depths[k];
      final x = left + i + .5, y = top + j + .5;
      final double cx, cy;
      if (cam.perspective) {
        cx = x / cam.zoom * depth;
        cy = -y / cam.zoom * depth;
      } else {
        cx = x / cam.zoom;
        cy = -y / cam.zoom;
      }
      final p = (o.$1 + right.$1 * cx + up.$1 * cy + fwd.$1 * depth, o.$2 + right.$2 * cx + up.$2 * cy + fwd.$2 * depth, o.$3 + right.$3 * cx + up.$3 * cy + fwd.$3 * depth);
      final g = surface.look.geometry;
      final n = normals[id] ??= g.normal;
      final amb = l.ambient * (l.ambientAt?.call(p, n) ?? 1);
      var r = 0.0, gg = 0.0, b = 0.0;
      // The glint: a lamp's mirror image on metal or glass, where the
      // half-way vector between the light and the eye meets the normal.
      var sr = 0.0, sg = 0.0, sb = 0.0;
      final shine = surface.shine;
      final P3 eye;
      if (cam.perspective) {
        final ex = o.$1 - p.$1, ey = o.$2 - p.$2, ez = o.$3 - p.$3;
        final el = math.sqrt(ex * ex + ey * ey + ez * ez) + 1e-6;
        eye = (ex / el, ey / el, ez / el);
      } else {
        eye = (-fwd.$1, -fwd.$2, -fwd.$3);
      }
      for (final light in l.lights) {
        final dx = light.at.$1 - p.$1, dy = light.at.$2 - p.$2, dz = light.at.$3 - p.$3;
        final d2 = dx * dx + dy * dy + dz * dz;
        if (d2 > light.range * light.range) continue;
        final d = math.sqrt(d2) + 1e-6;
        final lx = dx / d, ly = dy / d, lz = dz / d;
        var lam = n.$1 * lx + n.$2 * ly + n.$3 * lz;
        if (lam <= 0) continue;
        if (light.dir case final dir?) {
          final c = -(lx * dir.$1 + ly * dir.$2 + lz * dir.$3);
          if (c < light.cone) continue;
          lam *= ((c - light.cone) / .08).clamp(0.0, 1.0);
        }
        var e = light.power * lam / (1 + d2 / 1e6);
        if (l.visibility case final vis?) e *= vis(p, n, light);
        if (e <= 0) continue;
        if (shine > 0) {
          var hx = lx + eye.$1, hy = ly + eye.$2, hz = lz + eye.$3;
          final hl = math.sqrt(hx * hx + hy * hy + hz * hz) + 1e-6;
          hx /= hl;
          hy /= hl;
          hz /= hl;
          final nh = n.$1 * hx + n.$2 * hy + n.$3 * hz;
          if (nh > 0) {
            final s = math.pow(nh, shine) * e / math.max(lam, .05);
            sr += s * light.tint.$1;
            sg += s * light.tint.$2;
            sb += s * light.tint.$3;
          }
        }
        r += e * light.tint.$1;
        gg += e * light.tint.$2;
        b += e * light.tint.$3;
      }
      final c = words[k];
      if (r == 0 && gg == 0 && b == 0) {
        // Ambient only: one flat level, nothing to dither.
        int ch(int shift) => (((c >> shift) & 255) * amb).round().clamp(0, 255);
        words[k] = 0xff000000 | (ch(16) << 16) | (ch(8) << 8) | ch(0);
        continue;
      }
      // The dither cell on the surface itself, one to two art pixels
      // across: a power of two in mm, so it stays put on the surface while
      // the camera moves and only halves or doubles at fixed distances.
      final foot = cam.perspective ? depth / cam.zoom : 1 / cam.zoom;
      var cell = 1.0;
      while (cell < foot) {
        cell *= 2;
      }
      final (go, gr, gd) = axes[id] ??= (g.origin, _unit(g.right), _unit(g.down));
      final rel = (p.$1 - go.$1, p.$2 - go.$2, p.$3 - go.$3);
      final u = ((rel.$1 * gr.$1 + rel.$2 * gr.$2 + rel.$3 * gr.$3) / cell).floor();
      final v = ((rel.$1 * gd.$1 + rel.$2 * gd.$2 + rel.$3 * gd.$3) / cell).floor();
      final th = (_bayer[(v & 3) * 4 + (u & 3)] + .5) / 16;
      // Lamp light comes in bands over the ambient level, so a pool of
      // light has a few crisp rings with dithered edges, and the unlit
      // room stays flat.
      double band(double x) {
        final f = x * l.steps;
        final lo = f.floor();
        // Dither only across the middle of each step, so an evenly lit
        // face is one solid level, not a checkerboard.
        final t = ((f - lo - .3) / .4).clamp(0.0, 1.0);
        return (t > th ? lo + 1 : lo) / l.steps;
      }

      int ch(int shift, double m) => (((c >> shift) & 255) * m).round().clamp(0, 255);
      // One banding for the light's strength, its colour carried by the
      // ratio between channels, so the bands of red, green and blue never
      // step at different places (that fringes in colour). Lit faces top
      // out at 1.3 x their colour, so a lit pedal keeps its paint.
      final lum = (r + gg + b) / 3;
      var q = math.min(band(lum), 1.3 - amb) / lum;
      // A pale paint has little headroom: its lightest texels would clip
      // to white and the light would spray white specks over a cream wall.
      // Stop each pixel just short of white so it keeps its hue.
      final peak = math.max((c >> 16) & 255, math.max((c >> 8) & 255, c & 255)) / 255;
      final most = math.max(r, math.max(gg, b));
      if (peak > 0 && most > 0) q = math.min(q, math.max(0.0, (.96 / peak - amb) / most));
      var out = 0xff000000 | (ch(16, amb + r * q) << 16) | (ch(8, amb + gg * q) << 8) | ch(0, amb + b * q);
      final sl = (sr + sg + sb) / 3;
      if (sl > .12) {
        // Two hard steps toward the light's colour, no dither: a glint is
        // a crisp spot, the pixel-art way.
        final f = sl > .4 ? .7 : .38;
        int mix(int shift, double t) => ((((out >> shift) & 255) * (1 - f)) + 255 * math.min(1.0, t / sl) * f).round().clamp(0, 255);
        out = 0xff000000 | (mix(16, sr) << 16) | (mix(8, sg) << 8) | mix(0, sb);
      }
      words[k] = out;
    }
  }
}

P3 _unit(P3 a) {
  final l = _len(a);
  return l == 0 ? (0, 0, 0) : (a.$1 / l, a.$2 / l, a.$3 / l);
}

/// The pixel-art grade (Wilson 2026-12-06: "bright and vibrant", "a real
/// pixel look"): every drawn pixel is lifted out of near-black, given more
/// colour, its shadows shifted toward violet and its lights toward warm
/// yellow (hue-shifted ramps, the pixel-art way), and stepped into a few
/// bands so flat faces read as colour clusters, not gradients. The upper
/// edge of each surface gets a one-pixel highlight. A per-pixel colour
/// map plus a neighbour test: the same on a GPU as a fragment shader.
bool pixelGrade = true;

const _shadowTint = (0x5a, 0x3c, 0x9a), _lightTint = (0xff, 0xe6, 0xa8);

int _gradeOne(int c) {
  var r = ((c >> 16) & 255) / 255, g = ((c >> 8) & 255) / 255, b = (c & 255) / 255;
  final l = .299 * r + .587 * g + .114 * b;
  // More colour, most for the greyish: a saturated colour is left near as it is.
  final sat = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
  final boost = 1 + .5 * (1 - sat).clamp(0.0, 1.0);
  r = l + (r - l) * boost;
  g = l + (g - l) * boost;
  b = l + (b - l) * boost;
  // Lift the darks: black paint reads as a deep coloured shade, not a hole.
  final lift = math.pow(l.clamp(0.0, 1.0), .72).toDouble();
  final k = l > .001 ? (.13 + .87 * lift) / l : 0.0;
  r = l > .001 ? r * k : .13;
  g = l > .001 ? g * k : .13;
  b = l > .001 ? b * k : .13;
  final l2 = .13 + .87 * lift;
  // Hue shift: shadows toward violet, lights toward warm.
  final shade = ((.5 - l2) * 2).clamp(0.0, 1.0) * .32, sun = ((l2 - .55) * 2.2).clamp(0.0, 1.0) * .22;
  double mix(double v, int s, int t) => v * (1 - shade - sun) + s / 255 * shade + t / 255 * sun;
  r = mix(r, _shadowTint.$1, _lightTint.$1);
  g = mix(g, _shadowTint.$2, _lightTint.$2);
  b = mix(b, _shadowTint.$3, _lightTint.$3);
  // Bands: 12 steps a channel.
  int band(double v) => ((v.clamp(0.0, 1.0) * 11).round() * 255 / 11).round();
  return 0xff000000 | (band(r) << 16) | (band(g) << 8) | band(b);
}

/// [c] after the pixel-art grade (for tests and the GPU port's LUT).
int gradePixel(int c) => _gradeOne(c);

final _gradeCache = <int, int>{};

void _grade(Uint32List words, Int32List ids, List<int> ownerOf, int width, int height) {
  final out = Uint32List.fromList(words);
  for (var i = 0; i < words.length; i++) {
    if (ids[i] < 0) continue;
    final c = words[i];
    var g = _gradeCache[c];
    if (g == null) {
      if (_gradeCache.length > 200000) _gradeCache.clear();
      g = _gradeCache[c] = _gradeOne(c);
    }
    // A bright rim along the top of each object, where something else (or
    // nothing) is above it; not between an object's own faces.
    if (i >= width && (ids[i - width] < 0 || ownerOf[ids[i - width]] != ownerOf[ids[i]]) && ownerOf[ids[i]] >= 0) {
      int up(int shift) => math.min(255, (((g! >> shift) & 255) * 1.28 + 14).round());
      g = 0xff000000 | (up(16) << 16) | (up(8) << 8) | up(0);
    }
    out[i] = g;
  }
  words.setAll(0, out);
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
  SceneLighting? lighting,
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

  final panes = <_ProjectedFace>[];
  for (final (index, surface) in surfaces.indexed) {
    final face = _ProjectedFace.make(surface.look, camera);
    if (surface.cutout) face?.cutout = true;
    if (surface.clear) {
      if (face != null) panes.add(face);
      continue;
    }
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

  if (lighting != null) _light(lighting, camera, surfaces, words, depths, ids, left, top, width, height);
  if (pixelGrade) _grade(words, ids, [for (final s in surfaces) s.owner], width, height);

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

  // Glass last: each pane tints what lies behind it, nearest panes on top
  // of farther ones, and writes no depth so nothing behind it is lost.
  for (final face in panes) {
    final y0 = math.max(top, face.bounds.top.floor());
    final y1 = math.min(bottom, face.bounds.bottom.ceil());
    for (var y = y0; y < y1; y++) {
      final row = (y - top) * width;
      final crossings = face.crossings(y + .5);
      for (var i = 0; i + 1 < crossings.length; i += 2) {
        final x0 = math.max(left, (crossings[i] - .5).ceil());
        final x1 = math.min(right, (crossings[i + 1] - .5).ceil());
        for (var x = x0; x < x1; x++) {
          face.tint(x, y, row + x - left, words, depths);
        }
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
