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
    expect(lights, hasLength(1));
    final lit = RoomLighting(r, lights);
    const up = (0.0, 0.0, 1.0);
    // In front of the lamp, open floor: fully lit.
    expect(lit.visibility(0, (1500, 2800, 0), up), greaterThan(.85)); // only the fade with distance
    // Right behind the box from the lamp: in shadow.
    expect(lit.visibility(0, (1500, 1150, 0), up), lessThan(.2));
    // Far to the side: lit.
    expect(lit.visibility(0, (2400, 1500, 0), up), greaterThan(.35)); // unshadowed, faded by distance from the raised shade
    // The light reaching the shadowed floor is less than the open floor.
    final (shadowed, _, _) = lit.direct((1500, 1150, 0), up);
    final (open, _, _) = lit.direct((1500, 1150 + 2 * 1250.0, 0), up);
    expect(shadowed, lessThan(open));
    // The one-lookup shade agrees.
    expect(lit.shade((1500, 1150, 0), up).$1, lessThan(lit.shade((1500, 2650, 0), up).$1));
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

  test('a store full of things: rays test only what they pass near, a frame of lookups stays fast', () {
    // 30 x 20 shelves and boxes on a 20 x 14 m floor, lamps over each row.
    final r = Room(id: 's', name: 'Store', left: 20000, right: 14000);
    for (var i = 0; i < 30; i++) {
      for (var j = 0; j < 20; j++) {
        r.objects.add(RoomObject(id: 'b$i-$j', kind: j.isEven ? 'box' : 'shelf', name: 'B', a: 400 + i * 640.0, b: 400 + j * 660.0, w: 300, d: 300, h: 300 + (i * 7 + j * 13) % 900));
      }
    }
    for (var i = 0; i < 10; i++) {
      r.objects.add(RoomObject(id: 'lamp$i', kind: 'lamp', name: 'L', a: 1000 + i * 1900.0, b: 7000, w: 200, d: 200, h: 450));
    }
    final clock = Stopwatch()..start();
    final lit = RoomLighting(r, roomLights(r));
    final build = clock.elapsedMilliseconds;
    // A phone frame's worth of floor pixels (360 x 200), twice: the second
    // pass is all cache.
    clock.reset();
    for (var pass = 0; pass < 2; pass++) {
      for (var x = 0; x < 360; x++) {
        for (var y = 0; y < 200; y++) {
          final p = (5000 + x * 8.0, 4000 + y * 8.0, 0.0);
          lit.shade(p, (0, 0, 1));
        }
      }
      if (pass == 0) {
        final first = clock.elapsedMilliseconds, rays = lit.rays;
        clock.reset();
        lit.rays = 0;
        // ignore: avoid_print
        print('620 things: build ${build}ms, first frame ${first}ms ($rays rays)');
      }
    }
    // ignore: avoid_print
    print('cached frame ${clock.elapsedMilliseconds}ms, ${lit.rays} rays');
    expect(lit.rays, 0, reason: 'a second look at the same place casts no new rays');
    expect(clock.elapsedMilliseconds, lessThan(1500));
  });
}
