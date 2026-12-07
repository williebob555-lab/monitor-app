// Review shots of Wilson's corner desk set: the desk, its corner riser
// with the GeeekPi 9 in monitor inset in the diagonal face, and a Tecmojo
// enclosure (with its rack) at each end, drawn by the room's own painter.
// For looking at, not a check. Skipped unless DESK_SHOT is set to a folder:
//
//   DESK_SHOT=/tmp/desk flutter test test/desk_shot_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';
import 'package:monitor_lite/src/room/solid_art.dart';

void main() {
  final out = Platform.environment['DESK_SHOT'];
  testWidgets('the corner desk set', skip: out == null, (tester) async {
    pixelGrade = Platform.environment['PIXEL_GRADE'] != '0';
    await tester.runAsync(Textures.loadAll);
    await tester.runAsync(Textures.loadShapeFaces);
    final lib = ShapeLibrary({
      ...builtinShapes,
      for (final f in ['assets/shapes/equipment.json', 'assets/shapes/library.json']) for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
    });
    RoomObject put(String id, String shape, double a, double b, {double z = 0, double rot = 0, bool withMonitor = true}) {
      final s = lib.shapes[shape]!;
      return RoomObject(id: id, kind: s.kind, name: s.name, shape: shape, a: a, b: b, z: z, rot: rot, w: s.size.$1, d: s.size.$2, h: s.size.$3);
    }

    final desk = lib.shapes['wilson-corner-desk']!;
    final riser = lib.shapes['wilson-desk-corner-riser']!;
    final box = lib.shapes['wilson-tecmojo-enclosure']!;
    final rack = lib.shapes['tecmojo-11120102-16u']!;
    final (dw, dd) = (desk.size.$1, desk.size.$2);
    final deskTop = 762.0;
    // Shape (x, y) to room (a, b) at rot 0: a = a0 - x, b = b0 + y.
    final (da, db) = (dw / 2, dd / 2);
    // The riser's own centre sits at desk (568.25, -319): see make_desk.py.
    final (ra, rb) = (da - 568.25, db - 319);
    final inset = (riser.extra['x-inset'] as List).first as Map;
    final at = (inset['at'] as List).cast<num>();
    final mid = (ra - at[0], rb + at[1]);
    final f = math.sqrt1_2;
    const plateBack = 34.5 / 2 - 2.4;
    final monitor = put('monitor', 'geeekpi-dp-0100', mid.$1 - f * plateBack, mid.$2 - f * plateBack, z: deskTop + at[2] - 66, rot: 45);
    final (ew, ed) = (box.size.$1, box.size.$2);
    final leftBox = (da + dw / 2 + ew / 2, ed / 2);
    final rightBox = (ed / 2, dd + ew / 2);
    final room = Room(id: 'r', name: 'Desk', floor: 'carpet-grey', wallLeft: 'paint-blue', wallRight: 'paint-blue', left: 3600, right: 3200)
      ..shapes = lib
      ..objects.addAll([
        put('desk', desk.id, da, db),
        put('riser', riser.id, ra, rb, z: deskTop),
        monitor,
        put('enclosure-left', box.id, leftBox.$1, leftBox.$2),
        put('rack-left', rack.id, leftBox.$1, leftBox.$2 + 19 / 2, z: 19),
        put('enclosure-right', box.id, rightBox.$1, rightBox.$2, rot: 90),
        put('rack-right', rack.id, rightBox.$1 + 19 / 2, rightBox.$2, z: 19, rot: 90),
        // His two octagonal acoustic panels, high on the back wall.
        put('panel-left', 'wilson-acoustic-panel-octagon', 2700, 35, z: 1350),
        put('panel-right', 'wilson-acoustic-panel-octagon', 1250, 35, z: 1350),
      ]);
    const dpr = 2.0, w = 700.0, h = 600.0;
    tester.view.physicalSize = const Size(w * dpr, h * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final live = RoomLive(level: (_) => Level.ok, value: (_, _) => null, name: (id) => id);
    Directory(out!).createSync(recursive: true);
    final whole = roomViewpoint(room, w, h);
    final face = (mid.$1, mid.$2, deskTop + at[2]);
    for (final (name, cam) in [
      ('1-room', RoomCamera(target: (1500, 900, 900), yaw: whole.yaw, pitch: whole.pitch, zoom: whole.zoom * 1.1)),
      ('2-seat', RoomCamera(target: (900, 700, 600), yaw: 225, pitch: 20, zoom: .45)),
      ('3-face', RoomCamera(target: face, yaw: 225, pitch: 5, zoom: 1.6)),
      ('4-face-angle', RoomCamera(target: face, yaw: 195, pitch: 30, zoom: 1.2)),
      ('5-riser', RoomCamera(target: (ra, rb, deskTop + 100), yaw: 240, pitch: 35, zoom: .6)),
      ('6-enclosure', RoomCamera(target: (leftBox.$1, leftBox.$2, 450), yaw: 250, pitch: 15, zoom: .5)),
      ('8-panel', RoomCamera(target: (1250, 35, 1830), yaw: 250, pitch: 5, zoom: .3)),
      ('7-enclosure-right', RoomCamera(target: (rightBox.$1, rightBox.$2, 450), yaw: 200, pitch: 15, zoom: .5)),
    ]) {
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
          key: key,
          child: Directionality(
              textDirection: TextDirection.ltr,
              child: CustomPaint(
                  size: const Size(w, h),
                  painter: RoomPainter(room: room, cam: cam, live: live, panels: const {}, editing: false, tags: false, shell: name == '1-room', dpr: dpr, pixel: RoomPainter.pixelFor(const Size(w, h)))))));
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
