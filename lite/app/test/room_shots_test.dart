// Screenshots of the room view from a real Monitor folder, for reviewing
// the look (not a check). Skipped unless ROOM_SHOTS is set:
//
//   ROOM_SHOTS=/path/to/Monitor ROOM_SHOTS_OUT=/tmp/shots flutter test test/room_shots_test.dart
//
// Optional ROOM_SHOTS_SIZE=WxH (logical px, default 412x915, a phone) and
// ROOM_SHOTS_DPR (default 2.625).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_lite/src/desk/desktop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/main.dart';
import 'package:monitor_lite/src/host.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/room_page.dart';
import 'package:monitor_lite/src/room/shapes.dart';
import 'package:monitor_lite/src/state.dart';
import 'package:monitor_lite/src/theme.dart';

class _Host extends Fake implements LocalHost {
  _Host(this.folder);
  @override
  final String folder;
  @override
  String get id => Platform.environment['ROOM_SHOTS_ME'] ?? 'shots';
}

void main() {
  final src = Platform.environment['ROOM_SHOTS'];
  final out = Platform.environment['ROOM_SHOTS_OUT'] ?? '${Directory.systemTemp.path}/room-shots';
  final sz = (Platform.environment['ROOM_SHOTS_SIZE'] ?? '412x915').split('x').map(double.parse).toList();
  final dpr = double.parse(Platform.environment['ROOM_SHOTS_DPR'] ?? '2.625');

  testWidgets('room view screenshots', (tester) async {
    await tester.runAsync(() async {
      final inter = FontLoader('Inter');
      for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
        inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
      }
      await inter.load();
      for (final (family, asset) in const [
        ('MonitorPixel3x5', 'assets/fonts/MonitorPixel3x5.ttf'),
        ('MonitorPixel5x7', 'assets/fonts/MonitorPixel5x7.ttf'),
        ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
      ]) {
        await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
      }
    });
    tester.view.physicalSize = Size(sz[0] * dpr, sz[1] * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);

    // Work on a copy so nothing is written into the real folder.
    final root = Directory.systemTemp.createTempSync('room-shots');
    addTearDown(() => root.deleteSync(recursive: true));
    _copyRoomInputs(Directory(src!), root);
    final st = AppState(_Host(root.path));
    addTearDown(st.dispose);
    final f = SyncFolder(root.path);
    st.reports = f.readReports();
    st.things = f.readThings();
    final newest = st.reports.values.map((r) => r.time).reduce((a, b) => a.isAfter(b) ? a : b);
    st.assessment = assess(st.reports, myId: 'shots', now: newest.add(const Duration(seconds: 30)));
    await tester.runAsync(Textures.loadAll);
    // The catalog (bundled sets and the folder's own shapes), so modelled
    // things are drawn as themselves from the first picture.
    await tester.runAsync(() => loadShapes(root.path, 'shots'));

    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: key, child: MonitorApp(st)));
    await tester.pump();
    // The app opens on the desktop; these pictures are of the room.
    await tester.pumpAndSettle();
    if (find.byType(RetroDesk).evaluate().isNotEmpty) await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    Directory(out).createSync(recursive: true);

    Future<void> shot(String name) async {
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: dpr);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    RoomPageState page() => tester.state<RoomPageState>(find.byType(RoomPage));
    Offset at(P3 p) {
      final (x, y, _) = page().cam!.project(p);
      final size = tester.getSize(find.byKey(RoomPage.sceneKey));
      return tester.getTopLeft(find.byKey(RoomPage.sceneKey)) + Offset(size.width / 2 + x, size.height / 2 + y);
    }

    // Panel art loads from files in the background.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
    }
    await shot('1-room');
    final room = page().room;
    for (final rackId in ['rack-left', 'rack-right']) {
      final rack = room.object(rackId);
      if (rack == null) continue;
      await tester.tapAt(at((rack.a + rack.front.$1 * rack.d / 2, rack.b + rack.front.$2 * rack.d / 2, rack.h * 0.5)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: dpr);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$out/2-$rackId-mid-glide.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
      await shot('3-$rackId');
      for (final (i, slot) in rack.slots.indexed) {
        final q = slotQuad(room, rack, slot)!;
        await tester.tapAt(at((q.map((p) => p.$1).reduce((a, b) => a + b) / 4, q.map((p) => p.$2).reduce((a, b) => a + b) / 4, q.map((p) => p.$3).reduce((a, b) => a + b) / 4)));
        await shot('4-$rackId-slot-${i + 1}');
        page().back();
        await tester.pumpAndSettle();
      }
      page().back();
      await tester.pumpAndSettle();
    }
    final mon = room.objects.where((o) => o.kind == 'monitor').firstOrNull;
    if (mon != null) {
      final screen = boxesOf(room, mon).firstWhere((b) => b.part == 'screen');
      await tester.tapAt(at(screen.centre));
      await shot('5-monitor');
      await tester.tapAt(at(screen.centre));
      await shot('6-screen');
      page().back();
      page().back();
      await tester.pumpAndSettle();
    }
    for (final (i, poster) in room.objects.where((o) => o.kind == 'poster').indexed) {
      await tester.tapAt(at(boxesOf(room, poster).first.centre));
      await shot('6-poster-${i + 1}');
      page().back();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('Edit the room'));
    await shot('7-edit-corner');
    // Decorate: brick on the left wall, foam on the right, dark planks.
    page()
      ..room.wallLeft = 'brick'
      ..room.wallRight = 'acoustic-foam'
      ..room.floor = 'planks-dark';
    await tester.runAsync(Textures.loadAll);
    page().save(); // a copy of the folder: saving here is harmless
    await tester.pump();
    await shot('8-decorated');
    final (floor, lw, _) = roomShell(page().room);
    final wallMid = lw.corners.fold<P3>((0, 0, 0), (a, p) => (a.$1 + p.$1 / 4, a.$2 + p.$2 / 4, a.$3 + p.$3 / 4));
    await tester.tapAt(at(wallMid));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await shot('9-wall-finishes');
    Navigator.of(tester.element(find.byType(RoomPage))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Floor plan'));
    await shot('10-edit-plan');
    // A project space with equipment from the bundled set, and the
    // shape preview.
    await tester.tap(find.byTooltip('Corner view'));
    await tester.pumpAndSettle();
    final cat = (await tester.runAsync(() => loadShapes(root.path, 'shots')))!;
    await page().newSpace(name: 'Workbench');
    await tester.pumpAndSettle();
    final bench = cat.library['table']!;
    page().addShape(bench);
    final t = page().room.objects.last..a = 1200..b = 400;
    var x = t.a - 520;
    for (final id in ['synology-ds224plus', 'apple-mac-mini-m4', 'tp-link-tl-sg108', 'yamaha-hs5', 'motu-m2', 'logitech-mx-keys-s', 'dell-u2723qe', 'lamp']) {
      final d = cat.library[id];
      if (d == null) continue;
      page().addShape(d);
      final o = page().room.objects.last
        ..on = t.id
        ..a = x + d.size.$1 / 2
        ..b = t.b + (id == 'dell-u2723qe' ? -120 : 60);
      x += d.size.$1 + 20;
      if (x > t.a + 560) x = t.a - 520;
      o.guess = false;
    }
    page().save();
    await tester.tap(find.byTooltip('Done'));
    await tester.pumpAndSettle();
    await shot('11-project-space');
    await tester.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: ShapePage(shape: cat.library['yamaha-hs5'], root: root.path, me: 'shots'))));
    await shot('12-shape-preview');
  }, skip: src == null);
}

// Input for viewing the room is JSON and panel PNGs. Ignore telemetry spools,
// history, and temporary files that may disappear while Syncthing writes.
void _copyRoomInputs(Directory source, Directory target) {
  target.createSync(recursive: true);
  for (final entry in source.listSync(followLinks: false)) {
    final name = entry.uri.pathSegments.where((part) => part.isNotEmpty).last;
    final to = '${target.path}/$name';
    if (entry is Directory && !const {'history', 'watch', 'requests', 'results'}.contains(name)) {
      _copyRoomInputs(entry, Directory(to));
    } else if (entry is File && (name.endsWith('.json') || name.endsWith('.png'))) {
      entry.copySync(to);
    }
  }
}
