// Review renders for models built from specs (docs/MODELING.md), drawn by
// the room's own painter with their painted faces, before anyone sees
// them. Skipped unless MODEL_REVIEW names a folder written by
//
//   cd lite/core && dart run bin/model_make.dart <spec> --out <folder>
//
// and REVIEW_OUT names where the pictures go:
//
//   MODEL_REVIEW=/tmp/models REVIEW_OUT=/tmp/review flutter test test/model_review_test.dart
//
// Each model: straight on from the front and the back (wide, to crop close
// ups of ears, holes and jacks), both sides, above, below, two
// three-quarter views, and one at room distance.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/panel_art.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';

void main() {
  final dir = Platform.environment['MODEL_REVIEW'];
  final out = Platform.environment['REVIEW_OUT'];
  testWidgets('built models from every side', skip: dir == null || out == null, (tester) async {
    await tester.runAsync(Textures.loadAll);
    await tester.runAsync(Textures.loadShapeFaces);
    final built = [
      for (final f in Directory(dir!).listSync().whereType<File>().where((f) => f.path.endsWith('.json')))
        ...parseShapeSet(jsonDecode(f.readAsStringSync())).$1,
    ];
    final lib = ShapeLibrary({...builtinShapes, for (final s in built) s.id: s});
    final art = <String, PanelArt>{};
    for (final d in Directory('$dir/panels').listSync().whereType<Directory>()) {
      final a = await tester.runAsync(() => PanelArt.load(d.path));
      if (a != null) art[d.uri.pathSegments.where((s) => s.isNotEmpty).last] = a;
    }
    final live = RoomLive(level: (_) => Level.ok, value: (_, _) => null, name: (id) => id);
    Directory(out!).createSync(recursive: true);
    for (final def in built) {
      final room = Room(id: 'review', name: 'Review', layout: 'open', left: 4000, right: 4000)..shapes = lib;
      final o = RoomObject(id: 'it', kind: def.kind, name: def.name, shape: def.id, a: 2000, b: 2000, w: def.size.$1, d: def.size.$2, h: def.size.$3);
      room.objects.add(o);
      final front = objectViewpoint(room, o, 400, 400).yaw;
      for (final (name, yaw, pitch, w, h, far) in [
        ('01-front', front, 0.0, 2400.0, 320.0, 1.0),
        ('02-back', front + 180, 0.0, 2400.0, 320.0, 1.0),
        ('03-right', front + 90, 0.0, 1400.0, 320.0, 1.0),
        ('04-left', front + 270, 0.0, 1400.0, 320.0, 1.0),
        ('05-above', front, 89.0, 1000.0, 800.0, 1.0),
        ('06-below', front, -89.0, 1000.0, 800.0, 1.0),
        ('07-front-left', front - 35, 25.0, 1200.0, 700.0, 1.0),
        ('08-back-right', front + 145, 25.0, 1200.0, 700.0, 1.0),
        ('09-room-distance', front - 30, 30.0, 480.0, 300.0, 3.0),
      ]) {
        final fit = objectViewpointFrom(room, o, w, h, yaw: yaw, pitch: pitch);
        final cam = far == 1 ? fit : RoomCamera(target: fit.target, yaw: fit.yaw, pitch: fit.pitch, zoom: fit.zoom / far);
        final key = GlobalKey();
        tester.view.physicalSize = Size(w, h);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(RepaintBoundary(
            key: key,
            child: Directionality(
                textDirection: TextDirection.ltr,
                child: CustomPaint(
                    size: Size(w, h),
                    painter: RoomPainter(
                        room: room,
                        cam: cam,
                        live: live,
                        panels: const {},
                        faceArt: art,
                        editing: false,
                        tags: false,
                        thumb: pitch < 0,
                        dpr: 1,
                        pixel: name == '09-room-distance' ? RoomPainter.pixelFor(Size(w, h)) : 0)))));
        await tester.pump();
        await tester.runAsync(() async {
          final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final img = await b.toImage(pixelRatio: 1);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$out/${def.id}--$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      tester.view.reset();
    }
  });
}
