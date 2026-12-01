import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'planning_draft.dart';
import 'theme.dart';

class RackDepthView extends StatelessWidget {
  const RackDepthView(
    this.units,
    this.depthMm,
    this.equipment, {
    super.key,
    required this.onOpen,
    required this.rackDepthEstimated,
  });

  final int units;
  final double depthMm;
  final List<EquipmentDraft> equipment;
  final ValueChanged<EquipmentDraft> onOpen;
  final bool rackDepthEstimated;

  static const _rowHeight = 44.0;
  static const _top = 40.0;
  static const _left = 37.0;
  static const _right = 14.0;

  @override
  Widget build(BuildContext context) {
    final mounted = equipment
        .where(
          (item) =>
              item.bottomUnit != null &&
              item.bottomUnit! >= 1 &&
              item.topUnit != null &&
              item.topUnit! >= item.bottomUnit! &&
              item.topUnit! <= units,
        )
        .toList();
    final drawn = mounted
        .where(
          (item) =>
              item.depthMm?.isFinite == true &&
              item.depthMm! > 0 &&
              const {
                'measured',
                'declared',
                'estimated',
              }.contains(item.depth?.src),
        )
        .toList();
    final before = drawn
        .where((item) => item.face == 'rear')
        .fold(0.0, (edge, item) => math.max(edge, item.depthMm! - depthMm));
    final after = drawn
        .where((item) => item.face != 'rear')
        .fold(0.0, (edge, item) => math.max(edge, item.depthMm! - depthMm));
    final textScale = MediaQuery.textScalerOf(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, box) {
                final span = depthMm + before + after;
                final scale =
                    math.max(1.0, box.maxWidth - _left - _right) / span;
                double x(double mm) => _left + (mm + before) * scale;
                final front = x(0), rear = x(depthMm);
                final height = units * _rowHeight;
                return SizedBox(
                  height: _top + height + 52,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Semantics(
                          label:
                              'Rack side view. Front on the left, rear on the right. '
                              'Depth ${rackDepthEstimated ? 'approximately ' : ''}${_number(depthMm)} millimetres.',
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _RackSideFrame(
                                front,
                                rear,
                                units,
                                depthMm,
                                textScale,
                                rackDepthEstimated,
                              ),
                            ),
                          ),
                        ),
                      ),
                      for (final item in drawn) _chassis(item, x, front, rear),
                    ],
                  ),
                );
              },
            ),
            if (mounted.length != drawn.length)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
                child: Text(
                  'Depth unavailable for ${mounted.length - drawn.length} mounted ${mounted.length - drawn.length == 1 ? 'item' : 'items'}.',
                  style: const TextStyle(color: C.muted, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _chassis(
    EquipmentDraft item,
    double Function(double) x,
    double front,
    double rear,
  ) {
    final length = item.depthMm!;
    final atRear = item.face == 'rear';
    final left = x(atRear ? depthMm - length : 0);
    final right = x(atRear ? depthMm : length);
    final overhang = math.max(0.0, length - depthMm);
    final estimate = item.depth!.src == 'estimated';
    final edge = atRear ? 'front' : 'rear';
    final amount = '${overhang.toStringAsFixed(overhang < 1 ? 1 : 0)} mm';
    final notice = overhang > 0
        ? '${estimate || rackDepthEstimated ? '≈ ' : ''}$amount past $edge'
        : null;
    final evidence = item.depth!;
    final label =
        '${item.name}, ${item.placement}, ${_number(evidence.value)} ${evidence.unit}, ${evidence.src}'
        '${notice == null ? '' : ', extends beyond rack, $notice'}';
    return Positioned(
      left: left,
      width: right - left,
      top: _top + (units - item.topUnit!) * _rowHeight,
      height: (item.topUnit! - item.bottomUnit! + 1) * _rowHeight,
      child: Tooltip(
        key: ValueKey('rack-depth:${item.id}'),
        message: label,
        excludeFromSemantics: true,
        child: Semantics(
          label: label,
          button: true,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => onOpen(item),
              child: CustomPaint(
                painter: _Chassis(
                  front - left,
                  rear - left,
                  estimate: estimate,
                  rearMounted: atRear,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(
                        child: ExcludeSemantics(
                          child: Text(
                            item.name,
                            maxLines: notice == null ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: right - left < 95 ? 11 : 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      if (notice != null)
                        ExcludeSemantics(
                          child: Text(
                            notice,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: C.warn, fontSize: 11),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RackSideFrame extends CustomPainter {
  const _RackSideFrame(
    this.front,
    this.rear,
    this.units,
    this.depth,
    this.textScale,
    this.estimated,
  );
  final double front, rear, depth;
  final int units;
  final TextScaler textScale;
  final bool estimated;

  @override
  void paint(Canvas canvas, Size size) {
    const top = RackDepthView._top;
    const row = RackDepthView._rowHeight;
    final bottom = top + units * row;
    final rack = Rect.fromLTRB(front, top, rear, bottom);
    final grid = Paint()..color = const Color(0xFF354148);
    final datum = Paint()
      ..color = const Color(0xFF81949B)
      ..strokeWidth = 1.2;
    canvas.drawRect(rack, Paint()..color = const Color(0xFF101A1F));
    for (var i = 0; i <= units; i++) {
      final y = top + i * row;
      canvas.drawLine(Offset(front - 5, y), Offset(rear + 4, y), grid);
      if (i < units) {
        _text(
          canvas,
          'U${units - i}',
          Offset(12, y + row / 2 - 6),
          34,
          C.muted,
          textScale,
        );
      }
    }
    for (final x in [front, rear]) {
      canvas.drawLine(Offset(x, top - 7), Offset(x, bottom + 22), datum);
    }
    _text(
      canvas,
      'Front',
      Offset(math.min(front, size.width - 52), top - 24),
      52,
      C.text,
      textScale,
    );
    _text(
      canvas,
      'Rear',
      Offset(
        math.max(front + 53, rear - 28).clamp(0, size.width - 38).toDouble(),
        top - 24,
      ),
      38,
      C.text,
      textScale,
    );
    final dimY = bottom + 20;
    canvas.drawLine(Offset(front, dimY), Offset(rear, dimY), datum);
    for (final (x, inward) in [(front, 1), (rear, -1)]) {
      canvas.drawLine(Offset(x, dimY), Offset(x + 5 * inward, dimY - 3), datum);
      canvas.drawLine(Offset(x, dimY), Offset(x + 5 * inward, dimY + 3), datum);
    }
    _text(
      canvas,
      '${estimated ? '≈ ' : ''}${_number(depth)} mm',
      Offset((front + rear) / 2 - 26, dimY + 8),
      70,
      C.muted,
      textScale,
    );
  }

  @override
  bool shouldRepaint(_RackSideFrame old) =>
      old.front != front ||
      old.rear != rear ||
      old.units != units ||
      old.depth != depth ||
      old.textScale != textScale ||
      old.estimated != estimated;
}

class _Chassis extends CustomPainter {
  const _Chassis(
    this.front,
    this.rear, {
    required this.estimate,
    required this.rearMounted,
  });
  final double front, rear;
  final bool estimate, rearMounted;

  @override
  void paint(Canvas canvas, Size size) {
    final body = Rect.fromLTRB(0, 3, size.width, size.height - 3);
    final plate = Paint()
      ..color = rearMounted ? const Color(0xFF324149) : const Color(0xFF293E46);
    canvas.drawRect(body, plate);
    canvas.drawRect(
      body,
      Paint()
        ..color = const Color(0xFF687E86)
        ..style = PaintingStyle.stroke,
    );
    if (estimate) {
      final dashed = Paint()
        ..color = const Color(0xFFB4C2C7)
        ..strokeWidth = 1;
      for (var x = 2.0; x < size.width - 2; x += 8) {
        canvas.drawLine(
          Offset(x, body.top),
          Offset(math.min(x + 4, size.width - 2), body.top),
          dashed,
        );
      }
    }
    final edge = rearMounted ? front : rear;
    final overhang = rearMounted ? edge > 0 : edge < size.width;
    if (overhang) {
      final excess = Rect.fromLTRB(
        rearMounted ? 0 : edge,
        body.top,
        rearMounted ? edge : size.width,
        body.bottom,
      );
      canvas.drawRect(excess, Paint()..color = const Color(0xFF59462B));
      final hatch = Paint()
        ..color = const Color(0xFF9B7237)
        ..strokeWidth = 1;
      canvas.save();
      canvas.clipRect(excess);
      for (var x = excess.left - body.height; x < excess.right; x += 7) {
        canvas.drawLine(
          Offset(x, excess.bottom),
          Offset(x + body.height, excess.top),
          hatch,
        );
      }
      canvas.restore();
      canvas.drawRect(
        excess,
        Paint()
          ..color = C.warn
          ..style = PaintingStyle.stroke,
      );
    }
    final mount = rearMounted ? size.width - 1 : 1.0;
    canvas.drawLine(
      Offset(mount, body.top),
      Offset(mount, body.bottom),
      Paint()
        ..color = const Color(0xFFB7CBD2)
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_Chassis old) =>
      old.front != front ||
      old.rear != rear ||
      old.estimate != estimate ||
      old.rearMounted != rearMounted;
}

String _number(double n) => n.toString().replaceFirst(RegExp(r'\.0$'), '');

void _text(
  Canvas canvas,
  String text,
  Offset at,
  double width,
  Color color,
  TextScaler scale,
) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: 'Inter',
        color: color,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    ),
    textDirection: TextDirection.ltr,
    textScaler: scale,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: width);
  painter.paint(canvas, at);
  painter.dispose();
}
