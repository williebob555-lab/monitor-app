import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

/// Palette colours (lite/style/palette.json) as Flutter colours.
Color px(String ramp, int step) {
  final r = ramps[ramp]!;
  return Color(0xFF000000 | r[step.clamp(0, r.length - 1)]);
}

Color rgb(int c) => Color(0xFF000000 | c);

/// LED colours per status level, on and off.
(Color, Color) ledFor(Level l) => switch (l) {
      Level.ok => (rgb(ledColours['green']![1]), rgb(ledColours['green']![0])),
      Level.warn => (rgb(ledColours['amber']![1]), rgb(ledColours['amber']![0])),
      Level.fault => (rgb(ledColours['red']![1]), rgb(ledColours['red']![0])),
      Level.inactive => (px('grey', 5), px('grey', 3)),
    };

/// Paints for crisp pixel art: no smoothing, no anti-aliasing.
Paint fill(Color c) => Paint()
  ..color = c
  ..isAntiAlias = false;

Paint stroke(Color c, double w) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = w
  ..isAntiAlias = false;

/// Draws [text] in a pixel font with each font pixel a [dot]-sized square,
/// top-left at ([x], [y]). Returns the width drawn.
double pixelText(Canvas c, String text, double x, double y, double dot, Color colour, {PixelFont font = font5x7}) {
  final path = Path();
  font.draw(text, 0, 0, (gx, gy) => path.addRect(Rect.fromLTWH(x + gx * dot, y + gy * dot, dot, dot)));
  c.drawPath(path, fill(colour));
  return font.widthOf(text) * dot;
}

double pixelTextWidth(String text, double dot, {PixelFont font = font5x7}) => font.widthOf(text) * dot;

/// The affine matrix that maps a face's own millimetres (u across, v down)
/// to the screen, as [cam] sees it (centred on the canvas origin).
Float64List faceMatrix(Face f, RoomCamera cam) {
  if (cam.perspective) return _faceHomography(f, cam);
  final o = cam.project(f.origin);
  final r = cam.project((f.origin.$1 + f.right.$1, f.origin.$2 + f.right.$2, f.origin.$3 + f.right.$3));
  final d = cam.project((f.origin.$1 + f.down.$1, f.origin.$2 + f.down.$2, f.origin.$3 + f.down.$3));
  final w = f.width, h = f.height;
  final ax = (r.$1 - o.$1) / w, ay = (r.$2 - o.$2) / w;
  final bx = (d.$1 - o.$1) / h, by = (d.$2 - o.$2) / h;
  return Float64List.fromList([ax, ay, 0, 0, bx, by, 0, 0, 0, 0, 1, 0, o.$1, o.$2, 0, 1]);
}

/// The first-person camera's face matrix: a full plane-to-screen
/// homography (Skia draws with its perspective row), so wallpaper and panel
/// detail foreshorten exactly like the depth pass.
Float64List _faceHomography(Face f, RoomCamera cam) {
  final o = cam.view(f.origin);
  final r = cam.view((f.origin.$1 + f.right.$1, f.origin.$2 + f.right.$2, f.origin.$3 + f.right.$3));
  final d = cam.view((f.origin.$1 + f.down.$1, f.origin.$2 + f.down.$2, f.origin.$3 + f.down.$3));
  final w = f.width, h = f.height, k = cam.zoom;
  // Camera space of face point (u, v): o + (r - o) u/w + (d - o) v/h.
  // Screen (X, Y) = (k x / z, -k y / z): rows of a 3x3 in (u, v, 1).
  final ru = ((r.$1 - o.$1) / w, (r.$2 - o.$2) / w, (r.$3 - o.$3) / w);
  final dv = ((d.$1 - o.$1) / h, (d.$2 - o.$2) / h, (d.$3 - o.$3) / h);
  // Column-major 4x4 with z passed through: x' = a u + b v + c, etc.
  return Float64List.fromList([
    k * ru.$1, -k * ru.$2, 0, ru.$3,
    k * dv.$1, -k * dv.$2, 0, dv.$3,
    0, 0, 1, 0,
    k * o.$1, -k * o.$2, 0, o.$3,
  ]);
}

