// The reality review (docs/OBJECT-RULES.md): every model in the catalog,
// alone, from the front, both sides, the back, above and below, drawn by
// the room's own painter (from below without the floor, which would hide
// it). For looking at, not a check. Skipped unless
// REVIEW_SHOT is set to a folder:
//
//   REVIEW_SHOT=/tmp/review flutter test test/review_shot_test.dart
//
// Optional REVIEW_ONLY=id1,id2 limits it to those models.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';

void main() {
  final out = Platform.environment['REVIEW_SHOT'];
  final only = Platform.environment['REVIEW_ONLY']?.split(',').toSet();
  testWidgets('every model from six sides', skip: out == null, (tester) async {
    await tester.runAsync(Textures.loadAll);
    await tester.runAsync(Textures.loadShapeFaces);
    final lib = ShapeLibrary({
      ...builtinShapes,
      for (final f in ['assets/shapes/equipment.json', 'assets/shapes/library.json']) for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
    });
    const dpr = 1.0, w = 360.0, h = 360.0;
    tester.view.physicalSize = const Size(w * dpr, h * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final live = RoomLive(level: (_) => Level.ok, value: (_, _) => null, name: (id) => id);
    Directory(out!).createSync(recursive: true);
    for (final def in lib.shapes.values) {
      if (only != null && !only.contains(def.id)) continue;
      final room = Room(id: 'review', name: 'Review', layout: 'open', left: 4000, right: 4000)..shapes = lib;
      final o = RoomObject(id: 'it', kind: def.kind, name: def.name, shape: def.id, a: 2000, b: 2000, w: def.size.$1, d: def.size.$2, h: def.size.$3);
      room.objects.add(o);
      final front = objectViewpoint(room, o, w, h).yaw;
      for (final (name, yaw, pitch) in [
        ('1-front', front, 12.0),
        ('2-right', front + 90, 12.0),
        ('3-back', front + 180, 12.0),
        ('4-left', front + 270, 12.0),
        ('5-above', front + 30, 80.0),
        ('6-below', front + 30, -35.0),
      ]) {
        final cam = objectViewpointFrom(room, o, w, h, yaw: yaw, pitch: pitch);
        final key = GlobalKey();
        await tester.pumpWidget(RepaintBoundary(
            key: key,
            child: Directionality(
                textDirection: TextDirection.ltr,
                child: CustomPaint(
                    size: const Size(w, h),
                    painter: RoomPainter(room: room, cam: cam, live: live, panels: const {}, editing: false, tags: false, thumb: pitch < 0, dpr: dpr, pixel: RoomPainter.pixelFor(const Size(w, h)))))));
        await tester.pump();
        await tester.runAsync(() async {
          final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final img = await b.toImage(pixelRatio: dpr);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$out/${def.id}--$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
    }
  });
}
