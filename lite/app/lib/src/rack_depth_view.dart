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
  });

  final int units;
  final double depthMm;
  final List<EquipmentDraft> equipment;
  final ValueChanged<EquipmentDraft> onOpen;
  static const _rowHeight = 48.0;
  static const _labels = 24.0;

  @override
  Widget build(BuildContext context) {
    final mounted = equipment.where(
      (item) =>
          item.bottomUnit != null &&
          item.bottomUnit! >= 1 &&
          item.topUnit != null &&
          item.topUnit! >= item.bottomUnit! &&
          item.topUnit! <= units,
    );
    final known = mounted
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
    final missing = mounted.length - known.length;
    final frontOverhang = known
        .where((item) => item.face == 'rear')
        .fold(
          0.0,
          (largest, item) => math.max(largest, item.depthMm! - depthMm),
        );
    final rearOverhang = known
        .where((item) => item.face != 'rear')
        .fold(
          0.0,
          (largest, item) => math.max(largest, item.depthMm! - depthMm),
        );
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: C.bg,
            border: Border.all(color: C.line),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    final span = depthMm + frontOverhang + rearOverhang;
                    double x(double mm) =>
                        (mm + frontOverhang) / span * box.maxWidth;
                    final front = x(0), rear = x(depthMm);
                    return SizedBox(
                      height: _labels + units * _rowHeight,
                      child: Stack(
                        children: [
                          Positioned(
                            left: 0,
                            right: 0,
                            top: _labels,
                            bottom: 0,
                            child: CustomPaint(
                              painter: _RackFrame(front, rear, units),
                            ),
                          ),
                          Positioned(
                            left: front
                                .clamp(0.0, math.max(0.0, box.maxWidth - 52))
                                .toDouble(),
                            child: const Text(
                              'Front',
                              style: TextStyle(color: C.muted, fontSize: 12),
                            ),
                          ),
                          Positioned(
                            right: (box.maxWidth - rear)
                                .clamp(0.0, math.max(0.0, box.maxWidth - 52))
                                .toDouble(),
                            child: const Text(
                              'Rear',
                              style: TextStyle(color: C.muted, fontSize: 12),
                            ),
                          ),
                          for (final item in known) _equipment(item, x),
                        ],
                      ),
                    );
                  },
                ),
                if (missing > 0) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Depth unavailable for $missing mounted ${missing == 1 ? 'item' : 'items'}.',
                    style: const TextStyle(color: C.muted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _equipment(EquipmentDraft item, double Function(double) x) {
    final mm = item.depthMm!;
    final start = item.face == 'rear' ? depthMm - mm : 0.0;
    final extendsPastRack = mm > depthMm;
    final evidence = item.depth!;
    final estimated = evidence.src == 'estimated';
    final color = extendsPastRack ? C.warn : C.flow;
    final label =
        '${item.name}, ${item.placement}, ${evidence.value} ${evidence.unit}, ${evidence.src}'
        '${extendsPastRack ? ', extends beyond rack' : ''}';
    return Positioned(
      left: x(start),
      top: _labels + (units - item.topUnit!) * _rowHeight + 2,
      width: x(start + mm) - x(start),
      height: (item.topUnit! - item.bottomUnit! + 1) * _rowHeight - 4,
      child: Tooltip(
        key: ValueKey('rack-depth:${item.id}'),
        message: label,
        excludeFromSemantics: true,
        child: Semantics(
          label: label,
          button: true,
          child: Material(
            color: color.withValues(alpha: estimated ? 0.16 : 0.27),
            shape: RoundedRectangleBorder(
              side: BorderSide(
                color: color.withValues(alpha: estimated ? 0.55 : 0.85),
              ),
              borderRadius: BorderRadius.circular(4),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onOpen(item),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ExcludeSemantics(
                    child: Text(
                      '${estimated ? '≈ ' : ''}${item.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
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

class _RackFrame extends CustomPainter {
  const _RackFrame(this.front, this.rear, this.units);

  final double front, rear;
  final int units;

  @override
  void paint(Canvas canvas, Size size) {
    final rack = Rect.fromLTRB(front, 0, rear, size.height);
    canvas.drawRect(rack, Paint()..color = C.surface);
    final grid = Paint()..color = C.line;
    for (var unit = 1; unit < units; unit++) {
      final y = unit * size.height / units;
      canvas.drawLine(Offset(front, y), Offset(rear, y), grid);
    }
    canvas.drawRect(
      rack,
      Paint()
        ..color = C.muted
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_RackFrame old) =>
      front != old.front || rear != old.rear || units != old.units;
}
