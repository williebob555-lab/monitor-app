import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  final lib = ShapeLibrary({
    for (final f in ['../app/assets/shapes/equipment.json', '../app/assets/shapes/library.json'])
      for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
  });

  test('a bass dragged onto its stand goes in and sits in the cradle, facing the way the stand does', () {
    final room = Room(id: 'r', name: 'R', left: 3600, right: 3600)..shapes = lib;
    final stand = RoomObject(id: 'stand', kind: 'bass-stand', name: 'Stand', shape: 'bass-floor-stand', a: 1800, b: 1800, w: 460, d: 384, h: 338, rot: 30);
    final bass = RoomObject(id: 'bass', kind: 'bass', name: 'Bass', shape: 'schecter-stiletto-studio-5', a: 1000, b: 1000, w: 333, d: 83, h: 1124);
    room.objects.addAll([stand, bass]);
    expect(holds(room, stand, bass), isTrue);
    // Pushed toward it along the floor, then over it.
    moveClear(room, bass, 1780, 1810);
    landOn(room, bass);
    expect(bass.on, 'stand');
    expect(bass.rot, 30);
    expect((bass.a - stand.a).abs() + (bass.b - stand.b).abs(), lessThan(5));
    expect(room.baseOf(bass), greaterThan(80));
    // On a desk it would not stand: too tall, and a desk is not its holder.
    final desk = RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 600, b: 2800, w: 1200, d: 600, h: 740);
    room.objects.add(desk);
    expect(holds(room, desk, bass), isFalse);
    bass
      ..on = null
      ..a = 600
      ..b = 2800;
    expect(surfaceUnder(room, bass), isNull);
  });

  test('in is not colliding: a box never ends up inside another solid', () {
    final room = Room(id: 'r', name: 'R', left: 3600, right: 3600)..shapes = lib;
    final a = RoomObject(id: 'a', kind: 'box', name: 'A', a: 1000, b: 1000, w: 400, d: 400, h: 400);
    final b = RoomObject(id: 'b', kind: 'box', name: 'B', a: 2000, b: 1000, w: 400, d: 400, h: 400);
    room.objects.addAll([a, b]);
    for (final x in [1200.0, 1500.0, 1800.0, 2000.0]) {
      moveClear(room, a, x, 1000);
      expect(collisions(room, a), isEmpty);
    }
  });
}
