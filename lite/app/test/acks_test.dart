import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/acks.dart';
import 'package:monitor_lite/src/room/indicators.dart';
import 'package:monitor_lite/src/room/scene.dart';

void main() {
  test('"Got it" puts a device\'s notes and "!" away until it gets worse or something new fires', () {
    final root = Directory.systemTemp.createTempSync('acks').path;
    addTearDown(() => Directory(root).deleteSync(recursive: true));
    final now = DateTime.utc(2026, 12, 7, 4);
    final t = now.millisecondsSinceEpoch / 1000;
    expect(Acks.levelSeen(root, 'alpha', Level.warn), isFalse);
    Acks.add(root, 'phone', {'alpha': Level.warn}, now: now);
    expect(Acks.levelSeen(root, 'alpha', Level.warn), isTrue);
    // Worse than what was seen: back.
    expect(Acks.levelSeen(root, 'alpha', Level.fault), isFalse);
    expect(Acks.noteSeen(root, 'alpha', t - 60), isTrue);
    expect(Acks.noteSeen(root, 'alpha', t + 60), isFalse);
    // Another device's "Got it" counts too, the newest winning.
    Acks.add(root, 'laptop', {'alpha': Level.fault}, now: now.add(const Duration(minutes: 1)));
    expect(Acks.levelSeen(root, 'alpha', Level.fault), isTrue);

    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000, height: 2500)
      ..objects.add(RoomObject(id: 'tower', kind: 'computer', name: 'tower', a: 500, b: 500, w: 200, d: 400, h: 450, observes: 'alpha'));
    RoomLive live(bool seen) => RoomLive(level: (_) => Level.fault, value: (_, _) => null, name: (_) => null, seen: (_, _) => seen);
    expect(alertsIn(room, live(false)), hasLength(1));
    expect(alertsIn(room, live(true)), isEmpty);
  });

  test('status signs are solids on the thing, never in the air above it', () {
    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000, height: 2500);
    final tower = RoomObject(id: 'tower', kind: 'computer', name: 'tower', a: 500, b: 500, w: 200, d: 400, h: 450, observes: 'alpha');
    room.objects.add(tower);
    final solids = signSolids(room, [
      Sign(tower, 'alpha', SignKind.jar, value: 50),
      Sign(tower, 'alpha', SignKind.note, text: 'disk over 90%'),
      Sign(tower, 'alpha', SignKind.zzz),
    ], 0.2);
    expect(solids, isNotEmpty);
    for (final (_, x) in solids) {
      final b = x.box;
      // Touching the tower: on its top or against its face, within it.
      expect(b.z, inInclusiveRange(0, tower.h + 200));
      expect((b.a - tower.a).abs(), lessThan(tower.w / 2 + 10));
    }
    // The "!" stands on its top: its foot on it, its parts stacked.
    final bang = [for (final x in alertSolids(room, tower, Level.fault, 0.3)) x.box]..sort((a, b) => a.z.compareTo(b.z));
    expect(bang.first.z, tower.h);
    for (var i = 1; i < bang.length; i++) {
      expect(bang[i].z, lessThanOrEqualTo(bang[i - 1].z + bang[i - 1].h + 25));
    }
  });
}
