import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

enum CableArea { a, body, b }

const cableColors = <String, Color>{
  'Black': Color(0xff25282e),
  'White': Color(0xffeee8dc),
  'Gray': Color(0xff747d86),
  'Red': Color(0xffbc352d),
  'Orange': Color(0xffdc6b28),
  'Yellow': Color(0xffd1a82e),
  'Green': Color(0xff28845d),
  'Blue': Color(0xff226cb0),
  'Purple': Color(0xff77529a),
};

Color cableJacket(String text) {
  final name = text.trim().toLowerCase();
  for (final entry in cableColors.entries) {
    if (entry.key.toLowerCase() == name) return entry.value;
  }
  final hex = name.startsWith('#') ? name.substring(1) : name;
  final value = hex.length == 6 ? int.tryParse(hex, radix: 16) : null;
  return value == null ? cableColors['Black']! : Color(0xff000000 | value);
}

class CablePreview extends StatelessWidget {
  const CablePreview({
    super.key,
    required this.a,
    required this.b,
    required this.body,
    required this.jacket,
    required this.selected,
    required this.onArea,
  });

  final List<String> a, b;
  final String body;
  final Color jacket;
  final CableArea selected;
  final ValueChanged<CableArea> onArea;

  Widget _region(CableArea area, String title, String detail) => Expanded(
    flex: area == CableArea.body ? 3 : 2,
    child: Semantics(
      selected: area == selected,
      button: true,
      label: '$title. $detail',
      child: InkWell(
        key: ValueKey('preview-${area.name}'),
        onTap: () => onArea(area),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
          child: Column(
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: area == selected
                      ? FontWeight.bold
                      : FontWeight.w500,
                ),
              ),
              const Spacer(),
              Text(
                detail,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    ),
  );

  String _end(List<String> ports) => ports.isEmpty
      ? 'Add connectors'
      : '${ports.length} · ${ports.toSet().take(2).join(', ')}';

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: const Color(0xffedf1ef),
      border: Border.all(color: const Color(0xff929992)),
    ),
    child: DefaultTextStyle.merge(
      style: const TextStyle(color: Color(0xff222a31), fontSize: 12),
      child: SizedBox(
        height: 112,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _CableDrawing(jacket, a.length, b.length, selected),
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _region(CableArea.a, 'End A', _end(a)),
                _region(CableArea.body, 'Cable body', body),
                _region(CableArea.b, 'End B', _end(b)),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _CableDrawing extends CustomPainter {
  const _CableDrawing(this.jacket, this.a, this.b, this.selected);
  final Color jacket;
  final int a, b;
  final CableArea selected;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.height / 2,
        left = size.width * .26,
        right = size.width * .74;
    final paint = Paint()..strokeCap = StrokeCap.round;
    final focus = Rect.fromLTWH(
      switch (selected) {
        CableArea.a => 0,
        CableArea.body => size.width * 2 / 7,
        CableArea.b => size.width * 5 / 7,
      },
      0,
      size.width * (selected == CableArea.body ? 3 / 7 : 2 / 7),
      size.height,
    );
    canvas.drawRect(focus, paint..color = const Color(0xffcce0ef));
    void line(Offset from, Offset to, double width, Color color) {
      canvas.drawLine(
        from,
        to,
        paint
          ..color = color
          ..strokeWidth = width,
      );
    }

    const trim = Color(0xff263241);
    line(Offset(left, center), Offset(right, center), 10, trim);
    line(Offset(left, center), Offset(right, center), 7, jacket);
    line(
      Offset(left + 3, center - 1.5),
      Offset(right - 3, center - 1.5),
      1,
      Color.lerp(jacket, Colors.white, .45)!,
    );
    void end(double base, double tip, int count) {
      if (count == 0) {
        canvas.drawCircle(
          Offset(tip, center),
          4,
          paint..color = const Color(0xff818b93),
        );
        return;
      }
      final rows = math.min(count, 4);
      for (var i = 0; i < rows; i++) {
        final y = center + (i - (rows - 1) / 2) * 8;
        line(Offset(base, center), Offset(tip, y), 5, trim);
        line(Offset(base, center), Offset(tip, y), 3, jacket);
        canvas.drawRect(
          Rect.fromCenter(center: Offset(tip, y), width: 13, height: 6),
          paint..color = trim,
        );
        canvas.drawRect(
          Rect.fromCenter(center: Offset(tip, y), width: 9, height: 3),
          paint..color = const Color(0xffbbc3c8),
        );
      }
    }

    end(left, size.width * .14, a);
    end(right, size.width * .86, b);
  }

  @override
  bool shouldRepaint(_CableDrawing oldDelegate) =>
      jacket != oldDelegate.jacket ||
      a != oldDelegate.a ||
      b != oldDelegate.b ||
      selected != oldDelegate.selected;
}
