// The status objects (wall thermometer, outage calendar, desk radio,
// charging dock): what they read, and that their solids are among the
// status faces both renderers draw. With STATUS_SHOT set to a folder it
// also writes review pictures from several angles, in the room from
// STATUS_ROOM (a room.json) when given:
//
//   STATUS_SHOT=/tmp/status STATUS_ROOM=/path/room.json flutter test test/status_objects_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/indicators.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';
import 'package:monitor_lite/src/room/status_objects.dart';

ShapeLibrary _lib() => ShapeLibrary({
      ...builtinShapes,
      for (final f in ['assets/shapes/equipment.json', 'assets/shapes/library.json']) for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
    });

RoomObject _put(ShapeLibrary lib, String id, String shape, double a, double b, {double z = 0, double rot = 0, String? observes}) {
  final s = lib.shapes[shape]!;
  return RoomObject(id: id, kind: s.kind, name: s.name, shape: shape, a: a, b: b, z: z, rot: rot, w: s.size.$1, d: s.size.$2, h: s.size.$3, observes: observes);
}

/// A room with two computers and the status objects, and readings for them.
(Room, RoomLive) _scene(ShapeLibrary lib, {Map<String, Map<String, Object?>>? values}) {
  final room = Room(id: 'r', name: 'R', left: 3600, right: 3600, height: 2500)
    ..shapes = lib
    ..objects.addAll([
      RoomObject(id: 'tower', kind: 'tower', name: 'Computer', a: 1300, b: 310, w: 210, d: 450, h: 460, observes: 'alpha'),
      RoomObject(id: 'laptop', kind: 'laptop', name: 'Laptop', a: 600, b: 900, w: 330, d: 300, h: 20, observes: 'laptop'),
      _put(lib, 'thermometer', 'wall-thermometer', 1975, 20, z: 1250),
    ]);
  final v = values ?? {
    'alpha': {'temp.cpu': 74.0},
    'laptop': {'temp.cpu': 51.0},
  };
  final live = RoomLive(level: (_) => Level.ok, value: (id, k) => v[id]?[k], name: (id) => id);
  return (room, live);
}

void main() {
  test('the thermometer stands at the hottest device, glows from 70 °C, pulses from 85 °C, and is empty when nothing says', () {
    final lib = _lib();
    var (room, live) = _scene(lib);
    var t = signsIn(room, live).where((s) => s.kind == SignKind.thermo).single;
    expect((t.device, t.value, t.on), ('alpha', 74.0, false));
    expect(statusReadouts(room, live, room.objects.last).map((r) => '${r.label} ${r.value} ${r.level.name}'), ['ALPHA 74 °C warn', 'LAPTOP 51 °C ok']);
    // Its solids are status faces, so the GPU draws them as well as the CPU.
    final faces = statusFaces(room, live, spin: 0.2, turnedLeft: (_) => false);
    expect(faces.where((f) => f.$1.id == 'thermometer'), isNotEmpty);
    // The column is taller for a hotter device.
    double top() => [for (final (o, x) in signSolids(room, signsIn(room, live), 0.2)) if (o.id == 'thermometer') x.box.z + x.box.h].reduce((a, b) => a > b ? a : b);
    final warm = top();
    (room, live) = _scene(lib, values: {'alpha': {'temp.cpu': 91.0}});
    expect(top(), greaterThan(warm));
    t = signsIn(room, live).where((s) => s.kind == SignKind.thermo).single;
    expect(t.on && t.moves, isTrue);
    (room, live) = _scene(lib, values: {});
    expect(signsIn(room, live).where((s) => s.kind == SignKind.thermo), isEmpty);
    expect(statusNote(room, live, room.objects.last), contains('No device'));
  });

  final out = Platform.environment['STATUS_SHOT'];
  testWidgets('review pictures of the status objects', skip: out == null, (tester) async {
    await tester.runAsync(Textures.loadAll);
    await tester.runAsync(Textures.loadShapeFaces);
    final lib = _lib();
    var (room, live) = _scene(lib);
    if (Platform.environment['STATUS_ROOM'] case final f?) {
      final real = Room.fromJson(jsonDecode(File(f).readAsStringSync()))!..shapes = lib;
      // On the side wall by the window, clear of the door and the panels.
      final thermo = _put(lib, 'thermometer', 'wall-thermometer', 20, 2750, z: 1250, rot: 90);
      real.objects.addAll([thermo]);
      room = real;
      final v = {
        'd8fea3c0a082': {'temp.cpu': 74.0},
        'ebad35097c54': {'temp.cpu': 51.0},
      };
      live = RoomLive(level: (_) => Level.ok, value: (id, k) => v[id]?[k], name: (id) => id == 'd8fea3c0a082' ? 'alpha' : 'laptop');
    }
    const dpr = 2.0, w = 640.0, h = 560.0;
    tester.view.physicalSize = const Size(w * dpr, h * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    Directory(out!).createSync(recursive: true);
    final whole = roomViewpoint(room, w, h);
    final only = Platform.environment['STATUS_ONLY'];
    final views = <(String, RoomCamera)>[('room', whole)];
    for (final o in room.objects) {
      if (!const {'thermometer', 'calendar', 'radio', 'charging-dock'}.contains(o.kind)) continue;
      if (only != null && only != o.kind) continue;
      final front = objectViewpoint(room, o, w, h);
      views.addAll([
        ('${o.kind}-front', front),
        ('${o.kind}-left', objectViewpointFrom(room, o, w, h, yaw: front.yaw - 35, pitch: 15)),
        ('${o.kind}-right', objectViewpointFrom(room, o, w, h, yaw: front.yaw + 35, pitch: 15)),
        ('${o.kind}-above', objectViewpointFrom(room, o, w, h, yaw: front.yaw + 20, pitch: 55)),
        ('${o.kind}-room-distance', RoomCamera(target: (o.a, o.b, room.baseOf(o) + o.h / 2), yaw: whole.yaw, pitch: whole.pitch, zoom: whole.zoom * 2.2)),
      ]);
    }
    for (final (name, cam) in views) {
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
          key: key,
          child: Directionality(
              textDirection: TextDirection.ltr,
              child: CustomPaint(
                  size: const Size(w, h),
                  painter: RoomPainter(room: room, cam: cam, live: live, panels: const {}, editing: false, tags: false, shell: true, dpr: dpr, pixel: RoomPainter.pixelFor(const Size(w, h)))))));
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