/// A pattern for a finish: its size in texels, mm per texel, and the
/// colour of each texel.
typedef Pattern = (int, int, double, Color Function(int x, int y));

Pattern floorPattern(String id) => switch (id) {
      'planks-dark' => (48, 24, 16, (x, y) => _planks(x, y, 0)),
      'tiles-grey' => (16, 16, 25, (x, y) => x % 16 == 0 || y % 16 == 0 ? px('grey', 5) : ((x + y) % 7 == 0 ? px('grey', 8) : px('grey', 7))),
      'checker' => (16, 16, 20, (x, y) => (x ~/ 8 + y ~/ 8).isEven ? px('grey', 11) : px('grey', 3)),
      'carpet-blue' => (8, 8, 20, (x, y) => (x * 3 + y * 5) % 7 == 0 ? px('blue', 2) : px('blue', 1)),
      'carpet-grey' => (8, 8, 20, (x, y) => (x * 3 + y * 5) % 7 == 0 ? px('grey', 5) : px('grey', 4)),
      'concrete' => (16, 16, 25, (x, y) => (x * 7 + y * 13) % 17 == 0 ? px('grey', 5) : ((x * 5 + y * 3) % 11 == 0 ? px('grey', 7) : px('grey', 6))),
      _ => (48, 24, 16, (x, y) => _planks(x, y, 1)),
    };

Color _planks(int x, int y, int base) {
  final row = y ~/ 6;
  final along = (x + row * 17) % 48;
  if (y % 6 == 5 || along == 0) return px('warm', base);
  if (y % 6 == 1 && (along + row * 11) % 25 < 8) return px('warm', base + 2);
  return px('warm', base + 1);
}

Pattern wallPattern(String id) => switch (id) {
      'paint-warm' => (8, 8, 30, (x, y) => (x + y * 3) % 7 == 0 ? px('warm', 4) : px('warm', 5)),
      // Flat deep blue, no flecks: the store's walls (a fleck pattern reads
      // as noise once lit).
      'paint-navy' => (8, 8, 30, (x, y) => px('blue', 1)),
      'paint-blue' => (8, 8, 30, (x, y) => (x + y * 3) % 7 == 0 ? px('blue', 1) : px('blue', 2)),
      'brick' => (24, 12, 12, (x, y) {
          final course = y ~/ 6;
          final along = (x + 6 * course) % 12;
          final row = y % 6;
          if (row == 5 || along == 11) return px('warm', 2);
          if (row == 0 || along == 0) return px('orange', 2);
          if (row == 4 || along == 10) return px('orange', 0);
          return px('orange', 1);
        }),
      'wood-panels' => (16, 16, 30, (x, y) => x % 4 == 3 ? px('warm', 1) : ((x * 3 + y * 7) % 13 == 0 ? px('warm', 3) : px('warm', 2))),
      'acoustic-foam' => (8, 8, 30, (x, y) {
          // Wedges: each 4x4 cell lit on its top-left, dark bottom-right.
          final cx = x % 4, cy = y % 4, flip = ((x ~/ 4) + (y ~/ 4)).isOdd;
          final slope = flip ? cy - cx : cx - cy;
          return px('grey', slope > 0 ? 4 : slope == 0 ? 3 : 2);
        }),
      'paint-white' => (32, 32, 20, (x, y) => (x * 7 + y * 11) % 61 == 3 ? px('grey', 11) : px('grey', 12)),
      'stripes' => (8, 8, 30, (x, y) => x % 4 < 2 ? px('grey', 9) : px('green', 1)),
      _ => (23, 19, 10, (x, y) => (x * 13 + y * 7) % 83 == 4 ? px('grey', 5) : px('grey', 6)),
    };

/// Small repeating pixel textures, made once per finish.
class Textures {
  static final _images = <String, ui.Image>{};
  static final _making = <String, Future<ui.Image>>{};
  static ui.Image? _wood;
  static final _shapeFaces = <String, ui.Image>{};
  static final _shapePixels = <String, FacePixels>{};

