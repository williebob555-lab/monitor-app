// Writes the packed music store (store_stress_test.dart) for the GPU spike
// in lite/spikes/gpu_store, built by the app's GPU mesh builder
// (lib/src/gpu/gpu_mesh.dart, which describes the vertex format).
// Skipped unless GPU_EXPORT names the output folder (store.bin,
// atlas.bin and store.json are written there).
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart' show ShapeLibrary, Room, RoomObject, RackSlot;
import 'package:monitor_lite/src/gpu/gpu_mesh.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/shapes.dart';

import 'store_stress_test.dart' show packedStore;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('moving equipment reuses pixels but changes vertices and finish changes pixels', () {
    final rack = RoomObject(id: 'r', name: 'Rack', kind: 'rack', a: 800, b: 900, w: 600, d: 600, h: 1200);
    final room = Room(id: 'r', name: 'Room', floor: 'planks-oak', objects: [rack]);
    final signature = GpuMesh.signature(room);
    final first = GpuMesh.build(room);
    rack.a += .25;
    expect(GpuMesh.signature(room), isNot(signature));
    final moved = GpuMesh.build(room, previous: first);
    expect(moved.atlas, same(first.atlas));
    expect(moved.vertices, isNot(orderedEquals(first.vertices)));
    final beforeSlot = GpuMesh.signature(room);
    rack.slots.add(RackSlot(u: (1, 2)));
    expect(GpuMesh.signature(room), isNot(beforeSlot));
    room.floor = 'checker';
    final changed = GpuMesh.build(room, previous: moved);
    expect(changed.atlas, isNot(same(first.atlas)));
    expect(changed.atlas.take(4096), isNot(orderedEquals(first.atlas.take(4096))));
  });

  final out = Platform.environment['GPU_EXPORT'];

  test('export the packed store for the GPU spike', () async {
    await Textures.loadAll();
    await loadShapes(null, 'gpu');
    final room = packedStore(ShapeLibrary.active);
    final clock = Stopwatch()..start();
    // The app's own builder (lib/src/gpu/gpu_mesh.dart), so the spike shows
    // what the app draws.
    final mesh = GpuMesh.build(room);
    final ms = clock.elapsedMilliseconds;
    final (l, r, h) = mesh.room;
    Directory(out!).createSync(recursive: true);
    File('$out/store.bin').writeAsBytesSync(mesh.vertices.buffer.asUint8List(mesh.vertices.offsetInBytes, mesh.vertices.lengthInBytes));
    File('$out/atlas.bin').writeAsBytesSync(mesh.atlas);
    File('$out/store.json').writeAsStringSync(jsonEncode({
      'objects': room.objects.length,
      'floats': gpuVertexFloats,
      'triangles': mesh.triangles,
      'glass': mesh.glass,
      'room': [l, r, h],
      'atlas': [atlasSize, atlasSize],
      'lights': [
        for (final g in mesh.lights)
          {'at': [g.at.$1, g.at.$2, g.at.$3], 'dir': [g.dir.$1, g.dir.$2, g.dir.$3], 'cone': g.cone, 'power': g.power, 'range': g.range, 'tint': [g.tint.$1, g.tint.$2, g.tint.$3]},
      ],
    }));
    // ignore: avoid_print
    print('objects ${room.objects.length}, triangles ${mesh.triangles} (glass ${mesh.glass}), lights ${mesh.lights.length}, built in $ms ms');
  }, skip: out == null ? 'set GPU_EXPORT to an output folder' : false);
}
