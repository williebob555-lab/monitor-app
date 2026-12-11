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
(Room, RoomLive) _scene(ShapeLibrary lib, {Map<String, Map<String, Object?>>? values, List<Outage>? outages, ({double? ms, int lost})? link = (ms: 34, lost: 0)}) {
  final room = Room(id: 'r', name: 'R', left: 3600, right: 3600, height: 2500)
    ..shapes = lib
    ..objects.addAll([
      RoomObject(id: 'tower', kind: 'tower', name: 'Computer', a: 1300, b: 310, w: 210, d: 450, h: 460, observes: 'alpha'),
      RoomObject(id: 'laptop', kind: 'laptop', name: 'Laptop', a: 600, b: 900, w: 330, d: 300, h: 20, observes: 'laptop'),
      _put(lib, 'thermometer', 'wall-thermometer', 1975, 20, z: 1250),
      _put(lib, 'calendar', 'wall-calendar', 2600, 12, z: 1150),
      _put(lib, 'radio', 'desk-radio', 2000, 200, z: 764),
      _put(lib, 'dock', 'charging-dock', 2500, 200, z: 764),
      _put(lib, 'router', 'router', 2900, 200, z: 764),
    ]);
  final v = values ?? {
    'alpha': {'temp.cpu': 74.0, 'net.gateway': 'answers', 'net.dns': 'answers', 'net.internet': 'reachable', 'net.pihole': 'no answer'},
    'laptop': {'temp.cpu': 51.0, 'net.gateway': 'answers', 'net.dns': 'no answer', 'net.internet': 'reachable'},
    'pixel': {'battery.pct': 64.0, 'battery.charging': true, 'net.gateway': 'no answer', 'net.dns': 'answers', 'net.internet': 'reachable'},
    'tablet': {'battery.pct': 14.0, 'battery.charging': false},
  };
  final live = RoomLive(level: (_) => Level.ok, value: (id, k) => v[id]?[k], name: (id) => id, outages: () => outages ?? _outages(), latency: () => link, mobiles: () => ['pixel', 'tablet']);
  return (room, live);
}

/// Outages this month: a power cut on the 2nd, beta offline over a
/// night, a container stopped earlier today (as far as the month has got).
List<Outage> _outages() {
  final now = DateTime.now();
  DateTime at(int day, int h, [int m = 0]) => DateTime(now.year, now.month, day.clamp(1, now.day), h, m).toUtc();
  final e = [
    Event(at(2, 19, 10), 'power.battery', subject: 'ups', name: 'UPS'),
    Event(at(2, 19, 52), 'power.mains', subject: 'ups', name: 'UPS'),
    Event(at(now.day - 4, 22), 'peer.offline', subject: 'beta', name: 'wc-beta'),
    Event(at(now.day - 4, 22, 3), 'peer.offline', subject: 'beta', name: 'wc-beta'),
    Event(at(now.day - 3, 7, 30), 'peer.online', subject: 'beta', name: 'wc-beta'),
    Event(now.toUtc().subtract(const Duration(minutes: 40)), 'container.stopped', subject: 'ctr-pihole', name: 'pihole'),
  ]..sort((a, b) => a.time.compareTo(b.time));
  return outagesFrom(e);
}

