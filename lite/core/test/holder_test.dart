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

  test('a microphone dragged onto a mic stand goes into its clip, up at the clip\'s height', () {
    final room = Room(id: 'r', name: 'R', left: 3600, right: 3600)..shapes = lib;
    final micShape = lib.shapes.values.firstWhere((s) => s.kind == 'microphone');
    final stand = RoomObject(id: 'stand', kind: 'mic-stand', name: 'Stand', shape: 'tripod-mic-stand', a: 1800, b: 1800, w: 600, d: 600, h: 1200);
    final mic = RoomObject(id: 'mic', kind: 'microphone', name: 'Mic', shape: micShape.id, a: 1000, b: 1000, w: micShape.size.$1, d: micShape.size.$2, h: micShape.size.$3);
    room.objects.addAll([stand, mic]);
    expect(holds(room, stand, mic), isTrue);
    moveClear(room, mic, 1800, 1800);
    landOn(room, mic);
    expect(mic.on, 'stand');
    expect(room.baseOf(mic), greaterThan(900));
  });

  test('rack gear mounts at whole units, moves between free units, and comes back out as a thing of its own', () {
    final room = Room(id: 'r', name: 'R', left: 3600, right: 3600)..shapes = lib;
    final rack = RoomObject(id: 'rack', kind: 'rack', name: 'Rack', a: 800, b: 400, w: 600, d: 600, h: 640, units: 12, slots: [RackSlot(u: (1, 2), name: 'UPS')]);
    final gear = lib.shapes.values.firstWhere((s) => isRackGear(s) && s.size.$1 > 400);
    final o = RoomObject(id: 'g', kind: gear.kind, name: gear.name, a: 2000, b: 2000, w: gear.size.$1, d: gear.size.$2, h: gear.size.$3, shape: gear.id, observes: 'motu');
    room.objects.addAll([rack, o]);
    expect(mountsInRack(room, o), isTrue);
    final n = rackUnitsOf(o);
    // Asked for U1, which the UPS uses: the nearest free units instead.
    final spot = rackSpotNear(rack, 1, n)!;
    expect(spot.$1, 3);
    final s = mountInRack(room, rack, o, spot);
    expect(room.object('g'), isNull);
    expect((s.observes, s.product, s.units), ('motu', gear.id, n));
    expect(rackFree(rack, 3, 3), isFalse);
    expect(rackFree(rack, 3, 3, except: s), isTrue);
    final back = unmountFromRack(room, rack, s, 1500, 1500);
    expect(rack.slots, hasLength(1));
    expect((back.shape, back.observes), (gear.id, 'motu'));
  });

  test('in, under and on: a box steps from a desk top to under it, and down a shelf board by board, never inside a solid', () {
    final room = Room(id: 'r', name: 'R', left: 3600, right: 3600)..shapes = lib;
    final desk = RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1200, b: 1800, w: 1400, d: 700, h: 740);
    final shelf = RoomObject(id: 'shelf', kind: 'shelf', name: 'Shelf', a: 2800, b: 1800, w: 800, d: 300, h: 1800);
    final box = RoomObject(id: 'box', kind: 'box', name: 'Box', a: 1100, b: 1800, w: 300, d: 200, h: 300);
    room.objects.addAll([desk, shelf, box]);
    landOn(room, box);
    expect((box.on, room.baseOf(box)), ('desk', 740.0));
    // Under the desk: on the floor, clear of its legs and drawer.
    expect(stepLevel(room, box, -1), isTrue);
    expect((box.on, room.baseOf(box), box.extra['placed']), (null, 0.0, 'desk'));
    expect(collisions(room, box), isEmpty);
    // Slid about under it, it stays under (not up onto the top).
    box.a = 1000;
    landOn(room, box);
    expect(box.on, isNull);
    // Slid out from under, it is just on the floor; back over, onto the top.
    box.a = 400;
    landOn(room, box);
    expect(box.extra['placed'], isNull);
    box.a = 1100;
    landOn(room, box);
    expect(box.on, 'desk');
    expect(stepLevel(room, box, 1), isFalse); // nothing higher
    // Into the shelf: from its top down through each board.
    box
      ..a = 2800
      ..b = 1800
      ..on = null;
    landOn(room, box);
    expect((box.on, room.baseOf(box)), ('shelf', 1800.0));
    final heights = [room.baseOf(box)];
    while (stepLevel(room, box, -1)) {
      heights.add(room.baseOf(box));
      expect(box.on, 'shelf');
    }
    expect(heights, [1800, 1355, 910, 465, 20]);
    // Bigger than the gap between boards: only the top.
    final tall = RoomObject(id: 'tall', kind: 'box', name: 'Tall', a: 2800, b: 1800, w: 300, d: 200, h: 500);
    room.objects.add(tall);
    expect(spotsFor(room, tall).map((s) => (s.on, s.level)), [('shelf', 0)]);
  });
}
