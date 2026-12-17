import 'package:material_ui/material_ui.dart';

import '../theme.dart';

enum RoomGlyph {
  network([0x18, 0x24, 0x18, 0x18, 0x7e, 0x42, 0xe7, 0xa5]),
  setup([0x24, 0x24, 0x72, 0x52, 0x27, 0x25, 0x22, 0x22]),
  edit([0x06, 0x0d, 0x1b, 0x36, 0x6c, 0xd8, 0xf0, 0xe0]),
  back([0x00, 0x10, 0x30, 0x7e, 0x7e, 0x30, 0x10, 0x00]),
  ruler([0xff, 0x81, 0xab, 0x89, 0x89, 0xab, 0x81, 0xff]),
  done([0x00, 0x03, 0x06, 0xcc, 0xd8, 0x70, 0x20, 0x00]),
  plan([0xff, 0x91, 0x91, 0xff, 0x89, 0x89, 0x89, 0xff]),
  corner([0x18, 0x24, 0x42, 0x99, 0xa5, 0x42, 0x24, 0x18]),
  down([0x00, 0x00, 0x42, 0x66, 0x3c, 0x18, 0x00, 0x00]),
  close([0x00, 0x42, 0x24, 0x18, 0x18, 0x24, 0x42, 0x00]),
  undo([0x20, 0x60, 0xfc, 0x62, 0x21, 0x01, 0x02, 0x3c]),
  redo([0x04, 0x06, 0x3f, 0x46, 0x84, 0x80, 0x40, 0x3c]),
  tape([0x00, 0xff, 0x81, 0xa5, 0x81, 0xbd, 0xff, 0x00]);

  const RoomGlyph(this.rows);
  final List<int> rows;
}

class RoomIcon extends StatelessWidget {
  const RoomIcon(this.glyph, {super.key});
  final RoomGlyph glyph;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(24),
    painter: _RoomGlyphPainter(
      glyph,
      IconTheme.of(context).color ?? C.text,
      MediaQuery.devicePixelRatioOf(context),
    ),
  );
}

class _RoomGlyphPainter extends CustomPainter {
  const _RoomGlyphPainter(this.glyph, this.color, this.ratio);
  final RoomGlyph glyph;
  final Color color;
  final double ratio;

  @override
  void paint(Canvas canvas, Size size) {
    final pixel = (2 * ratio).round() / ratio;
    final x0 = ((size.width - 8 * pixel) * ratio / 2).round() / ratio;
    final y0 = ((size.height - 8 * pixel) * ratio / 2).round() / ratio;
    final ink = Paint()..color = color..isAntiAlias = false;
    for (final (y, row) in glyph.rows.indexed) {
      for (var x = 0; x < 8; x++) {
        if ((row & (0x80 >> x)) != 0) {
          canvas.drawRect(Rect.fromLTWH(x0 + x * pixel, y0 + y * pixel, pixel, pixel), ink);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_RoomGlyphPainter old) =>
      old.glyph != glyph || old.color != color || old.ratio != ratio;
}
