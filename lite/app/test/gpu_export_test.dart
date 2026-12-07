// Writes the packed music store (store_stress_test.dart) for the GPU spike
// in lite/spikes/gpu_store: every face of every part as triangles in room
// millimetres, with the CPU renderer's per-face palette tone, which object
// it belongs to, and how it is painted (panel artwork, a tiled finish or
// wood grain) through one texture atlas; plus the store's lamps.
// Skipped unless GPU_EXPORT names the output folder (store.bin,
// atlas.bin and store.json are written there).
//
// Per vertex, 20 floats: position (3), normal (3), colour (3), owner (1),
// face point in mm (2), mm per texture repeat (2), atlas rect of the
// finest level in atlas pixels (4), shine (1, [shine]), mode (1: 0 plain,
// 1 artwork clamped,
// 2 tiled finish, 3 wood grain, 4 glass). Glass comes last, after every
// opaque triangle ('glass' in store.json counts its triangles), so the
// spike can draw it over the scene, blended, without writing depth.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'dart:ui' show Color;

import 'package:monitor_core/monitor_core.dart' hide Pattern;
import 'package:monitor_lite/src/room/pixel_profiles.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/shapes.dart';

import 'store_stress_test.dart' show packedStore;

/// Levels kept per atlas image: full, 1/2, 1/4, 1/8 (box filtered).
const atlasLevels = 4;
const atlasWidth = 2048;

/// Images packed in rows; each image's level chain lies side by side.
class _Atlas {
  final rgba = <int, Uint8List>{};
  final rects = <String, (int, int, int, int)>{};
  int _x = 0, _y = 0, _row = 0;
  final _rows = <(int, int, int, int, Uint8List)>[];

  /// Adds [w] x [h] pixels [src] (RGBA) under [key]; [wrap] for tiling
  /// finishes (their filtered levels wrap around).
  (int, int, int, int) add(String key, int w, int h, Uint8List src, {bool wrap = false}) {
    final hit = rects[key];
    if (hit != null) return hit;
    var levels = <(int, int, Uint8List)>[(w, h, src)];
    for (var k = 1; k < atlasLevels; k++) {
      final (pw, ph, p) = levels.last;
      final nw = math.max(1, pw ~/ 2), nh = math.max(1, ph ~/ 2);
      final out = Uint8List(nw * nh * 4);
      for (var y = 0; y < nh; y++) {
        for (var x = 0; x < nw; x++) {
          // Premultiplied average of the 2 x 2 texels under this one.
          var r = 0, g = 0, b = 0, a = 0;
          for (var j = 0; j < 2; j++) {
            for (var i = 0; i < 2; i++) {
              var sx = x * 2 + i, sy = y * 2 + j;
              sx = wrap ? sx % pw : math.min(sx, pw - 1);
              sy = wrap ? sy % ph : math.min(sy, ph - 1);
              final o = (sy * pw + sx) * 4;
              final al = p[o + 3];
              r += p[o] * al;
              g += p[o + 1] * al;
              b += p[o + 2] * al;
              a += al;
            }
          }
          final o = (y * nw + x) * 4;
          if (a > 0) {
            out[o] = r ~/ a;
            out[o + 1] = g ~/ a;
            out[o + 2] = b ~/ a;
          }
          out[o + 3] = a ~/ 4;
        }
      }
      levels.add((nw, nh, out));
    }
    final span = levels.fold(0, (s, l) => s + l.$1);
    if (_x + span > atlasWidth) {
      _x = 0;
      _y += _row;
      _row = 0;
    }
    var x = _x;
    for (final (lw, lh, p) in levels) {
      _rows.add((x, _y, lw, lh, p));
      x += lw;
    }
    final rect = (_x, _y, w, h);
    _x += span;
    _row = math.max(_row, h);
    return rects[key] = rect;
  }

