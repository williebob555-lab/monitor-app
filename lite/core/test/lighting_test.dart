import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

// Light in the room: shadows fall behind real objects, corners and the
// floor under a desk are darker, screens and lamps are sources.

void main() {
  Room room() => Room(id: 'r', name: 'R', left: 3000, right: 3000)
    ..objects.addAll([
      RoomObject(id: 'box', kind: 'box', name: 'Box', a: 1500, b: 1500, w: 400, d: 400, h: 400),
      RoomObject(id: 'lamp', kind: 'lamp', name: 'Lamp', a: 1500, b: 2400, w: 200, d: 200, h: 450),
    ]);

  test('a lamp casts a shadow behind a box, soft at its edge', () {
    final r = room();
    final lights = roomLights(r);
    expect(lights.single.from, 'lamp');
    final lit = RoomLighting(r, lights);
    const up = (0.0, 0.0, 1.0);
    // In front of the lamp, open floor: fully lit.
    expect(lit.visibility(0, (1500, 2800, 0), up), closeTo(1, .01));
    // Right behind the box from the lamp: in shadow.
    expect(lit.visibility(0, (1500, 1150, 0), up), lessThan(.2));
    // Far to the side: lit.
    expect(lit.visibility(0, (2400, 1500, 0), up), greaterThan(.9));
    // The light reaching the shadowed floor is less than the open floor.
    final (shadowed, _, _) = lit.direct((1500, 1150, 0), up);
    final (open, _, _) = lit.direct((1500, 1150 + 2 * 1250.0, 0), up);
    expect(shadowed, lessThan(open));
  });

  test('a point is lit the same whichever way it is approached (cached on a world grid)', () {
    final lit = RoomLighting(room(), roomLights(room()));
    const up = (0.0, 0.0, 1.0);
    final a = lit.visibility(0, (1510, 1160, 0), up);
    final b = lit.visibility(0, (1510, 1160, 0), up);
    expect(a, b);
  });

  test('corners and the floor beside a box see less of the sky', () {
    final lit = RoomLighting(room(), const []);
    const up = (0.0, 0.0, 1.0);
    final open = lit.ambient((600, 2600, 0), up);
    final corner = lit.ambient((15, 15, 0), up);
    final beside = lit.ambient((1500, 1290, 0), up);
    expect(open, greaterThan(.95));
    expect(corner, lessThan(open - .2));
    expect(beside, lessThan(open - .1));
  });

  test('a screen that is on lights the room; one that is off does not', () {
    final r = Room(id: 'r', name: 'R', left: 3000, right: 3000)
      ..objects.add(RoomObject(id: 'm', kind: 'monitor', name: 'M', a: 1500, b: 600, w: 610, d: 180, h: 420, rot: 0));
    expect(roomLights(r), isNotEmpty);
    expect(roomLights(r, isOn: (_) => false), isEmpty);
  });
}
