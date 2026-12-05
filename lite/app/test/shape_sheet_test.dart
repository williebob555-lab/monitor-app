// A contact sheet of every shape the app ships (built-in, equipment sets,
// modelled), drawn by the room view's own painter, for looking at them
// (not a check). Skipped unless SHAPE_SHEET is set:
//
//   SHAPE_SHEET=/tmp/sheet.png flutter test test/shape_sheet_test.dart
//   SHAPE_SHEET=/tmp/pod-go.png SHAPE_SHEET_IDS=line-6-pod-go flutter test test/shape_sheet_test.dart
//
// Posters and the cabinet are shown with made-up containers (running,
// stopped, failing) so their states are visible.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';

void main() {
  final out = Platform.environment['SHAPE_SHEET'];
  final selected = Platform.environment['SHAPE_SHEET_IDS']?.split(',').toSet();
  final topDown = Platform.environment['SHAPE_SHEET_TOP'] == '1';
  final sideOn = Platform.environment['SHAPE_SHEET_SIDE'] == '1';
  final yaw = double.tryParse(Platform.environment['SHAPE_SHEET_YAW'] ?? '');
  final pitch = double.tryParse(Platform.environment['SHAPE_SHEET_PITCH'] ?? '');
  final detail = Platform.environment['SHAPE_SHEET_DETAIL'] == '1';
  final trialFolder = Platform.environment['SHAPE_SHEET_FROM'];
  testWidgets('shape contact sheet', skip: out == null, (tester) async {
    final loader = FontLoader('Inter');
    for (final w in ['Regular']) {
      loader.addFont(rootBundle.load('assets/fonts/Inter-$w.ttf'));
    }
    await tester.runAsync(loader.load);
    await tester.runAsync(Textures.loadAll);
    await tester.runAsync(Textures.loadShapeFaces);
    final shapes = <ShapeDef>[
      if (trialFolder != null)
        for (final file in Directory(trialFolder).listSync().whereType<File>().where((f) => f.path.endsWith('.json')))
          ...parseShapeSet(jsonDecode(file.readAsStringSync())).$1,
      ...builtinShapes.values.where((s) => !const {'door', 'window'}.contains(s.id)),
      for (final f in ['assets/shapes/equipment.json', 'assets/shapes/library.json']) ...parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1,
    ].where((shape) => selected == null || selected.contains(shape.id)).toList();
    if (selected != null) expect(shapes.map((s) => s.id), unorderedEquals(selected));
    final cols = selected == null ? 6 : shapes.length.clamp(1, 3);
    final cw = selected == null ? 260.0 : (detail ? 350.0 : 460.0);
    final ch = selected == null ? 250.0 : (detail ? 560.0 : 380.0);
    final rows = (shapes.length / cols).ceil();
    const dpr = 2.0;
    tester.view.physicalSize = Size(cols * cw * dpr, rows * ch * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final levels = {'c1': Level.ok, 'c2': Level.ok, 'c3': Level.inactive, 'c4': Level.fault, 'c5': Level.ok, 'c6': Level.warn, 'files': Level.ok};
    final live = RoomLive(
      level: (id) => levels[id],
      value: (id, key) => id == 'files' && key == 'ct.cpu' ? 12.0 : null,
      name: (id) => id == 'host' ? 'beta' : id,
      services: (id) => id == 'host' ? ['c1', 'c2', 'c3', 'c4', 'c5', 'c6'] : const [],
    );
    Widget cell(ShapeDef s) {
      const pad = 200.0;
      final room = Room(id: 'p', name: 'p', layout: 'open', left: s.size.$1 + 2 * pad, right: s.size.$2 + 2 * pad, height: s.size.$3 + pad)
        ..shapes = ShapeLibrary({s.id: s})
        ..objects.add(RoomObject(
            id: 'it', kind: s.kind, name: s.name, a: s.size.$1 / 2 + pad, b: s.size.$2 / 2 + pad, w: s.size.$1, d: s.size.$2, h: s.size.$3, shape: s.id,
            observes: s.kind == 'poster' ? 'host' : (s.kind == 'file-cabinet' ? 'files' : 'dev')));
      final flat = s.size.$3 < s.size.$2 / 2;
      final cam = objectViewpointFrom(
        room, room.objects.single, cw, ch - 40,
        yaw: yaw ?? (sideOn ? 338 : (topDown ? 270 : (selected != null && flat ? 292 : 240))),
        pitch: pitch ?? (sideOn ? 14 : (topDown ? 90 : (selected != null && flat ? 53 : 22))),
      );
      return SizedBox(
        width: cw,
        height: ch,
        child: Column(children: [
          ClipRect(child: CustomPaint(size: Size(cw, ch - 40), painter: RoomPainter(room: room, cam: cam, live: live, panels: const {}, tags: false, shell: cam.pitch >= 0, dpr: dpr, openAll: true))),
          Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Inter', fontSize: 12, color: Color(0xffd8dde3))),
          Text('${s.size.$1.round()} x ${s.size.$2.round()} x ${s.size.$3.round()} mm · ${s.basis}',
              style: TextStyle(fontFamily: 'Inter', fontSize: 10, color: s.basis == 'spec' || s.basis == 'measured' ? const Color(0xff7fd18b) : const Color(0xffe0b060))),
        ]),
      );
    }

    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: Directionality(
            textDirection: TextDirection.ltr,
            child: Container(color: px('grey', 1), child: Wrap(children: [for (final s in shapes) cell(s)])))));
    await tester.pump();
    await tester.runAsync(() async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: dpr);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File(out!).writeAsBytesSync(png!.buffer.asUint8List());
    });
  });

  testWidgets('cozy room picture', skip: out == null || selected != null, (tester) async {
    final loader = FontLoader('Inter')..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'));
    await tester.runAsync(loader.load);
    await tester.runAsync(Textures.loadAll);
    await tester.runAsync(Textures.loadShapeFaces);
    final lib = ShapeLibrary({
      ...builtinShapes,
      for (final f in ['assets/shapes/equipment.json', 'assets/shapes/library.json']) for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
    });
    RoomObject o(String id, String shape, double a, double b, {double rot = 0, double z = 0, String? on, String? observes}) {
      final d = lib.forObject(shape, shape);
      return RoomObject(id: id, kind: d.kind, name: d.name, shape: shape, a: a, b: b, z: z, rot: rot, on: on, observes: observes, w: d.size.$1, d: d.size.$2, h: d.size.$3);
    }

    final room = Room(id: 'cozy', name: 'Cozy', floor: 'checker', wallLeft: 'stripes', wallRight: 'paint-blue', left: 4200, right: 4200)
      ..shapes = lib
      ..objects.addAll([
        o('desk', 'corner-desk', 800, 800),
        o('rug', 'rug-diamond', 2200, 2000, rot: 45),
        o('chair', 'office-chair', 1300, 1300, rot: 225),
        o('rack', 'rack', 2400, 320),
        o('nas', 'synology-ds1522plus', 2400, 320, on: 'rack'),
        o('bed', 'bed-single', 520, 3000, rot: 90),
        o('shelf', 'bookshelf-full', 3400, 170),
        o('plant', 'floor-plant', 3900, 300),
        o('beanbag', 'beanbag', 2600, 2700),
        o('plush', 'blob-plush', 2600, 2700, on: 'beanbag'),
        o('mon', 'dell-u2723qe', 650, 260, rot: 20, on: 'desk'),
        o('mon2', 'dell-u2723qe', 260, 650, rot: 70, on: 'desk'),
        o('lamp', 'desk-lamp-arm', 1350, 300, on: 'desk'),
        o('mug', 'mug', 1150, 450, on: 'desk'),
        o('cactus', 'cactus', 300, 1350, rot: 90, on: 'desk'),
        o('phones', 'headphones-stand', 420, 1100, rot: 90, on: 'desk'),
        o('poster', 'poster', 1800, 10, z: 1150, observes: 'host'),
        o('pic', 'framed-picture', 15, 2000, rot: 90, z: 1300),
        o('clock', 'wall-clock', 900, 20, z: 1700),
        o('cab', 'file-cabinet', 310, 2000, rot: 90, observes: 'files'),
        o('tripod', 'tripod-camera', 3300, 1500, rot: 225),
        o('table', 'side-table', 1500, 2900),
        o('bin', 'bin', 1700, 400),
      ]);
    const dpr = 2.0, w = 900.0, h = 700.0;
    tester.view.physicalSize = const Size(w * dpr, h * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final levels = {'c3': Level.inactive, 'c4': Level.fault};
    final live = RoomLive(
      level: (id) => levels[id] ?? Level.ok,
      value: (id, key) => id == 'files' && key == 'ct.cpu' ? 12.0 : null,
      name: (id) => id == 'host' ? 'beta' : id,
      services: (id) => id == 'host' ? ['c1', 'c2', 'c3', 'c4', 'c5'] : const [],
    );
    final cam = roomViewpoint(room, w, h);
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: Directionality(
            textDirection: TextDirection.ltr,
            child: CustomPaint(size: const Size(w, h), painter: RoomPainter(room: room, cam: cam, live: live, panels: const {}, tags: false, dpr: dpr, pixel: RoomPainter.pixelFor(const Size(w, h)))))));
    await tester.pump();
    await tester.runAsync(() async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: dpr);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File(out!.replaceFirst('.png', '-room.png')).writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
