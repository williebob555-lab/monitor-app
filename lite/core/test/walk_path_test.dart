// Walking in a closed room (the music store): a tap on the floor behind a
// shelf walks around the shelf, not into it.
import 'dart:math' as math;

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  // A 6 m square room with a 3 m long shelf across the middle, open at
  // both ends.
  Room shop() => Room(id: 'shop', name: 'Shop', left: 6000, right: 6000, objects: [
        RoomObject(id: 'shelf', kind: 'shelf', name: 'Shelf', a: 3000, b: 3000, w: 3000, d: 400, h: 1800),
      ]);

  bool clearWay(Room r, List<(double, double)> path, (double, double) from) {
    var p = from;
    for (final q in path) {
      final len = math.sqrt(math.pow(q.$1 - p.$1, 2) + math.pow(q.$2 - p.$2, 2));
      final n = math.max(1, (len / 20).ceil());
      for (var i = 1; i <= n; i++) {
        final t = i / n;
        if (!standable(r, p.$1 + (q.$1 - p.$1) * t, p.$2 + (q.$2 - p.$2) * t)) return false;
      }
      p = q;
    }
    return true;
  }

  test('open floor is one straight walk', () {
    final r = shop();
    expect(walkPath(r, (1000, 1000), (5000, 1200)), [(5000.0, 1200.0)]);
  });

  test('behind a shelf: walks around it and arrives', () {
    final r = shop();
    final o = r.objects.single;
    // Which way the shelf runs decides "behind"; take the far side of its depth.
    final (fa, fb) = o.front;
    final from = (3000 + fa * 1000, 3000 + fb * 1000), to = (3000 - fa * 1000, 3000 - fb * 1000);
    expect(walkTarget(r, from, to), isNot(to), reason: 'the straight line hits the shelf');
    final path = walkPath(r, from, to);
    expect(path, isNotEmpty);
    expect(path.last, to);
    expect(path.length, greaterThan(1), reason: 'goes round an end');
    expect(clearWay(r, path, from), isTrue);
  });

  test('a tap on the shelf itself walks to the nearest spot beside it', () {
    final r = shop();
    final o = r.objects.single;
    final (fa, fb) = o.front;
    final from = (3000 + fa * 1500, 3000 + fb * 1500);
    final path = walkPath(r, from, (3000, 3000));
    expect(path, isNotEmpty);
    final end = path.last;
    expect(standable(r, end.$1, end.$2), isTrue);
    final dist = math.sqrt(math.pow(end.$1 - 3000, 2) + math.pow(end.$2 - 3000, 2));
    expect(dist, lessThan(o.d / 2 + standClearance + 200));
    expect(clearWay(r, path, from), isTrue);
  });

  test('walled in: no path', () {
    final r = Room(id: 'r', name: 'R', left: 6000, right: 6000, objects: [
      RoomObject(id: 'wall', kind: 'shelf', name: 'Wall', a: 3000, b: 3000, w: 6000, d: 400, h: 1800),
    ]);
    final (fa, fb) = r.objects.single.front;
    expect(walkPath(r, (3000 + fa * 1000, 3000 + fb * 1000), (3000 - fa * 1000, 3000 - fb * 1000)), isEmpty);
  });

  test('the real store: from the door to behind the glass case', () {
    // Plenty of turns in the full store are covered by the app's store
    // walk test; here only the speed: a whole-store search stays quick.
    final r = Room(id: 's', name: 'S', left: 10000, right: 8000, objects: [
      for (var i = 0; i < 6; i++) RoomObject(id: 'c$i', kind: 'case', name: 'C', a: 2000.0 + i * 1200, b: 4000, w: 900, d: 600, h: 1000),
    ]);
    final sw = Stopwatch()..start();
    final path = walkPath(r, (500, 500), (5000, 7500));
    expect(path, isNotEmpty);
    expect(sw.elapsedMilliseconds, lessThan(500));
  });
}
