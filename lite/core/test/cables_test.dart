import 'dart:convert';
import 'dart:math' as math;

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

// The first end-to-end case from the room cable routing proposal
// (docs/ARCHITECTURE.md): two devices and a raised bridge between them.

ShapeDef _box(String id, double w, double d, double h, {List<Map<String, Object?>> ports = const []}) => ShapeDef.parse({
      'id': id,
      'name': id,
      'kind': id,
      'size': [w, d, h],
      'palette': {'body': 'grey.5'},
      'parts': [
        {'id': 'body', 'shape': 'box', 'at': [0, 0, 0], 'size': [w, d, h]},
      ],
      if (ports.isNotEmpty) 'ports': ports,
    })!;

Room _room({double bridgeAt = 1500}) {
  final room = Room(id: 'bench', name: 'Bench', layout: 'open', left: 3000, right: 2000);
  room.shapes = ShapeLibrary()
    ..addAll([
      // A pedal with its output on its right side (towards the amp), and an
      // amp with its input on the front.
      _box('pedal', 300, 200, 80, ports: [
        {'id': 'out', 'kind': 'jack-635', 'at': [-150, 0, 40], 'dir': [-1, 0, 0], 'label': 'Amp Out'},
      ]),
      _box('amp', 400, 300, 400, ports: [
        {'id': 'input', 'kind': 'jack-635', 'at': [-120, 150, 300], 'dir': [0, 1, 0]},
      ]),
      _box('bridge', 120, 600, 250),
    ]);
  room.objects.addAll([
    RoomObject(id: 'pedal', kind: 'pedal', name: 'Pedal', a: 600, b: 1000, w: 300, d: 200, h: 80),
    RoomObject(id: 'amp', kind: 'amp', name: 'Amp', a: 2500, b: 1000, w: 400, d: 300, h: 400),
    RoomObject(id: 'bridge', kind: 'bridge', name: 'Bridge', a: bridgeAt, b: 1000, w: 120, d: 600, h: 250),
  ]);
  return room;
}

/// A cable from the pedal to the amp, guided across the bridge by a clip
/// on its top (unless [clip] is false).
void _plug(Room room, double length, {bool clip = true}) {
  final bridge = room.object('bridge')!;
  plugCable(
      room,
      RoomCableDecl(
        id: 'pedal-amp',
        from: const CableEnd('pedal', 'out'),
        to: const CableEnd('amp', 'input'),
        via: 'audio',
        length: length,
        lengthSrc: 'measured',
        clips: [if (clip) (bridge.a, bridge.b, bridge.h + 3)],
      ));
}

void main() {
  test('a shape names its ports, and the checker refuses a bad one', () {
    final pedal = _room().library['pedal']!;
    expect(shapePorts(pedal).single.label, 'Amp Out');
    final j = pedal.toJson();
    expect(validateShape(j), isEmpty);
    (j['ports'] as List).add({'id': 'out', 'kind': 'jack-635', 'at': [999, 0, 0], 'dir': [0, 0, 0]});
    final problems = validateShape(j).join(' ');
    expect(problems, contains('used twice'));
    expect(problems, contains('outside'));
    expect(problems, contains('dir'));
  });

  test('a 3 m cable plugged between two devices stays in its sockets, drapes over the bridge and hangs on both sides', () {
    final room = _room();
    _plug(room, 3000);
    final c = roomCables(room, const []).single;
    expect(c.reported, isFalse);
    expect(c.fromPort, 'out');
    final (out, outDir) = portInRoom(room, room.object('pedal')!, 'out')!;
    final (input, _) = portInRoom(room, room.object('amp')!, 'input')!;
    // Attached: the ends are the sockets, and it leaves the pedal straight out.
    expect(c.path.first, out);
    expect(c.path.last, input);
    final second = c.path[1];
    final away = ((second.$1 - out.$1) * outDir.$1 + (second.$2 - out.$2) * outDir.$2);
    expect(away, greaterThan(10));
    // Clear of the floor and of the bridge.
    for (final p in c.path) {
      expect(p.$3, greaterThanOrEqualTo(2.9));
      final inBridge = (p.$1 - 1500).abs() < 60 && (p.$2 - 1000).abs() < 300 && p.$3 < 250;
      expect(inBridge, isFalse, reason: 'a point is inside the bridge: $p');
    }
    // Over the bridge, and down to the floor on both sides.
    final over = c.path.where((p) => (p.$1 - 1500).abs() < 60 && (p.$2 - 1000).abs() < 300);
    expect(over.map((p) => p.$3).reduce(math.max), greaterThanOrEqualTo(250));
    final left = c.path.where((p) => p.$1 < 1200).map((p) => p.$3).reduce(math.min);
    final right = c.path.where((p) => p.$1 > 1800 && p.$1 < 2200).map((p) => p.$3).reduce(math.min);
    expect(left, lessThan(30));
    expect(right, lessThan(30));
    expect(c.route!.tooShort, isFalse);
    expect(c.route!.lengthSrc, 'measured');
  });

  test('moving the bridge moves where the cable lies on it', () {
    final a = _room(), b = _room(bridgeAt: 1900);
    _plug(a, 3000);
    _plug(b, 3000);
    double peakAt(Room r) {
      final path = roomCables(r, const []).single.path;
      return path.where((p) => p.$1 > 900 && p.$1 < 2300).reduce((p, q) => p.$3 >= q.$3 ? p : q).$1;
    }

    expect(peakAt(a), closeTo(1500, 200));
    expect(peakAt(b), closeTo(1900, 200));
  });

  test('left to lie on its own, a long cable goes around the bridge, never through it', () {
    final room = _room();
    _plug(room, 3000, clip: false);
    final c = roomCables(room, const []).single;
    for (final p in c.path) {
      final inBridge = (p.$1 - 1500).abs() < 60 && (p.$2 - 1000).abs() < 300 && p.$3 < 250;
      expect(inBridge, isFalse, reason: 'a point is inside the bridge: $p');
    }
    expect(c.route!.tooShort, isFalse);
  });

  test('a cable too short for the route says so instead of pulling through things', () {
    final room = _room();
    _plug(room, 1500);
    final c = roomCables(room, const []).single;
    expect(c.route!.tooShort, isTrue);
    expect(c.route!.shortBy, greaterThan(200));
    // The plugs stay where they are.
    expect(c.path.first, portInRoom(room, room.object('pedal')!, 'out')!.$1);
  });

  test('the room file keeps its cables, and the same file settles the same way', () {
    final room = _room();
    _plug(room, 3000);
    final again = Room.fromJson(jsonDecode(jsonEncode(room.toJson())))!..shapes = room.shapes;
    expect(roomCableDecls(again).single.length, 3000);
    expect(roomCables(again, const []).single.path, roomCables(room, const []).single.path);
    unplugCable(again, 'pedal-amp');
    expect(roomCables(again, const []), isEmpty);
    expect(again.toJson().containsKey('cables'), isFalse);
  });

  test('a cable is drawn as a closed tube with faces pointing out', () {
    final faces = tubeFaces([(0, 0, 10), (100, 0, 10), (200, 0, 30)], 4);
    expect(faces, hasLength(2 * 6));
    for (final f in faces.take(6)) {
      final mid = f.corners.reduce((p, q) => (p.$1 + q.$1, p.$2 + q.$2, p.$3 + q.$3));
      final c = (mid.$1 / 4, mid.$2 / 4, mid.$3 / 4);
      final n = f.normal;
      // Outward: away from the centre line.
      expect(n.$2 * c.$2 + n.$3 * (c.$3 - 10), greaterThan(0));
    }
  });
}

