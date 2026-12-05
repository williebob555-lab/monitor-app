// Writes the packed music store (store_stress_test.dart) as plain
// triangles for the GPU spike in lite/spikes/gpu_store: every face of
// every part, seen or not, in room millimetres with its palette colour,
// plus the store's lamps. Skipped unless GPU_EXPORT names the output
// folder (store.bin and store.json are written there).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/pixel_profiles.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/shapes.dart';

import 'store_stress_test.dart' show packedStore;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final out = Platform.environment['GPU_EXPORT'];

  test('export the packed store for the GPU spike', () async {
    await Textures.loadAll();
    await loadShapes(null, 'gpu');
    final room = packedStore(ShapeLibrary.active);
    final v = <double>[];
    var faces = 0;
    // Which object a triangle belongs to (0 = the room's shell), for the
    // outline pass.
    var owner = 0;
    void tri(P3 a, P3 b, P3 c, P3 n, (double, double, double) col) {
      for (final p in [a, b, c]) {
        v
          ..add(p.$1)
          ..add(p.$2)
          ..add(p.$3)
          ..add(n.$1)
          ..add(n.$2)
          ..add(n.$3)
          ..add(col.$1)
          ..add(col.$2)
          ..add(col.$3)
          ..add(owner.toDouble());
      }
    }

    (double, double, double) rgb(int argb) => (((argb >> 16) & 255) / 255, ((argb >> 8) & 255) / 255, (argb & 255) / 255);
    void face(Face f, (double, double, double) col, {bool glow = false}) {
      final c = f.corners;
      if (c.length < 3) return;
      faces++;
      final n = glow ? (0.0, 0.0, 0.0) : f.normal;
      for (var i = 1; i + 1 < c.length; i++) {
        tri(c[0], c[i], c[i + 1], n, col);
      }
    }

    // The shell: floor, four walls, ceiling, facing in.
    final (l, r, h) = (room.left, room.right, room.height);
    // The CPU store's shell tones: mid-grey carpet, light (not white) paint so
    // spot pools still read on it, a dark ceiling deck.
    final floor = rgb(px('grey', 4).toARGB32()), wall = rgb(px('grey', 9).toARGB32()), ceiling = rgb(px('grey', 1).toARGB32());
    face(Face('floor', (0, 0, 0), (l, 0, 0), (0, r, 0)), floor);
    face(Face('ceiling', (0, 0, h), (0, r, 0), (l, 0, 0)), ceiling);
    face(Face('wall', (0, 0, h), (0, r, 0), (0, 0, -h)), wall);
    face(Face('wall', (0, 0, h), (0, 0, -h), (l, 0, 0)), wall);
    face(Face('wall', (l, r, h), (0, -r, 0), (0, 0, -h)), wall);
    face(Face('wall', (l, r, h), (0, 0, -h), (-l, 0, 0)), wall);

    final lights = <Map<String, Object>>[];
    for (final (i, o) in room.objects.indexed) {
      owner = i + 1;
      final shape = room.library.forObject(o.shape, o.kind);
      final solids = PixelProfiles.of(shape);
      for (final part in boxesOf(room, o)) {
        final col = rgb(px(part.ink.$1, part.ink.$2).toARGB32());
        for (final f in solids.allFaces(part) ?? part.faces()) {
          final d = part.decorOn(f.side);
          if (d == 'clear') continue;
          if (d == 'light') {
            face(f, rgb(px('amber', 4).toARGB32()), glow: true);
            final c = f.corners;
            final mid = [for (var k = 0; k < 3; k++) c.map((p) => [p.$1, p.$2, p.$3][k]).reduce((x, y) => x + y) / c.length];
            final n = f.normal;
            final at = [mid[0] + n.$1 * 20, mid[1] + n.$2 * 20, mid[2] + n.$3 * 20];
            final (deg, power, range, tint) = shape.tags.contains('spotlight')
                ? (24.0, 2.4, 7000.0, [1.0, .96, .86])
                : shape.tags.contains('led strip')
                    ? (80.0, .32, 1400.0, [.92, .97, 1.0])
                    : (65.0, 1.6, 8000.0, [1.0, .96, .86]);
            lights.add({'at': at, 'dir': [n.$1, n.$2, n.$3], 'cone': math.cos(deg * math.pi / 180), 'power': power, 'range': range, 'tint': tint});
            continue;
          }
          face(f, col);
        }
      }
    }
    final bytes = Float32List.fromList(v);
    Directory(out!).createSync(recursive: true);
    File('$out/store.bin').writeAsBytesSync(bytes.buffer.asUint8List());
    File('$out/store.json').writeAsStringSync(jsonEncode({
      'objects': room.objects.length,
      'faces': faces,
      'triangles': v.length ~/ 30,
      'room': [l, r, h],
      'lights': lights,
    }));
    // ignore: avoid_print
    print('objects ${room.objects.length}, faces $faces, triangles ${v.length ~/ 30}, lights ${lights.length}, ${(bytes.lengthInBytes / 1e6).toStringAsFixed(1)} MB');
  }, skip: out == null ? 'set GPU_EXPORT to an output folder' : false);
}
