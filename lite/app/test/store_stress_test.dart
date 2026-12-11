// How long one frame of a packed music store takes to draw: the store plus
// rows of extra glass cases full of pedals and amps (several hundred
// objects), seen from a few places, on a phone-sized screen.
//
// Prints the timings; fails only past a generous ceiling, since test
// machines vary. STORE_STRESS_SHOTS=<folder> also saves the pictures.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';
import 'package:monitor_lite/src/room/shapes.dart';
import 'package:monitor_lite/src/room/solid_art.dart';

/// The store with [rows] x [cols] more stocked glass cases on the open floor.
Room packedStore(ShapeLibrary lib, {int rows = 5, int cols = 2}) {
  final r = musicStore(lib);
  final caseDef = lib['store-glass-case']!;
  const pedals = ['store-pedal-drive', 'store-pedal-delay', 'store-pedal-fuzz', 'store-pedal-chorus', 'store-pedal-tuner', 'store-pedal-boost'];
  void put(String id, String shapeId, double a, double b, {double z = 0, String own = 'buy'}) {
    final s = lib[shapeId]!;
    final (w, d, h) = s.size;
    r.objects.add(RoomObject(id: id, shape: shapeId, kind: s.kind, name: s.name, a: a, b: b, z: z, w: w, d: d, h: h, own: own));
  }

  for (var i = 0; i < rows; i++) {
    for (var j = 0; j < cols; j++) {
      final a = 5200.0 + j * (caseDef.size.$1 + 700), b = 1700.0 + i * 1250;
      if (a + caseDef.size.$1 / 2 > r.left - 300) continue;
      final id = 'case-$i-$j';
      put(id, 'store-glass-case', a, b, own: 'virtual');
      for (final (row, z) in [(0, 726.0), (1, 446.0)]) {
        for (var k = 0; k < 9; k++) {
          put('$id-pedal-$row-$k', pedals[(k + row + i + j) % pedals.length], a - 760 + k * 190, b + 60, z: z);
        }
      }
      for (var k = 0; k < 4; k++) {
        put('$id-amp-$k', k.isEven ? 'store-practice-amp' : 'store-practice-amp-orange', a - 600 + k * 400, b + 50, z: 132);
      }
    }
  }
  return r;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final out = Platform.environment['STORE_STRESS_SHOTS'];

  test('a packed store draws within budget', () async {
    sceneTiming = true;
    await Textures.loadAll();
    await loadShapes(null, 'stress');
    final room = packedStore(ShapeLibrary.active);
    expect(room.objects.length, greaterThan(300));
    const size = ui.Size(412, 915);
    const dpr = 2.625;
    final views = <(String, P3, double, double)>[
      ('aisle', (4600.0, 7400.0, eyeHeight), 250.0, 8.0),
      ('across', (9600.0, 600.0, eyeHeight), 140.0, 6.0),
      ('wall', (2600.0, 3600.0, eyeHeight), 262.0, 6.0),
    ];
    final live = RoomLive(level: (_) => null, value: (_, _) => null, name: (_) => null);
    final lines = <String>['objects ${room.objects.length}, screen ${size.width.toInt()}x${size.height.toInt()} @${dpr}x'];
    var worst = 0;
    for (final (name, eye, yaw, pitch) in views) {
      final cam = RoomCamera.firstPerson(eye: eye, yaw: yaw, pitch: pitch, height: size.height);
      final times = <int>[];
      ui.Picture? last;
      for (var k = 0; k < 12; k++) {
        // A step forward each frame, as when walking.
        final c2 = RoomCamera.firstPerson(eye: (eye.$1 + k * 8, eye.$2 - k * 8, eye.$3), yaw: yaw + k * .5, pitch: pitch, height: size.height);
        final painter = RoomPainter(room: room, cam: k == 0 ? cam : c2, live: live, panels: const {}, dpr: dpr, pixel: RoomPainter.pixelFor(size));
        final rec = ui.PictureRecorder();
        final sw = Stopwatch()..start();
        painter.paint(ui.Canvas(rec)..scale(dpr), size);
        last = rec.endRecording();
        times.add(sw.elapsedMilliseconds);
        if (k == 11) lines.add('  $name stages: ${sceneTimes.entries.map((e) => '${e.key} ${e.value.toStringAsFixed(1)}').join(', ')}');
      }
      final warm = times.skip(1).toList()..sort();
      final median = warm[warm.length ~/ 2];
      if (median > worst) worst = median;
      lines.add('$name: first ${times.first} ms, then median $median ms (${warm.join(', ')})');
      if (out != null) {
        Directory(out).createSync(recursive: true);
        final img = await last!.toImage((size.width * dpr).round(), (size.height * dpr).round());
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$out/stress-$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
    }
    // ignore: avoid_print
    print(lines.join('\n'));
    expect(worst, lessThan(2000), reason: lines.join('\n'));
  });
}