  (int, int, Uint8List) bake() {
    // Always 2048 x 2048: the spike's shader has the size as a constant.
    const height = atlasWidth;
    if (_y + _row > height) throw StateError('atlas full: ${_y + _row} rows');
    final out = Uint8List(atlasWidth * height * 4);
    for (final (x0, y0, w, h, p) in _rows) {
      for (var y = 0; y < h; y++) {
        out.setRange(((y0 + y) * atlasWidth + x0) * 4, ((y0 + y) * atlasWidth + x0 + w) * 4, p, y * w * 4);
      }
    }
    return (atlasWidth, height, out);
  }
}

/// How sharply a part catches light, as the visual thread's shineOf
/// (core room_view.dart on its branch): 0 matte; metal 24; glass, screens
/// and lenses 60, the sharper the glint.
double shine(String color, [String? decor]) {
  if (decor == 'glass' || decor == 'screen' || decor == 'clear') return 60;
  const metal = {'steel', 'chrome', 'nickel', 'metal', 'silver', 'brass', 'gold', 'screw', 'bolt', 'fret', 'frets', 'string', 'strings', 'hardware', 'aluminium', 'aluminum'};
  if (color == 'glass' || color == 'lens') return 60;
  if (metal.contains(color)) return 24;
  return 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final out = Platform.environment['GPU_EXPORT'];

  test('export the packed store for the GPU spike', () async {
    await Textures.loadAll();
    await loadShapes(null, 'gpu');
    final room = packedStore(ShapeLibrary.active);
    final atlas = _Atlas();
    final v = <double>[];
    var faces = 0;
    // Which object a triangle belongs to (0 = the room's shell), for the
    // outline pass.
    var owner = 0;

    (int, int, int, int) pattern(String key, Pattern p) {
      final (w, h, _, at) = p;
      final px = Uint8List(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final c = at(x, y).toARGB32(), o = (y * w + x) * 4;
          px
            ..[o] = (c >> 16) & 255
            ..[o + 1] = (c >> 8) & 255
            ..[o + 2] = c & 255
            ..[o + 3] = 255;
        }
      }
      return atlas.add(key, w, h, px, wrap: true);
    }

    (double, double, double) rgb(int argb) => (((argb >> 16) & 255) / 255, ((argb >> 8) & 255) / 255, (argb & 255) / 255);

    /// Face [f] as triangles: [col] its colour; [paint] how it is painted
    /// (mode, mm per repeat, atlas rect).
    void face(Face f, Color col, {bool glow = false, double gloss = 0, double lift = 0, (int, (double, double), (int, int, int, int))? paint}) {
      var c = f.corners;
      if (lift != 0) {
        final n = f.normal;
        c = [for (final p in c) (p.$1 + n.$1 * lift, p.$2 + n.$2 * lift, p.$3 + n.$3 * lift)];
      }
      if (c.length < 3) return;
      faces++;
      final n = glow ? (0.0, 0.0, 0.0) : f.normal;
      final (cr, cg, cb) = rgb(col.toARGB32());
      final o = f.origin;
      final ru = f.width == 0 ? (0.0, 0.0, 0.0) : (f.right.$1 / f.width, f.right.$2 / f.width, f.right.$3 / f.width);
      final du = f.height == 0 ? (0.0, 0.0, 0.0) : (f.down.$1 / f.height, f.down.$2 / f.height, f.down.$3 / f.height);
      final (mode, (sw, sh), (ax, ay, aw, ah)) = paint ?? (0, (1.0, 1.0), (0, 0, 1, 1));
      void vert(P3 p) {
        final rel = (p.$1 - o.$1, p.$2 - o.$2, p.$3 - o.$3);
        v.addAll([
          p.$1, p.$2, p.$3, n.$1, n.$2, n.$3, cr, cg, cb, owner.toDouble(),
          rel.$1 * ru.$1 + rel.$2 * ru.$2 + rel.$3 * ru.$3,
          rel.$1 * du.$1 + rel.$2 * du.$2 + rel.$3 * du.$3,
          sw, sh, ax.toDouble(), ay.toDouble(), aw.toDouble(), ah.toDouble(), gloss, mode.toDouble(),
        ]);
      }

      for (var i = 1; i + 1 < c.length; i++) {
        vert(c[0]);
        vert(c[i]);
        vert(c[i + 1]);
      }
    }

    // The CPU renderer's tone per face. Modelled parts (scene.dart
    // _solidFace): tops two steps lighter, bottoms one darker, faces
    // turned toward the room's light one lighter. Plain boxes (_box): tops
    // +2, bottoms -2, toward the light +1, away -1; inside a hollow part
    // -2 (top) or -3.
    bool toward(Face f) => f.normal.$1 * .45 + f.normal.$2 * .89 > 0;
    int tone(Face f, SceneBox part, bool fine) {
      final nz = f.normal.$3;
      if (fine) return nz > .55 ? 2 : (nz < -.55 ? -1 : (toward(f) ? 1 : 0));
      if (part.inner.contains(f.side)) return f.side == 'top' ? -2 : -3;
      return switch (f.side) { 'top' => 2, 'bottom' => -2, _ => toward(f) ? 1 : -1 };
    }

    // The shell: floor, four walls, ceiling, facing in, in the room's
    // own finishes.
    final (l, r, h) = (room.left, room.right, room.height);
    final fp = floorPattern(room.floor), wp = wallPattern(room.wallLeft);
    final floorPaint = (2, (fp.$1 * fp.$3, fp.$2 * fp.$3), pattern('floor:${room.floor}', fp));
    final wallPaint = (2, (wp.$1 * wp.$3, wp.$2 * wp.$3), pattern('wall:${room.wallLeft}', wp));
    face(Face('floor', (0, 0, 0), (l, 0, 0), (0, r, 0)), px('warm', 1), paint: floorPaint);
    face(Face('ceiling', (0, 0, h), (0, r, 0), (l, 0, 0)), px('grey', 1));
    face(Face('wall', (0, 0, h), (0, r, 0), (0, 0, -h)), px('grey', 6), paint: wallPaint);
    face(Face('wall', (0, 0, h), (0, 0, -h), (l, 0, 0)), px('grey', 6), paint: wallPaint);
    face(Face('wall', (l, r, h), (0, -r, 0), (0, 0, -h)), px('grey', 6), paint: wallPaint);
    face(Face('wall', (l, r, h), (0, 0, -h), (-l, 0, 0)), px('grey', 6), paint: wallPaint);

    final lights = <Map<String, Object>>[];
    final glass = <(Face, int)>[];
    for (final (i, o) in room.objects.indexed) {
      owner = i + 1;
      final shape = room.library.forObject(o.shape, o.kind);
      final solids = PixelProfiles.of(shape);
      final fine = !solids.isEmpty || shape.tags.contains('fine detail');
      final parts = boxesOf(room, o);
      final facesOf = [for (final part in parts) solids.allFaces(part) ?? part.faces()];
      // Parts flush with each other (a grille or a panel set into a
      // cabinet's front) share a plane, and the depth test flickers
      // between them. The smaller part's face is lifted half a millimetre
      // off the plane per part under it, so the detail always wins.
      (String, double) plane(Face f) {
        final n = f.normal, o = f.origin;
        final d = n.$1 * o.$1 + n.$2 * o.$2 + n.$3 * o.$3;
        return ('${n.$1.toStringAsFixed(2)},${n.$2.toStringAsFixed(2)},${n.$3.toStringAsFixed(2)}', d);
      }
      // By direction and whole millimetre; neighbours are looked up too,
      // so faces within a millimetre of each other count as one plane.
      // Every face of the object, numbered, so faces of one part that lie
      // on each other are told apart too.
      final number = Map<Face, int>.identity();
      final sharing = <String, List<(int, double, double)>>{};
      for (final fs in facesOf) {
        for (final f in fs) {
          final (n, d) = plane(f);
          final id = number[f] = number.length;
          sharing.putIfAbsent('$n@${d.round()}', () => []).add((id, d, f.width * f.height));
        }
      }
      double liftOf(int part, Face f) {
        final k = number[f]!;
        final (n, d) = plane(f);
        final mine = f.width * f.height;
        final under = <int>{};
        for (final r in [d.round() - 1, d.round(), d.round() + 1]) {
          for (final (j, dj, a) in sharing['$n@$r'] ?? const <(int, double, double)>[]) {
            if (j != k && (dj - d).abs() < 1 && (a > mine || (a == mine && j < k))) under.add(j);
          }
        }
        return under.length * .5;
      }
      for (final (k, part) in parts.indexed) {
        final (ramp, step) = part.ink;
        for (final f in facesOf[k]) {
          final d = part.decorOn(f.side);
          if (d == 'clear') {
            glass.add((f, owner));
            continue;
          }
          if (d == 'light') {
            face(f, px('amber', 4), glow: true);
            final c = f.corners;
            final mid = [for (var k = 0; k < 3; k++) c.map((p) => [p.$1, p.$2, p.$3][k]).reduce((x, y) => x + y) / c.length];
            final n = f.normal;
            final at = [mid[0] + n.$1 * 20, mid[1] + n.$2 * 20, mid[2] + n.$3 * 20];
            // Coloured light, so the store gets its colour from its lamps
            // rather than from boosted paint: warm spots, cool LED strips
            // in the cases, amber pendants.
            final (deg, power, range, tint) = shape.tags.contains('spotlight')
                ? (24.0, 3.0, 7000.0, [1.0, .84, .6])
                : shape.tags.contains('led strip')
                    ? (80.0, .45, 1400.0, [.7, .86, 1.0])
                    : (65.0, 1.8, 8000.0, [1.0, .76, .5]);
            lights.add({'at': at, 'dir': [n.$1, n.$2, n.$3], 'cone': math.cos(deg * math.pi / 180), 'power': power, 'range': range, 'tint': tint});
            continue;
          }
          final col = px(ramp, step + tone(f, part, fine));
          final art = d != null && d.startsWith('panel:') ? Textures.shapePixels(d.substring(6)) : null;
          // Every painted or lacquered surface catches a soft, broad glint
          // that slides across it as you move; metal and glass sharper.
          final gloss = math.max(shine(ramp, d), 10.0);
          if (art != null && art.width > 0) {
            face(f, col, gloss: gloss, lift: liftOf(k, f), paint: (1, (f.width, f.height), atlas.add(d!, art.width, art.height, art.rgba)));
          } else if (d == 'wood') {
            face(f, col, lift: liftOf(k, f), paint: (3, (1.0, 1.0), (0, 0, 1, 1)));
          } else {
            face(f, col, gloss: gloss, lift: liftOf(k, f));
          }
        }
      }
    }
    final opaque = v.length ~/ 60;
    // The CPU renderer's glass tint (cyan 4); the shader adds its bands.
    for (final (f, o) in glass) {
      owner = o;
      face(f, px('cyan', 4), paint: (4, (1.0, 1.0), (0, 0, 1, 1)));
    }
    final bytes = Float32List.fromList(v);
    final (aw, ah, apx) = atlas.bake();
    Directory(out!).createSync(recursive: true);
    File('$out/store.bin').writeAsBytesSync(bytes.buffer.asUint8List());
    File('$out/atlas.bin').writeAsBytesSync(apx);
    File('$out/store.json').writeAsStringSync(jsonEncode({
      'objects': room.objects.length,
      'faces': faces,
      'floats': 20,
      'triangles': v.length ~/ 60,
      'glass': v.length ~/ 60 - opaque,
      'room': [l, r, h],
      'atlas': [aw, ah],
      'lights': lights,
    }));
    // ignore: avoid_print
    print('objects ${room.objects.length}, faces $faces, triangles ${v.length ~/ 60} (glass ${v.length ~/ 60 - opaque}), lights ${lights.length}, '
        'atlas ${aw}x$ah (${atlas.rects.length} images), ${(bytes.lengthInBytes / 1e6).toStringAsFixed(1)} MB');
  }, skip: out == null ? 'set GPU_EXPORT to an output folder' : false);
}
