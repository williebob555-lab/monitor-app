// Lighting review (docs/OBJECT-RULES.md): a music corner lit by a lamp
// and a screen, a trombone resting bell-down on its stand, from four sides and close up, drawn by the room's own
// painter. Glints on metal and glass, light pools, banding. For looking at,
// not a check. Skipped unless LIGHT_SHOT is set to a folder:
//
//   LIGHT_SHOT=/tmp/light flutter test test/light_shot_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';
import 'package:monitor_lite/src/room/solid_art.dart';

void main() {
  final out = Platform.environment['LIGHT_SHOT'];
  testWidgets('a lit music corner', skip: out == null, (tester) async {
    pixelGrade = Platform.environment['PIXEL_GRADE'] != '0';
    await tester.runAsync(Textures.loadAll);
    await tester.runAsync(Textures.loadShapeFaces);
    final lib = ShapeLibrary({
      ...builtinShapes,
      for (final f in ['assets/shapes/equipment.json', 'assets/shapes/library.json']) for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
    });
    RoomObject o(String id, String shape, double a, double b, {double rot = 0, String? on}) {
      final d = lib.forObject(shape, shape);
      return RoomObject(id: id, kind: d.kind, name: d.name, shape: shape, a: a, b: b, rot: rot, on: on, w: d.size.$1, d: d.size.$2, h: d.size.$3);
    }

    final room = Room(id: 'music', name: 'Music', floor: 'planks-oak', wallLeft: 'paint-warm', wallRight: 'acoustic-foam', left: 2600, right: 2400)
      ..shapes = lib
      ..objects.addAll([
        o('amp', 'fender-rumble-40-v3', 700, 400),
        o('bass-stand', 'bass-floor-stand', 1500, 600),
        o('bass', 'schecter-stiletto-studio-5', 1500, 600, on: 'bass-stand'),
        o('pedal', 'line-6-pod-go', 1300, 1500),
        o('mic-stand', 'tripod-mic-stand', 500, 1500),
        o('mic', 'xlr-handheld-reference', 500, 1500, on: 'mic-stand'),
        o('euphonium', 'brass-euphonium', 2100, 1300),
        o('lamp', 'lamp', 1000, 1000),
        o('monitor-l', 'krk-rokit-5-g4', 2200, 500, rot: 330),
        o('trombone-stand', 'trombone-stand', 1000, 2000, rot: 20),
        o('trombone', 'brass-tenor-trombone', 1000, 2000, rot: 20, on: 'trombone-stand'),
      ]);
    final dpr = double.tryParse(Platform.environment['LIGHT_DPR'] ?? '') ?? 2.0;
    const w = 700.0, h = 600.0;
    tester.view.physicalSize = Size(w * dpr, h * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final live = RoomLive(level: (_) => Level.ok, value: (_, _) => null, name: (id) => id);
    final whole = roomViewpoint(room, w, h);
    Directory(out!).createSync(recursive: true);
    for (final (name, cam) in [
      ('1-room', whole),
      ('0-zoomed-out', whole.withZoom(whole.zoom * .55)),
      ('2-turned', RoomCamera(target: whole.target, yaw: whole.yaw + 35, pitch: whole.pitch, zoom: whole.zoom)),
      ('3-close-bass', RoomCamera(target: (1450, 800, 500), yaw: whole.yaw, pitch: whole.pitch, zoom: whole.zoom * 3)),
      ('4-close-brass', RoomCamera(target: (2050, 1300, 300), yaw: whole.yaw - 20, pitch: whole.pitch, zoom: whole.zoom * 3)),
      ('6-close-trombone', RoomCamera(target: (1000, 2000, 500), yaw: whole.yaw + 10, pitch: whole.pitch, zoom: whole.zoom * 2.5)),
      ('5-close-stand', RoomCamera(target: (550, 1400, 700), yaw: whole.yaw + 20, pitch: whole.pitch, zoom: whole.zoom * 2.5)),
    ]) {
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
          key: key,
          child: Directionality(
              textDirection: TextDirection.ltr,
              child: CustomPaint(
                  size: const Size(w, h),
                  painter: RoomPainter(room: room, cam: cam, live: live, panels: const {}, editing: false, tags: false, dpr: dpr, pixel: RoomPainter.pixelFor(const Size(w, h)))))));
      await tester.pump();
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: dpr);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });
}
