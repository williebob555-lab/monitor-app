// A contact sheet of every shape the app ships (built-in, equipment sets,
// modelled), drawn by the room view's own painter, for looking at them
// (not a check). Skipped unless SHAPE_SHEET is set:
//
//   SHAPE_SHEET=/tmp/sheet.png flutter test test/shape_sheet_test.dart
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
  testWidgets('shape contact sheet', skip: out == null, (tester) async {
    final loader = FontLoader('Inter');
    for (final w in ['Regular']) {
      loader.addFont(rootBundle.load('assets/fonts/Inter-$w.ttf'));
    }
    await tester.runAsync(loader.load);
    await tester.runAsync(Textures.loadAll);
    final shapes = <ShapeDef>[
      ...builtinShapes.values.where((s) => !const {'door', 'window'}.contains(s.id)),
      for (final f in ['assets/shapes/equipment.json', 'assets/shapes/library.json']) ...parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1,
    ];
    const cols = 6, cw = 260.0, ch = 250.0;
    final rows = (shapes.length / cols).ceil();
    const dpr = 2.0;
    tester.view.physicalSize = Size(cols * cw * dpr, rows * ch * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final levels = {'c1': Level.ok, 'c2': Level.ok, 'c3': Level.inactive, 'c4': Level.fault, 'c5': Level.ok, 'c6': Level.warn, 'files': Level.ok};
    final live = RoomLive(
      level: (id) => levels[id] ?? Level.ok,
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
      final cam = objectViewpointFrom(room, room.objects.single, cw, ch - 40, yaw: 240, pitch: 22);
      return SizedBox(
        width: cw,
        height: ch,
        child: Column(children: [
          ClipRect(child: CustomPaint(size: const Size(cw, ch - 40), painter: RoomPainter(room: room, cam: cam, live: live, panels: const {}, tags: false, dpr: dpr))),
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
}
