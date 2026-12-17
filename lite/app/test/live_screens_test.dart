import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/scene.dart';

// On the GPU the room is drawn by shaders and the painter only goes over
// it; a linked monitor's live summary must still be on its glass
// (Wilson's step 4: "screens").
void main() {
  Future<int> inked(WidgetTester tester, Room room, RoomLive live) async {
    const w = 600.0, h = 500.0;
    final v = roomViewpoint(room, w, h);
    final cam = RoomCamera(target: (1000, 1000, 900), yaw: v.yaw, pitch: v.pitch, zoom: v.zoom * 2);
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: Directionality(
            textDirection: TextDirection.ltr,
            child: CustomPaint(
                size: const Size(w, h),
                painter: RoomPainter(drawScene: false, room: room, cam: cam, live: live, panels: const {}, editing: false, tags: false, dpr: 1, pixel: 2)))));
    await tester.pump();
    var n = 0;
    await tester.runAsync(() async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage();
      final bytes = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      for (var i = 3; i < bytes.lengthInBytes; i += 4) {
        if (bytes.getUint8(i) > 0) n++;
      }
    });
    return n;
  }

  Room roomWith(List<RoomObject> things) => Room(id: 'r', name: 'R', left: 3000, right: 3000, height: 2500)..objects.addAll(things);
  RoomObject screen({String? shows}) => RoomObject(id: 'screen', kind: 'monitor', name: 'Screen', a: 1000, b: 1000, w: 610, d: 180, h: 420, shows: shows);
  final live = RoomLive(level: (_) => Level.ok, value: (id, key) => {'cpu.pct': 40.0, 'mem.pct': 60.0, 'disk.pct': 95.0}[key], name: (id) => 'alpha');

  testWidgets('a linked monitor shows its computer live over the GPU picture; an unlinked one and one hidden behind a cupboard draw nothing', (tester) async {
    expect(await inked(tester, roomWith([screen(shows: 'alpha')]), live), greaterThan(500));
    expect(await inked(tester, roomWith([screen()]), live), 0);
    final cupboard = RoomObject(id: 'cupboard', kind: 'cabinet', name: 'Cupboard', a: 1000, b: 1000, w: 900, d: 900, h: 1800);
    expect(await inked(tester, roomWith([screen(shows: 'alpha'), cupboard]), live), 0);
  });
}