void main() {
  test('outages pair starts with ends, merge what several devices saw, and fall on the days they touch', () {
    final t0 = DateTime.utc(2026, 12, 9, 22);
    final o = outagesFrom([
      Event(t0, 'peer.offline', subject: 'beta', name: 'wc-beta'),
      Event(t0.add(const Duration(minutes: 3)), 'peer.offline', subject: 'beta', name: 'wc-beta'),
      Event(t0.add(const Duration(hours: 9)), 'peer.online', subject: 'beta', name: 'wc-beta'),
      Event(t0.add(const Duration(hours: 10)), 'power.battery', subject: 'ups', name: 'UPS'),
      Event(t0.add(const Duration(hours: 10, seconds: 30)), 'power.mains', subject: 'ups', name: 'UPS'),
      Event(t0.add(const Duration(hours: 11)), 'container.stopped', subject: 'c', name: 'pihole'),
    ], now: t0.add(const Duration(hours: 12)));
    expect(o.map((x) => '${x.what} ${x.length(t0.add(const Duration(hours: 12))).inMinutes}'), ['wc-beta offline 540', 'pihole stopped 60']);
    expect(o.last.end, isNull);
    final days = outagesByDay([o.first], now: t0.add(const Duration(hours: 12)));
    final s = o.first.start.toLocal(), e = o.first.end!.toLocal();
    expect(days.keys, contains((s.year, s.month, s.day)));
    expect(days.keys, contains((e.year, e.month, e.day)));
  });

  test('the calendar shows this month: red days with outages, today glowing while something is down, a tap on a day says what', () {
    final lib = _lib();
    final (room, live) = _scene(lib);
    final cal = room.objects.firstWhere((o) => o.kind == 'calendar');
    final sign = signsIn(room, live).singleWhere((s) => s.kind == SignKind.calendar);
    final now = DateTime.now();
    expect(sign.month!.days.length, DateTime(now.year, now.month + 1, 0).day);
    expect(sign.month!.days[now.day - 1], 2);
    expect(sign.moves, isTrue);
    expect(sign.month!.days.where((d) => d > 0).length, greaterThanOrEqualTo(2));
    final solids = [for (final (o, x) in signSolids(room, [sign], 0.2)) if (o == cal) x];
    expect(solids.length, sign.month!.days.length);
    expect(statusReadouts(room, live, cal).first.value, '1 DOWN');
    expect(outageLines(live, now.day).join('\n'), contains('pihole stopped'));
    // A tap on today's square, through the camera that looks at it.
    final cam = objectViewpoint(room, cal, 600, 600);
    final (x, z) = calendarCell(sign.month!.first, now.day);
    final f = (cal.a, cal.b + calendarFace + 2, room.baseOf(cal) + z);
    final (px, py, _) = cam.project((f.$1 - x, f.$2, f.$3));
    expect(calendarDayAt(room, cal, cam, px, py), now.day);
    // Both renderers draw it.
    expect(statusFaces(room, live, spin: 0.2, turnedLeft: (_) => false).where((x) => x.$1 == cal), isNotEmpty);
  });

  test('the thermometer stands at the hottest device, glows from 70 °C, pulses from 85 °C, and is empty when nothing says', () {
    final lib = _lib();
    var (room, live) = _scene(lib);
    var t = signsIn(room, live).where((s) => s.kind == SignKind.thermo).single;
    expect((t.device, t.value, t.on), ('alpha', 74.0, false));
    expect(statusReadouts(room, live, room.objects.firstWhere((o) => o.kind == 'thermometer')).map((r) => '${r.label} ${r.value} ${r.level.name}'), ['ALPHA 74 °C warn', 'LAPTOP 51 °C ok']);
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
    expect(statusNote(room, live, room.objects.firstWhere((o) => o.kind == 'thermometer')), contains('No device'));
  });

  test('the desk radio: the needle at the round trip, bars for how quick, hissing when a device that is up cannot be reached', () {
    final lib = _lib();
    var (room, live) = _scene(lib);
    final radio = room.objects.firstWhere((o) => o.kind == 'radio');
    var sign = signsIn(room, live).singleWhere((s) => s.kind == SignKind.radio);
    expect((sign.object.id, sign.value, sign.on), ('radio', 34, false));
    expect(radioBars(34), 4);
    expect(radioBars(8), 5);
    expect(radioBars(400), 1);
    double needle() => [for (final (o, x) in signSolids(room, [sign], 0.2)) if (o.id == 'radio' && x.ramp == 'grey' && x.step == 1) x.box.a].single;
    final quick = needle();
    (room, live) = _scene(lib, link: (ms: 240, lost: 1));
    sign = signsIn(room, live).singleWhere((s) => s.kind == SignKind.radio);
    expect(sign.on && sign.moves, isTrue);
    // Slower: the needle moves right as you face it (toward -a at rot 0).
    expect(needle(), lessThan(quick));
    expect(statusReadouts(room, live, radio).map((r) => r.value), ['240 MS', '1', '2 OF 5']);
    expect(statusFaces(room, live, spin: 0.2, turnedLeft: (_) => false).where((x) => x.$1.id == 'radio'), isNotEmpty);
    // A speaker carries the radio's light only when there is no radio.
    (room, live) = _scene(lib);
    room.objects.insert(0, RoomObject(id: 'spk', kind: 'speaker', name: 'S', a: 300, b: 300, w: 180, d: 250, h: 300));
    expect(signsIn(room, live).singleWhere((s) => s.kind == SignKind.radio).object.id, 'radio');
  });

  test('the charging dock: a gauge per phone or tablet, the device standing in its slot while it charges', () {
    final lib = _lib();
    final (room, live) = _scene(lib);
    final dock = room.objects.firstWhere((o) => o.kind == 'charging-dock');
    final signs = signsIn(room, live).where((s) => s.kind == SignKind.dock).toList();
    expect(signs.map((s) => '${s.device} ${s.value} ${s.on} ${s.slot}'), ['pixel 64.0 true 0', 'tablet 14.0 false 1']);
    expect(signs.first.moves, isTrue);
    final solids = [for (final (o, x) in signSolids(room, signs, 0.3)) if (o == dock) x];
    // Pixel: gauge, sweep, light, the phone and its screen; tablet: a red gauge.
    expect(solids.length, 6);
    expect(solids.last.ramp, 'red');
    expect(statusReadouts(room, live, dock).map((r) => '${r.label} ${r.value} ${r.level.name}'), ['PIXEL 64% CHARGING ok', 'TABLET 14% fault']);
    expect(statusFaces(room, live, spin: 0.2, turnedLeft: (_) => false).where((x) => x.$1.id == 'dock'), isNotEmpty);
  });

  test('router lights: one per network check, green when all get an answer, amber when some do not, red when none do', () {
    final lib = _lib();
    final (room, live) = _scene(lib);
    final router = room.objects.firstWhere((o) => o.kind == 'router');
    final lights = signsIn(room, live).where((s) => s.kind == SignKind.net).toList();
    // Router: the Pixel's silent router doesn't count, its internet works.
    // DNS: the laptop gets none. Internet: all. Pi-hole: none answers.
    expect(lights.map((s) => '${s.slot}:${s.value}'), ['0:0.0', '1:1.0', '2:0.0', '3:2.0']);
    expect(lights.last.moves, isTrue);
    expect(statusReadouts(room, live, router).map((r) => '${r.label} ${r.value}'), ['ROUTER OK', 'DNS 1 OF 3 FAIL', 'INTERNET OK', 'PI-HOLE 1 OF 1 FAIL']);
    expect(statusFaces(room, live, spin: 0.2, turnedLeft: (_) => false).where((x) => x.$1.id == 'router'), isNotEmpty);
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
      final calendar = _put(lib, 'calendar', 'wall-calendar', 12, 3200, z: 1150, rot: 90);
      final radio = _put(lib, 'radio', 'desk-radio', 1700, 180, z: 764);
      final dock = _put(lib, 'dock', 'charging-dock', 140, 570, z: 764, rot: 90);
      final router = _put(lib, 'router', 'router', 1000, 380, z: 944);
      real.objects.addAll([thermo, calendar, radio, dock, router]);
      room = real;
      final v = {
        'd8fea3c0a082': {'temp.cpu': 74.0, 'net.gateway': 'answers', 'net.dns': 'answers', 'net.internet': 'reachable', 'net.pihole': 'no answer'},
        'ebad35097c54': {'temp.cpu': 51.0, 'net.gateway': 'answers', 'net.dns': 'no answer', 'net.internet': 'reachable'},
        'pixel': {'battery.pct': 64.0, 'battery.charging': true},
        'tablet': {'battery.pct': 14.0, 'battery.charging': false},
        'disk-a': {'disk.health': 'passed', 'disk.temp': 36},
        'disk-b': {'disk.health': 'passed', 'disk.temp': 63},
        'disk-c': {'disk.health': 'FAILING'},
      };
      live = RoomLive(level: (_) => Level.ok, value: (id, k) => v[id]?[k], name: (id) => id == 'd8fea3c0a082' ? 'alpha' : 'laptop', outages: _outages, mobiles: () => ['pixel', 'tablet'], disks: (id) => id == 'd8fea3c0a082' ? ['disk-a', 'disk-b', 'disk-c'] : const [], latency: () => (ms: Platform.environment['STATUS_HISS'] != null ? 240.0 : 34.0, lost: Platform.environment['STATUS_HISS'] != null ? 1 : 0));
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
      if (!const {'thermometer', 'calendar', 'radio', 'charging-dock', 'router', 'tower'}.contains(o.kind)) continue;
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
