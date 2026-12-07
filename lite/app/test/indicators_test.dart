import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/indicators.dart';
import 'package:monitor_lite/src/room/scene.dart';

void main() {
  RoomObject thing(String id, String kind, {String? observes, List<RackSlot>? slots}) =>
      RoomObject(id: id, kind: kind, name: id, a: 500, b: 500, w: 400, d: 400, h: 500, observes: observes, slots: slots);

  test('signs come from real readings: UPS gauge, disk jar, Zzz when quiet, smoke on fault, notes for alerts', () {
    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000, height: 2500)
      ..objects.addAll([
        thing('rack', 'rack', slots: [RackSlot(u: (1, 1), observes: 'ups')]),
        thing('tower', 'computer', observes: 'alpha'),
        // The monitor shows alpha too, but the signs sit on the tower only.
        thing('screen', 'monitor', observes: 'alpha'),
        thing('nas', 'computer', observes: 'beta'),
        thing('old', 'computer', observes: 'gamma'),
      ]);
    final values = <String, Map<String, Object?>>{
      'ups': {'ups.charge': 64.0, 'ups.onBattery': true},
      'alpha': {'disk.pct': 91.0},
      'beta': {'disk.pct': 20.0},
    };
    final live = RoomLive(
      level: (id) => switch (id) { 'beta' => Level.fault, 'gamma' => Level.inactive, _ => Level.ok },
      value: (id, key) => values[id]?[key],
      name: (_) => null,
      notes: (id) => id == 'alpha' ? ['wc-alpha: disk over 90%'] : const [],
    );
    final signs = signsIn(room, live);
    String said(Sign s) => '${s.object.id}/${s.device}/${s.kind.name}';
    expect(signs.map(said).toSet(), {
      'rack/ups/ups',
      'tower/alpha/jar',
      'tower/alpha/note',
      'nas/beta/smoke',
      'nas/beta/jar',
      'old/gamma/zzz',
    });
    final ups = signs.firstWhere((s) => s.kind == SignKind.ups);
    expect(ups.on, isTrue);
    expect(ups.value, 64);
    expect(ups.moves, isTrue);
    // Calm things are still: nothing moves when nothing is asleep, on
    // battery or broken.
    final calm = RoomLive(level: (_) => Level.ok, value: (id, key) => key == 'ups.onBattery' ? false : values[id]?[key], name: (_) => null);
    expect(signsIn(room, calm).any((s) => s.moves), isFalse);
  });
}
