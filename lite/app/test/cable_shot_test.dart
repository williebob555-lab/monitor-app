// Pictures of cables in a music corner, drawn by the room's own painter,
// for looking at them (not a check). Skipped unless CABLE_SHOT is set:
//
//   CABLE_SHOT=/tmp/cables.png flutter test test/cable_shot_test.dart
//
// Writes the corner at room distance and a close-up (-close.png). The
// short cable is drawn red: too short for its route.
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
  final out = Platform.environment['CABLE_SHOT'];
  testWidgets('music corner cables', skip: out == null, (tester) async {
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
        o('monitor-l', 'm-audio-bx5a', 2200, 500, rot: 330),
      ]);
    plugCable(room, RoomCableDecl(id: 'bass-pod', from: const CableEnd('bass', 'out'), to: const CableEnd('pedal', 'guitar-in'), via: 'audio', length: 3000, lengthSrc: 'nominal'));
    plugCable(room, RoomCableDecl(id: 'pod-amp', from: const CableEnd('pedal', 'amp-out'), to: const CableEnd('amp', 'input'), via: 'audio', length: 3000, lengthSrc: 'nominal'));
    plugCable(room, RoomCableDecl(id: 'pod-monitor', from: const CableEnd('pedal', 'main-out-l'), to: const CableEnd('monitor-l', 'input'), via: 'audio', length: 900, lengthSrc: 'measured'));
    final cables = roomCables(room, const []);
    for (final c in cables) {
      // ignore: avoid_print
      print('${c.id}: ${c.route!.length.round()} mm ${c.route!.lengthSrc}, short by ${c.route!.shortBy.round()} mm');
    }
    const dpr = 2.0, w = 900.0, h = 700.0;
    tester.view.physicalSize = const Size(w * dpr, h * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final live = RoomLive(level: (_) => Level.ok, value: (_, _) => null, name: (id) => id);
    final whole = roomViewpoint(room, w, h);
    for (final (name, cam) in [
      ('', whole),
      ('-close', RoomCamera(target: (1200, 1100, 300), yaw: whole.yaw, pitch: whole.pitch, zoom: whole.zoom * 2.6)),
      // Each plug up close, from more than one side.
      for (final (what, at) in [('amp', (869.0, 299.0, 400.0)), ('pod', (1250.0, 1385.0, 40.0)), ('bass', (1369.0, 600.0, 130.0))])
        for (final (side, turn) in [('a', 0.0), ('b', 50.0), ('c', -50.0)])
          ('-$what-$side', RoomCamera(target: at, yaw: whole.yaw + turn, pitch: whole.pitch, zoom: whole.zoom * 6)),
    ]) {
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
          key: key,
          child: Directionality(
              textDirection: TextDirection.ltr,
              child: CustomPaint(
                  size: const Size(w, h),
                  painter: RoomPainter(room: room, cam: cam, live: live, panels: const {}, cables: cables, editing: true, tags: false, dpr: dpr, pixel: RoomPainter.pixelFor(const Size(w, h)))))));
      await tester.pump();
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: dpr);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File(out!.replaceFirst('.png', '$name.png')).writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });
}