  /// The finish's picture if it has been made (starts making it if not).
  static ui.Image? floor(String id) => _get('floor:$id', floorPattern(id));
  static ui.Image? wall(String id) => _get('wall:$id', wallPattern(id));
  static ui.Image? get wood => _wood;
  static ui.Image? shapeFace(String name) => _shapeFaces[name];
  static FacePixels? shapePixels(String name) => _shapePixels[name];

  /// How many shape face pictures are loaded (the GPU mesh is built again
  /// when more arrive).
  static int get shapeFaceCount => _shapePixels.length;

  /// True once every shape face picture is loaded: the GPU mesh is built
  /// again once then, not once per picture (each build uploads its atlas).
  static bool shapeFacesDone = false;
  static double floorMm(String id) => floorPattern(id).$3;
  static double wallMm(String id) => wallPattern(id).$3;

  static Future<void> loadShapeFaces() async {
    try {
      await _loadShapeFaces();
    } finally {
      shapeFacesDone = true;
    }
  }

  static Future<void> _loadShapeFaces() async {
    const prefix = 'assets/shape_faces/';
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    for (final asset in manifest.listAssets()) {
      if (!asset.startsWith(prefix) || !asset.endsWith('.png')) continue;
      final name = asset.substring(prefix.length, asset.length - 4);
      if (_shapeFaces.containsKey(name)) continue;
      final data = await rootBundle.load(asset);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      try {
        final frame = await codec.getNextFrame();
        if (_shapeFaces.containsKey(name)) {
          frame.image.dispose();
        } else {
          _shapeFaces[name] = frame.image;
          if (frame.image.width * frame.image.height <= 2 * 1024 * 1024) {
            final rgba = await frame.image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
            if (rgba != null) {
              _shapePixels[name] = FacePixels(frame.image.width, frame.image.height, rgba.buffer.asUint8List(
                rgba.offsetInBytes, rgba.lengthInBytes,
              ));
            }
          }
        }
      } finally {
        codec.dispose();
      }
    }
  }

  static ui.Image? _get(String key, Pattern p) {
    final img = _images[key];
    if (img != null) return img;
    _making[key] ??= _make(p.$1, p.$2, p.$4).then((i) => _images[key] = i);
    return null;
  }

  /// Makes the textures a room needs; completes when they are ready.
  static Future<void> loadFor(String floorId, String left, String right) async {
    floor(floorId);
    wall(left);
    wall(right);
    _wood ??= await _make(24, 8, (x, y) => (x + 7 * y) % 23 < 3 ? px('warm', 2) : px('warm', 3));
    await Future.wait([_making['floor:$floorId']!, _making['wall:$left']!, _making['wall:$right']!]);
  }

  /// Every finish of one kind, for a picker.
  static Future<void> loadAll() async {
    for (final f in floorFinishes.keys) {
      floor(f);
    }
    for (final w in wallFinishes.keys) {
      wall(w);
    }
    await Future.wait(_making.values);
  }

