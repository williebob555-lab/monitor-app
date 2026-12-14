import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../room/scene.dart' show RoomPainter;
import 'gpu_room.dart';

/// Paints the room through [cam] with [renderer] at the art grid ([pixel]
/// logical px to an art pixel), scaled up with sharp pixels. [onMissed]
/// is called when a frame could not be drawn (a pass was turned off), so
/// the page can ask for another.
class GpuRoomPainter extends CustomPainter {
  GpuRoomPainter({required this.renderer, required this.cam, required this.pixel, this.dpr = 2, this.ambient = .36, this.extra, this.onMissed});

  /// Triangles that change every frame (the status solids), made when
  /// painting.
  final Float32List? Function()? extra;

  final GpuRoomRenderer renderer;
  final RoomCamera cam;
  final double pixel;
  final double ambient;
  final VoidCallback? onMissed;

  /// Device pixels per logical px: each art pixel is drawn as a whole
  /// number of device pixels, so none is wider than its neighbour.
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final p = RoomPainter.snapPixel(pixel, dpr);
    final k = p > 0 ? 1 / p : 1.0;
    final w = (size.width * k).ceil().clamp(1, 4096), h = (size.height * k).ceil().clamp(1, 4096);
    // The art grid covers a little more than the view; both are centred on
    // the camera's centre.
    final art = Size(w / k, h / k);
    final ui.Image? image = renderer.render(w, h, cam, art, ambient: ambient, extra: extra?.call());
    if (image == null) {
      // An upload wakes the page itself. Retrying every frame while
      // waiting for it just repeats the same failed submission.
      if (!renderer.waitingForAtlas) onMissed?.call();
      return;
    }
    try {
      final dx = (size.width - art.width) / 2, dy = (size.height - art.height) / 2;
      // Through an image shader set to nearest-neighbour, as the CPU room
      // does: phone GPUs honour a shader's filter where drawImageRect's can
      // be dropped.
      final m = Matrix4.identity()
        ..translateByDouble(dx, dy, 0, 1)
        ..scaleByDouble(1 / k, 1 / k, 1, 1);
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..isAntiAlias = false
          ..filterQuality = FilterQuality.none
          ..shader = ui.ImageShader(image, TileMode.clamp, TileMode.clamp, m.storage, filterQuality: FilterQuality.none),
      );
    } finally {
      image.dispose();
    }
  }

  @override
  bool shouldRepaint(GpuRoomPainter old) => true;
}
