// Benchmark assembly review (docs/MODELING-STANDARD.md): Wilson's Tecmojo
// 16U frame empty, then with a shelf and the MOTU 828, drawn by the room's
// own painter from the views the standard asks for. For looking at, not a
// check. Skipped unless RACK_SHOT is set to a folder:
//
//   RACK_SHOT=/tmp/rack flutter test test/rack_shot_test.dart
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
  final out = Platform.environment['RACK_SHOT'];
  testWidgets('the Tecmojo benchmark assembly', skip: out == null, (tester) async {
    pixelGrade = Platform.environment['PIXEL_GRADE'] != '0';
    await tester.runAsync(Textures.loadAll);
    await tester.runAsync(Textures.loadShapeFaces);
    final lib = ShapeLibrary({
      ...builtinShapes,
      for (final f in ['assets/shapes/equipment.json', 'assets/shapes/library.json']) for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
    });
    final frame = lib.shapes['tecmojo-11120102-16u']!;
    RoomObject rack(List<RackSlot> slots) => RoomObject(
        id: 'rack', kind: 'rack', name: 'Rack', shape: frame.id, a: 1200, b: 600, w: frame.size.$1, d: frame.size.$2, h: frame.size.$3, units: 16, slots: slots);
    const dpr = 2.0, w = 700.0, h = 600.0;
    tester.view.physicalSize = const Size(w * dpr, h * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final live = RoomLive(level: (_) => Level.ok, value: (_, _) => null, name: (id) => id);
    Directory(out!).createSync(recursive: true);
    final yawArg = Platform.environment['RACK_YAW'];
    for (final (setName, slots) in [
      ('empty', <RackSlot>[]),
      ('loaded', [
        RackSlot(u: (5, 5), name: 'Shelf', product: 'tecmojo-11120102-shelf'),
        RackSlot(u: (10, 10), name: 'MOTU 828 (2024)', product: 'motu-828-2024'),
      ]),
    ]) {
      final room = Room(id: 'r', name: 'Rack', floor: 'planks-oak', wallLeft: 'paint-warm', wallRight: 'paint-warm', left: 2400, right: 2400)
        ..shapes = lib
        ..objects.add(rack(slots));
      final whole = roomViewpoint(room, w, h);
      final u10 = 0.4 + 9 * 44.45 + 22;
      for (final (name, cam) in [
        ('1-room', RoomCamera(target: (1200, 600, 360), yaw: whole.yaw, pitch: whole.pitch, zoom: whole.zoom * 1.6)),
        ('2-front', RoomCamera(target: (1200, 600, 360), yaw: 270, pitch: 0, zoom: .8)),
        ('3-screws', RoomCamera(target: (1200 - 232, 860, u10), yaw: 270, pitch: 0, zoom: 7)),
        ('4-side', RoomCamera(target: (1200, 600, 360), yaw: 180, pitch: 0, zoom: .8)),
        ('5-side-close', RoomCamera(target: (1200, 840, u10), yaw: 180, pitch: 0, zoom: 5)),
        ('6-rear', RoomCamera(target: (1200, 600, 360), yaw: 90, pitch: 15, zoom: .8)),
        ('7-angle-close', RoomCamera(target: (1200 - 180, 860, u10 - 60), yaw: 235, pitch: 20, zoom: 3)),
        ('9-shelf', RoomCamera(target: (1200, 650, 0.4 + 4 * 44.45), yaw: 225, pitch: 30, zoom: 2)),
        if (yawArg != null) ('8-custom', RoomCamera(target: (1200, 600, 360), yaw: double.parse(yawArg), pitch: 25, zoom: 1)),
      ]) {
        final key = GlobalKey();
        await tester.pumpWidget(RepaintBoundary(
            key: key,
            child: Directionality(
                textDirection: TextDirection.ltr,
                child: CustomPaint(
                    size: const Size(w, h),
                    painter: RoomPainter(room: room, cam: cam, live: live, panels: const {}, editing: false, tags: false, shell: name == '1-room', dpr: dpr, pixel: RoomPainter.pixelFor(const Size(w, h), close: Platform.environment['RACK_CLOSE'] == '1' && name != '1-room'))))));
        await tester.pump();
        await tester.runAsync(() async {
          final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final img = await b.toImage(pixelRatio: dpr);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$out/$setName-$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
    }
  });
}
