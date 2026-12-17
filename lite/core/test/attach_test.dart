import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  final lib = ShapeLibrary({
    for (final f in ['../app/assets/shapes/equipment.json', '../app/assets/shapes/library.json', '../app/assets/shapes/stands.json'])
      for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
  });
  double dist(P3 a, P3 b) => math.sqrt(math.pow(a.$1 - b.$1, 2) + math.pow(a.$2 - b.$2, 2) + math.pow(a.$3 - b.$3, 2));

  test('joints: a tilt turns a part and what hangs from it about the pivot; angles stay in range', () {
    final km = lib.shapes['km-210-9']!;
    final rest = {for (final p in km.posed()) p.id: p};
    // Raised 70 degrees by default: the boom tip is out in front, lower than folded.
    final tip = km.posedPoint(const {}, 'boom-tip', (0, 0, 1730));
    expect(dist(tip, (0, 0, 1230)), closeTo(500, 1)); // the pivot is 500 mm from the tip
    expect(tip.$2, greaterThan(400));
    expect(rest['boom']!.pitch, 70);
    expect(rest['upper-tube']!.pitch, 0);
    // Out of range is clamped: 400 degrees is the joint's max, 150.
    expect(km.posed({'clamp': 400}).firstWhere((p) => p.id == 'boom').pitch, 150);
    // A swivel turns the boom round the stand.
    final swung = km.posedPoint(const {'head': 90}, 'boom-tip', (0, 0, 1730));
    expect(math.sqrt(swung.$1 * swung.$1 + swung.$2 * swung.$2), closeTo(math.sqrt(tip.$1 * tip.$1 + tip.$2 * tip.$2), 0.5));
    expect(swung.$2.abs(), lessThan(1));
    expect(swung.$3, closeTo(tip.$3, 0.5));
  });

  test('a mic dragged near the boom thread attaches there, turned to face out, and follows when the boom moves', () {
    final room = Room(id: 'r', name: 'R', left: 3600, right: 3600)..shapes = lib;
    final stand = RoomObject(id: 'stand', kind: 'mic-stand', name: 'Stand', shape: 'km-210-9', a: 1800, b: 1800, w: 660, d: 660, h: 1740, rot: 30);
    final mic = RoomObject(id: 'mic', kind: 'microphone', name: 'SM58', shape: 'shure-sm58-a25d', a: 600, b: 600, w: 52, d: 84, h: 164);
    room.objects.addAll([stand, mic]);
    final thread = lib.shapes['km-210-9']!.snaps.single;
    final at = mountPose(room, stand, thread).at;
    // Far away: nothing to attach to.
    expect(attachTarget(room, mic), isNull);
    // Its thread brought near the boom's on the plan.
    mic
      ..a = at.$1 + 60
      ..b = at.$2 - 40;
    expect(landOn(room, mic), isTrue);
    expect((mic.on, mic.extra['attach']), ('stand', 'boom-thread'));
    final fit = fittingOf(room, mic)!;
    expect(dist(mountPose(room, mic, fit).at, at), lessThan(1));
    // Facing out along the boom: the stand turned 30, so the mic is too.
    expect(mic.rot, closeTo(30, 0.5));
    // Up off the floor at the boom's height, never inside the stand.
    expect(room.baseOf(mic), greaterThan(1300));
    expect(collisions(room, mic), isEmpty);
    // Boom raised further and swung: the mic stays on the thread.
    stand.extra['joints'] = {'clamp': 110, 'head': -45};
    reseatAttached(room, stand);
    expect(dist(mountPose(room, mic, fit).at, mountPose(room, stand, thread).at), lessThan(1));
    expect(mic.rot, closeTo(-15 % 360, 0.5));
    // Pulled away, it comes off and stands on the floor.
    mic
      ..a = 400
      ..b = 400;
    landOn(room, mic);
    expect((mic.on, mic.extra['attach'], room.baseOf(mic)), (null, null, 0.0));
  });

  test('the boom never swings into the stand at either end of its range', () {
    expect(checkJoints(lib.shapes['km-210-9']!), isEmpty);
    expect(checkJoints(lib.shapes['shure-sm58-a25d']!), isEmpty);
    // A joint that would: the boom tilted down through the tube.
    final j = jsonDecode(File('../app/assets/shapes/stands.json').readAsStringSync())['shapes'][0] as Map;
    (j['parts'] as List).firstWhere((p) => p['id'] == 'clamp')['joint']['max'] = 180;
    final bad = ShapeDef.parse(j);
    expect(bad, isNull); // tilts are -170 to 170
    (j['parts'] as List).firstWhere((p) => p['id'] == 'clamp')['joint']['max'] = 170;
    expect(checkJoints(ShapeDef.parse(j)!), isNotEmpty);
  });

  test('mount fields are checked: dir and up, accepts or fits, real parts and ports', () {
    Map<String, Object?> shape(Map<String, Object?> snap) => {
          'id': 'x', 'name': 'X', 'kind': 'box', 'size': [100, 100, 100], 'palette': {'body': 'grey.3'},
          'parts': [{'id': 'body', 'shape': 'box', 'at': [0, 0, 0], 'size': [100, 100, 100]}],
          'snaps': [snap],
        };
    expect(validateShape(shape({'id': 'm', 'kind': 'mount', 'at': [0, 0, 50], 'dir': [0, 1, 0], 'up': [0, 0, 1], 'accepts': ['vesa-100']})), isEmpty);
    expect(validateShape(shape({'id': 'm', 'kind': 'mount', 'at': [0, 0, 50], 'dir': [0, 1, 0], 'accepts': ['vesa-100']})), isNotEmpty); // no up
    expect(validateShape(shape({'id': 'm', 'kind': 'mount', 'at': [0, 0, 50], 'dir': [0, 1, 0], 'up': [0, 0, 1]})), isNotEmpty); // neither
    expect(validateShape(shape({'id': 'm', 'kind': 'mount', 'at': [0, 0, 50], 'dir': [0, 1, 0], 'up': [0, 0, 1], 'fits': 'x', 'part': 'lid'})), isNotEmpty);
    expect(validateShape(shape({'id': 'm', 'kind': 'surface', 'at': [0, 0, 50], 'fits': 'x'})), isNotEmpty);
  });

  test("the GeeekPi screen seats in the riser's diagonal face, where the desk set was drawn, and follows the riser", () {
    final room = Room(id: 'r', name: 'R', left: 3600, right: 3200)..shapes = lib;
    RoomObject put(String id, String shape, double a, double b, {double rot = 0}) {
      final s = lib.shapes[shape]!;
      return RoomObject(id: id, kind: s.kind, name: s.name, shape: shape, a: a, b: b, rot: rot, w: s.size.$1, d: s.size.$2, h: s.size.$3);
    }

    final desk = put('desk', 'wilson-corner-desk', 2337 / 2, 1118 / 2);
    final riser = put('riser', 'wilson-desk-corner-riser', 2337 / 2 - 568.25, 1118 / 2 - 319)..on = 'desk';
    final screen = put('screen', 'geeekpi-dp-0100', 600, 1500);
    room.objects.addAll([desk, riser, screen]);
    expect(room.baseOf(riser), 762);
    // Dropped near the opening, it goes in.
    final face = lib.shapes['wilson-desk-corner-riser']!.snaps.firstWhere((s) => s.id == 'diagonal-face');
    final at = mountPose(room, riser, face).at;
    screen
      ..a = at.$1 + 40
      ..b = at.$2 - 30;
    expect(landOn(room, screen), isTrue);
    expect((screen.on, screen.extra['attach']), ('riser', 'diagonal-face'));
    // Where desk_shot_test.dart drew it: facing out of the corner at 45
    // degrees, its plate in the face, centred on the opening.
    expect(screen.rot, closeTo(45, 0.1));
    final f = math.sqrt1_2;
    const plateBack = 34.5 / 2 - 2.4;
    final mid = (riser.a - 109.75, riser.b + 130.0);
    expect(screen.a, closeTo(mid.$1 - f * plateBack, 0.5));
    expect(screen.b, closeTo(mid.$2 - f * plateBack, 0.5));
    expect(room.baseOf(screen), closeTo(762 + 80.5 - 66, 0.5));
    expect(collisions(room, screen), isEmpty);
    // The riser slid along the desk: the screen goes with it.
    riser.a += 100;
    reseatAttached(room, riser);
    expect(screen.a, closeTo(mid.$1 + 100 - f * plateBack, 0.5));
  });
}
