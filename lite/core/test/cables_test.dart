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

  test('a plug leaves square to the surface its socket is in, whatever the file says', () {
    final lib = _room().library;
    // No dir in the file: the side the socket is on decides.
    final j = lib['pedal']!.toJson();
    ((j['ports'] as List).single as Map).remove('dir');
    final pedal = ShapeDef.parse(j)!;
    expect(shapePorts(pedal).single.dir, (-1.0, 0.0, 0.0));
    // A dir that isn't square to that side is refused.
    ((j['ports'] as List).single as Map)['dir'] = [-1, 0.6, 0];
    expect(validateShape(j).join(' '), contains('off square'));
    // A socket in mid-air has no surface to leave.
    ((j['ports'] as List).single as Map)
      ..remove('dir')
      ..['at'] = [-100, 0, 79 + 40];
    expect(ShapeDef.parse({...j, 'size': [300, 200, 200]}), isNull);
  });

  test('the plug body is rigid, the boot eases the bend, and nowhere is tighter than the minimum bend radius', () {
    final room = _room();
    _plug(room, 3000);
    final c = roomCables(room, const []).single;
    final (out, outDir) = portInRoom(room, room.object('pedal')!, 'out')!;
    // The plug body (55 mm for a 1/4" jack) is drawn and points straight out.
    final (from, to, r) = c.route!.plugs.first;
    expect(from, out);
    final body = (to.$1 - from.$1, to.$2 - from.$2, to.$3 - from.$3);
    expect(math.sqrt(body.$1 * body.$1 + body.$2 * body.$2 + body.$3 * body.$3), closeTo(55, 0.5));
    expect((body.$1 * outDir.$1 + body.$2 * outDir.$2 + body.$3 * outDir.$3) / 55, closeTo(1, 1e-6));
    expect(r, greaterThan(3));
    // Every point within the plug body stays on its axis.
    for (final p in c.path.take(4)) {
      final d = (p.$1 - out.$1, p.$2 - out.$2, p.$3 - out.$3);
      final along = d.$1 * outDir.$1 + d.$2 * outDir.$2 + d.$3 * outDir.$3;
      if (along > 55) break;
      final off = (d.$1 - along * outDir.$1, d.$2 - along * outDir.$2, d.$3 - along * outDir.$3);
      expect(math.sqrt(off.$1 * off.$1 + off.$2 * off.$2 + off.$3 * off.$3), lessThan(0.5));
    }
    // Elastic all the way: away from the bridge's edges (which it wraps,
    // as a real cable does), no turn between neighbouring segments is
    // sharper than the minimum bend radius allows (30 mm: about 35° per
    // 18 mm segment); right where the boot leaves the plug body it hardly
    // bends at all; and the bend never jumps from one segment to the next
    // (curvature changes gradually), so there is no corner where the plug
    // or the boot ends.
    final turns = <double>[];
    for (var i = 1; i + 1 < c.path.length; i++) {
      final a = c.path[i - 1], b = c.path[i], d = c.path[i + 1];
      final u = (b.$1 - a.$1, b.$2 - a.$2, b.$3 - a.$3), v = (d.$1 - b.$1, d.$2 - b.$2, d.$3 - b.$3);
      final lu = math.sqrt(u.$1 * u.$1 + u.$2 * u.$2 + u.$3 * u.$3), lv = math.sqrt(v.$1 * v.$1 + v.$2 * v.$2 + v.$3 * v.$3);
      turns.add(math.acos(((u.$1 * v.$1 + u.$2 * v.$2 + u.$3 * v.$3) / (lu * lv)).clamp(-1.0, 1.0)) * 180 / math.pi);
    }
    bool atEdge(int i) => (c.path[i + 1].$1 - 1500).abs() < 100 && c.path[i + 1].$3 > 150;
    for (var i = 0; i < turns.length; i++) {
      if (atEdge(i)) continue;
      expect(turns[i], lessThan(36), reason: 'turn $i');
    }
    // The joint at the end of each plug body (55 mm: the 4th point).
    expect(turns[3], lessThan(3));
    expect(turns[turns.length - 4], lessThan(3));
    // Through each boot and into the cable (the first and last 12
    // segments), the bend grows or eases by a few degrees at a time.
    for (final range in [for (var i = 3; i < 15; i++) i, for (var i = turns.length - 15; i < turns.length - 3; i++) i]) {
      expect((turns[range + 1] - turns[range]).abs(), lessThan(6), reason: 'bend jumps at ${range + 1}: ${turns.map((t) => t.round()).toList()}');
    }
  });

  test('a cable only joins sockets it fits, one plug per socket, and what can\'t be there isn\'t drawn', () {
    final room = _room();
    _plug(room, 3000);
    expect(cableProblems(room), isEmpty);
    // A power cable doesn't go into a 1/4" jack.
    final bare = _room();
    plugCable(bare, RoomCableDecl(id: 'wrong', from: const CableEnd('pedal', 'out'), to: const CableEnd('amp', 'input'), via: 'power'));
    expect(cableProblems(bare)['wrong'], contains("doesn't plug into"));
    expect(roomCables(bare, const []), isEmpty);
    // And a second plug can't go in a socket that has one.
    plugCable(room, RoomCableDecl(id: 'wrong', from: const CableEnd('pedal', 'out'), to: const CableEnd('amp', 'input'), via: 'audio'));
    expect(cableProblems(room)['wrong'], contains('already has'));
    expect(roomCables(room, const []).map((c) => c.id), ['pedal-amp']);
    // An end with no socket on a thing that has sockets is not a cable.
    plugCable(room, RoomCableDecl(id: 'loose', from: const CableEnd('bridge'), to: const CableEnd('amp'), via: 'audio'));
    expect(cableProblems(room)['loose'], contains("isn't in a socket of Amp"));
  });

  test('a 1/4" output into an XLR input is fine: a line signal goes both ways', () {
    final out = ShapePort(id: 'out', kind: 'jack-635', at: (0, 0, 0), dir: (0, -1, 0));
    final xlr = ShapePort(id: 'in', kind: 'xlr3', at: (0, 0, 0), dir: (0, -1, 0));
    final usb = ShapePort(id: 'usb', kind: 'usb-c', at: (0, 0, 0), dir: (0, -1, 0));
    expect(cableMismatch('audio', out, xlr), isNull);
    expect(cableMismatch('audio', out, usb), isNotNull);
    expect(cableMismatch('audio', ShapePort(id: 'x', kind: 'made-up', at: (0, 0, 0), dir: (0, 1, 0)), xlr), contains("library doesn't know"));
  });

  test('a cable the devices report goes into a socket that takes it', () {
    final room = Room.fromJson({
      ...(_room().toJson()),
      'objects': [
        for (final o in _room().toJson()['objects'] as List)
          {...(o as Map), if (o['id'] == 'pedal') 'observes': 'pedal-dev', if (o['id'] == 'amp') 'observes': 'amp-dev'},
      ],
    })!
      ..shapes = _room().shapes;
    final reports = [
      Report(id: 'pedal-dev', name: 'Pedal', kind: 'thing', time: DateTime.utc(2026), node: NodeDecl(id: 'pedal-dev', type: 'pedal', parent: '', links: [NodeLink(to: 'amp-dev', via: 'audio', dir: 'out')])),
      Report(id: 'amp-dev', name: 'Amp', kind: 'thing', time: DateTime.utc(2026)),
    ];
    final c = roomCables(room, reports).single;
    expect((c.fromPort, c.toPort), ('out', 'input'));
    expect(c.path.first, portInRoom(room, room.object('pedal')!, 'out')!.$1);
    expect(c.path.last, portInRoom(room, room.object('amp')!, 'input')!.$1);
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

