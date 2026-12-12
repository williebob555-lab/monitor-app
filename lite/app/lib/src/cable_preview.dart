import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'desk/retro.dart';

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

double _plugY(double height, int count, int index) =>
    height / 2 -
    3 +
    (count == 1 ? 5 : (index - (math.min(count, 4) - 1) / 2) * 11);

class CablePreview extends StatelessWidget {
  const CablePreview({
    super.key,
    required this.a,
    required this.b,
    required this.body,
    required this.jacket,
    required this.selected,
    required this.onArea,
    this.onPlug,
  });

  final List<String> a, b;
  final String body;
  final Color jacket;
  final CableArea selected;
  final ValueChanged<CableArea> onArea;
  final void Function(CableArea, int)? onPlug;

  Widget _region(
    CableArea area,
    String title,
    String detail,
    int plugs,
  ) => Expanded(
    flex: area == CableArea.body ? 3 : 2,
    child: Semantics(
      selected: area == selected,
      button: true,
      label: '$title. $detail',
      onTap: () => onArea(area),
      child: LayoutBuilder(
        builder: (context, box) => MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: ValueKey('preview-${area.name}'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (event) {
              final point = event.localPosition;
              if (onPlug != null && (point.dx - box.maxWidth / 2).abs() <= 16) {
                for (var i = 0; i < math.min(plugs, 4); i++) {
                  if ((point.dy - _plugY(box.maxHeight, plugs, i)).abs() <= 5) {
                    onPlug!(area, i);
                    return;
                  }
                }
              }
              onArea(area);
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(3, 6, 3, 4),
              child: Column(
                children: [
                  RText(title, bold: area == selected, size: 11),
                  const Spacer(),
                  RText(detail, align: TextAlign.center, maxLines: 2, size: 10),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  String _end(List<String> ports) => ports.isEmpty
      ? 'Add connectors'
      : '${ports.length} · ${ports.toSet().take(2).join(', ')}';

  @override
  Widget build(BuildContext context) => RField(
    padding: EdgeInsets.zero,
    child: SizedBox(
      height: 112,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _CableDrawing(jacket, a.length, b.length, selected),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _region(CableArea.a, 'End A', _end(a), a.length),
              _region(CableArea.body, 'Cable body', body, 0),
              _region(CableArea.b, 'End B', _end(b), b.length),
            ],
          ),
        ],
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
    const trim = Color(0xff263241);
    final paint = Paint()..strokeCap = StrokeCap.round;
    final center = size.height / 2 - 3;
    final left = size.width * .29, right = size.width * .71;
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
    canvas.drawRect(focus, paint..color = const Color(0xffedf0f7));
    final highlight = Color.lerp(jacket, Colors.white, .43)!;
    void stroke(Path path, double width, Color color) => canvas.drawPath(
      path,
      paint
        ..style = PaintingStyle.stroke
        ..color = color
        ..strokeWidth = width,
    );
    void wire(Path path, double outer, double inner) {
      stroke(path, outer, trim);
      stroke(path, inner, jacket);
      stroke(path.shift(const Offset(0, -1)), 1, highlight);
    }

    final span = right - left;
    wire(
      Path()
        ..moveTo(left, center)
        ..cubicTo(
          left + span * .25,
          center + 3,
          right - span * .31,
          center + 14,
          right,
          center,
        ),
      9,
      6,
    );

    void end(double base, double tip, int count) {
      final sign = tip < base ? -1.0 : 1.0;
      final span = (tip - base).abs();
      if (count == 0) {
        final loose = Path()
          ..moveTo(base, center)
          ..quadraticBezierTo(
            base + sign * span * .3,
            center - 1,
            tip,
            center + 3,
          );
        stroke(loose, 2, W.shadow);
        return;
      }
      final rows = math.min(count, 4);
      for (var i = 0; i < rows; i++) {
        final y = _plugY(size.height, count, i);
        final lead = Path()
          ..moveTo(base, center)
          ..cubicTo(
            base + sign * span * .26,
            center - 2,
            tip - sign * span * .48,
            y,
            tip - sign * 5,
            y,
          );
        wire(lead, 5, 3);
        paint.style = PaintingStyle.fill;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(tip, y), width: 17, height: 8),
            const Radius.circular(2),
          ),
          paint..color = trim,
        );
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset(tip + sign * 3, y),
            width: 8,
            height: 4,
          ),
          paint..color = const Color(0xffc6c9ca),
        );
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(base, center), width: 12, height: 11),
          const Radius.circular(3),
        ),
        paint
          ..style = PaintingStyle.fill
          ..color = trim,
      );
    }

    end(left, size.width / 7, a);
    end(right, size.width * 6 / 7, b);
  }

  @override
  bool shouldRepaint(_CableDrawing oldDelegate) =>
      jacket != oldDelegate.jacket ||
      a != oldDelegate.a ||
      b != oldDelegate.b ||
      selected != oldDelegate.selected;
}
