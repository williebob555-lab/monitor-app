import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'gpu_room.dart';

/// Paints the room through [cam] with [renderer] at the art grid ([pixel]
/// logical px to an art pixel), scaled up with sharp pixels. [onMissed]
/// is called when a frame could not be drawn (a pass was turned off), so
/// the page can ask for another.
class GpuRoomPainter extends CustomPainter {
  GpuRoomPainter({required this.renderer, required this.cam, required this.pixel, this.ambient = .36, this.extra, this.onMissed});

  /// Triangles that change every frame (the status solids), made when
  /// painting.
  final Float32List? Function()? extra;

  final GpuRoomRenderer renderer;
  final RoomCamera cam;
  final double pixel;
  final double ambient;
  final VoidCallback? onMissed;

  static final _raw = Paint()
    ..isAntiAlias = false
    ..filterQuality = FilterQuality.none;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final k = pixel > 0 ? 1 / pixel : 1.0;
    final w = (size.width * k).ceil().clamp(1, 4096), h = (size.height * k).ceil().clamp(1, 4096);
    final ui.Image? image = renderer.render(w, h, cam, size, ambient: ambient, extra: extra?.call());
    if (image == null) {
      onMissed?.call();
      return;
    }
    try {
      canvas.drawImageRect(image, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Offset.zero & size, _raw);
    } finally {
      image.dispose();
    }
  }

  @override
  bool shouldRepaint(GpuRoomPainter old) => true;
}
