import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

// The reality checks (docs/OBJECT-RULES.md) catch what couldn't be so in
// a real room.

ShapeDef _shape(List<Map<String, Object?>> parts, {String kind = 'thing'}) => ShapeDef.parse({
      'id': 'x',
      'name': 'X',
      'kind': kind,
      'size': [200, 200, 300],
      'palette': {'body': 'grey.5'},
      'parts': parts,
    })!;

void main() {
  test('a model whose part touches nothing is caught, a joined one is not', () {
    final joined = _shape([
      {'id': 'base', 'shape': 'box', 'at': [0, 0, 0], 'size': [100, 100, 100]},
      {'id': 'top', 'shape': 'box', 'at': [0, 0, 100], 'size': [50, 50, 50]},
    ]);
    expect(checkShapeReality(joined), isEmpty);
    final gap = _shape([
      {'id': 'base', 'shape': 'box', 'at': [0, 0, 0], 'size': [100, 100, 100]},
      {'id': 'arm', 'shape': 'box', 'at': [80, 0, 100], 'size': [20, 20, 50]},
    ]);
    expect(checkShapeReality(gap).single.text, contains('part arm touches nothing'));
    // A leg leaning in to meet the column is joined.
    final tripod = _shape([
      {'id': 'leg', 'shape': 'box', 'at': [0, 80, 0], 'size': [10, 10, 200], 'lean': -20},
      {'id': 'column', 'shape': 'box', 'at': [0, 0, 190], 'size': [20, 20, 100]},
    ]);
    expect(checkShapeReality(tripod), isEmpty);
  });

  test('a thing in mid-air, or off the edge of what it stands on, is caught', () {
    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000);
    room.objects.addAll([
      RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1000, b: 1000, w: 1200, d: 600, h: 740),
      RoomObject(id: 'lamp', kind: 'lamp', name: 'Lamp', a: 1000, b: 1000, w: 100, d: 100, h: 300, on: 'desk'),
    ]);
    expect(checkRoomReality(room), isEmpty, reason: '${checkRoomReality(room)}');
    room.object('lamp')!.a = 1700;
    final said = checkRoomReality(room).map((p) => p.text).join(' ');
    expect(said, contains('Lamp stands on Desk, but its centre is off its top'));
  });

  test('a handheld mic stands only in a mic stand', () {
    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000)
      ..objects.addAll([
        RoomObject(id: 'stand', kind: 'mic-stand', name: 'Stand', a: 1500, b: 1500, w: 584, d: 584, h: 1136),
        RoomObject(id: 'mic', kind: 'microphone', name: 'Mic', a: 500, b: 500, w: 52, d: 52, h: 164),
      ]);
    expect(checkRoomReality(room).single.text, "Mic can't stand on its own; it belongs in a mic-stand.");
    room.object('mic')!
      ..on = 'stand'
      ..a = 1500
      ..b = 1500;
    expect(checkRoomReality(room), isEmpty, reason: '${checkRoomReality(room)}');
  });

  test('a box above the floor floats', () {
    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000)
      ..objects.add(RoomObject(id: 'box', kind: 'box', name: 'Box', a: 1500, b: 1500, z: 200, w: 300, d: 300, h: 300));
    expect(checkRoomReality(room).single.text, 'Box floats 200 mm above the floor.');
  });

  test('settling a room drops what floats and moves things out of each other, as little as it can', () {
    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000);
    room.objects.addAll([
      RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1000, b: 1000, w: 1600, d: 700, h: 740),
      RoomObject(id: 's1', kind: 'monitor', name: 'Screen 1', a: 900, b: 1000, w: 610, d: 180, h: 420, on: 'desk'),
      RoomObject(id: 's2', kind: 'monitor', name: 'Screen 2', a: 1100, b: 1000, w: 610, d: 180, h: 420, on: 'desk'),
      RoomObject(id: 'box', kind: 'box', name: 'Box', a: 2500, b: 2500, z: 150, w: 300, d: 300, h: 300),
    ]);
    expect(checkRoomReality(room), hasLength(2));
    final said = settleRoom(room);
    expect(said.join(' '), allOf(contains('Box dropped 150 mm'), contains('moved')));
    expect(checkRoomReality(room), isEmpty, reason: '${checkRoomReality(room)}');
    // Still on the desk, and not far.
    final s2 = room.object('s2')!, s1 = room.object('s1')!;
    expect({s1.on, s2.on}, {'desk'});
    expect((s2.a - 1100).abs() + (s2.b - 1000).abs() + (s1.a - 900).abs() + (s1.b - 1000).abs(), lessThan(700));
  });

  test('every model in the catalog is one solid with its sockets on its surface', () {
    final all = {
      ...builtinShapes,
      for (final f in ['../app/assets/shapes/equipment.json', '../app/assets/shapes/library.json'])
        for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
    };
    final problems = [for (final s in all.values) ...checkShapeReality(s)];
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
