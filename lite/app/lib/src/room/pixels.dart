import 'dart:typed_data';
import 'dart:ui' as ui;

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
  final o = cam.project(f.origin);
  final r = cam.project((f.origin.$1 + f.right.$1, f.origin.$2 + f.right.$2, f.origin.$3 + f.right.$3));
  final d = cam.project((f.origin.$1 + f.down.$1, f.origin.$2 + f.down.$2, f.origin.$3 + f.down.$3));
  final w = f.width, h = f.height;
  final ax = (r.$1 - o.$1) / w, ay = (r.$2 - o.$2) / w;
  final bx = (d.$1 - o.$1) / h, by = (d.$2 - o.$2) / h;
  return Float64List.fromList([ax, ay, 0, 0, bx, by, 0, 0, 0, 0, 1, 0, o.$1, o.$2, 0, 1]);
}

/// Small repeating pixel textures, made once.
class Textures {
  Textures._(this.floor, this.wall, this.wallShade, this.wood);
  final ui.Image floor, wall, wallShade, wood;

  static Textures? _done;
  static Future<Textures>? _making;

  static Textures? get ready => _done;

  static Future<Textures> load() => _making ??= () async {
        final t = Textures._(
          await _make(48, 24, (x, y) {
            final row = y ~/ 6;
            final along = (x + row * 17) % 48;
            if (y % 6 == 5 || along == 0) return px('warm', 1);
            if (y % 6 == 1 && (along + row * 11) % 25 < 8) return px('warm', 3);
            return px('warm', 2);
          }),
          await _wall(6),
          await _wall(5),
          await _make(24, 8, (x, y) => (x + 7 * y) % 23 < 3 ? px('warm', 2) : px('warm', 3)),
        );
        return _done = t;
      }();

  static Future<ui.Image> _wall(int step) => _make(
        23, 19, (x, y) => px('grey', (x * 13 + y * 7) % 83 == 4 ? step - 1 : step),
      );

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