  static Future<ui.Image> _make(int w, int h, Color Function(int x, int y) at) async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        c.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1), fill(at(x, y)));
      }
    }
    return rec.endRecording().toImage(w, h);
  }

  /// A paint that tiles [img] with one texel every [mm] millimetres.
  static Paint tiled(ui.Image img, double mm) => Paint()
    ..isAntiAlias = false
    ..shader = ui.ImageShader(img, TileMode.repeated, TileMode.repeated, Float64List.fromList([mm, 0, 0, 0, 0, mm, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
        filterQuality: FilterQuality.none);
}

class FacePixels {
  const FacePixels(this.width, this.height, this._rgba);
  final int width, height;
  final Uint8List _rgba;

  /// The raw pixels, RGBA row by row (for the GPU texture atlas).
  Uint8List get rgba => _rgba;

  int sample(double u, double v, int base) {
    final x = (u * width).floor().clamp(0, width - 1);
    final y = (v * height).floor().clamp(0, height - 1);
    final i = (y * width + x) * 4;
    final a = _rgba[i + 3];
    if (a == 0) return base;
    if (a == 255) return 0xff000000 | (_rgba[i] << 16) | (_rgba[i + 1] << 8) | _rgba[i + 2];
    int over(int chan, int shift) => (_rgba[i + chan] * a + ((base >> shift) & 255) * (255 - a)) ~/ 255;
    return 0xff000000 | (over(0, 16) << 16) | (over(1, 8) << 8) | over(2, 0);
  }

  /// Whether the texel under [u], [v] is see-through (alpha 0): a hole.
  bool holeAt(double u, double v) {
    if (_rgba.length < 4) return false;
    final x = (u * width).floor().clamp(0, width - 1);
    final y = (v * height).floor().clamp(0, height - 1);
    return _rgba[(y * width + x) * 4 + 3] == 0;
  }
}


/// A finish (floor, wall) tiled across a whole face, one texel every [mm]
/// millimetres, sampled per pixel by the depth pass. Far away a screen
/// pixel covers many texels, so the sampler reads a pre-averaged level
/// (box filters of 1, 2, 4 ... texels, wrapping) chosen from how many
/// texels the pixel covers and blended between the two nearest: the
/// pattern fades smoothly into its average instead of crawling while the
/// camera moves.
class TiledPixels extends FacePixels {
  TiledPixels._(this.levels, this.tw, this.th, this.mm, this.faceW, this.faceH)
      : super((faceW / mm).ceil().clamp(1, 1 << 20), (faceH / mm).ceil().clamp(1, 1 << 20), _empty);
  static final _empty = Uint8List(4);

  /// Box-filtered copies of the pattern, finest first, each [tw] x [th].
  final List<Uint32List> levels;
  final int tw, th;
  final double mm, faceW, faceH;

  static final _cache = <String, List<Uint32List>>{};

  /// [pattern] across a face [faceW] x [faceH] mm.
  factory TiledPixels(String key, Pattern pattern, double faceW, double faceH) {
    final (w, h, mm, at) = pattern;
    final levels = _cache[key] ??= _levels(w, h, at);
    return TiledPixels._(levels, w, h, mm, faceW, faceH);
  }

  static List<Uint32List> _levels(int w, int h, Color Function(int x, int y) at) {
    final base = Uint32List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        base[y * w + x] = at(x, y).toARGB32();
      }
    }
    final out = [base];
    for (var k = 1; (1 << (k - 1)) < math.max(w, h); k++) {
      final n = 1 << k;
      final lvl = Uint32List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          var r = 0, g = 0, b = 0;
          for (var j = 0; j < n; j++) {
            for (var i = 0; i < n; i++) {
              final c = base[((y + j) % h) * w + (x + i) % w];
              r += (c >> 16) & 255;
              g += (c >> 8) & 255;
              b += c & 255;
            }
          }
          final m = n * n;
          lvl[y * w + x] = 0xff000000 | ((r ~/ m) << 16) | ((g ~/ m) << 8) | (b ~/ m);
        }
      }
      out.add(lvl);
    }
    return out;
  }

  @override
  int sample(double u, double v, int base) => sampleCovering(u, v, 1);

  /// The colour at face point ([u], [v]) (0..1 across the face) for a
  /// screen pixel covering [texels] texels.
  int sampleCovering(double u, double v, double texels) {
    final x = (u * faceW / mm).floor() % tw, y = (v * faceH / mm).floor() % th;
    final i = y * tw + x;
    if (texels <= 1) return levels[0][i];
    final l = math.log(texels) / math.ln2;
    final l0 = l.floor().clamp(0, levels.length - 1), l1 = (l0 + 1).clamp(0, levels.length - 1);
    final f = (l - l0).clamp(0.0, 1.0);
    final a = levels[l0][i], b = levels[l1][i];
    if (f == 0 || a == b) return a;
    int ch(int shift) => ((((a >> shift) & 255) * (1 - f)) + (((b >> shift) & 255) * f)).round();
    return 0xff000000 | (ch(16) << 16) | (ch(8) << 8) | ch(0);
  }
}
