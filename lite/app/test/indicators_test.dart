import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/indicators.dart';
import 'package:monitor_lite/src/room/room_page.dart';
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

  test('busy, hot and talking: fan, shimmer and packet dots from CPU, temperature and traffic; a capsule when readings just arrived', () {
    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000, height: 2500)
      ..objects.addAll([thing('a', 'computer', observes: 'a'), thing('b', 'computer', observes: 'b')]);
    final values = <String, Map<String, Object?>>{
      'a': {'cpu.pct': 90.0, 'temp.cpu': 62.0, 'net.rxBps': 200000, 'net.txBps': 5000},
      'b': {'cpu.pct': 3.0, 'temp.cpu': 75.0, 'net.rxBps': 4000, 'net.txBps': 4000},
    };
    final live = RoomLive(
      level: (_) => Level.ok,
      value: (id, key) => values[id]?[key],
      name: (_) => null,
      arrived: (id) => id == 'b' ? const Duration(milliseconds: 300) : const Duration(seconds: 30),
    );
    final kinds = {for (final s in signsIn(room, live)) '${s.device}/${s.kind.name}'};
    expect(kinds, {'a/fan', 'a/heat', 'a/packets', 'b/heat', 'b/capsule'});
  });

  test('third batch: a charging or low battery, a desk radio for link speed that hisses, a plant that wilts on a fault', () {
    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000, height: 2500)
      ..objects.addAll([
        thing('pixel', 'phone', observes: 'pixel'),
        thing('tab', 'tablet', observes: 'tab'),
        thing('lap', 'laptop', observes: 'lap'),
        thing('spk', 'speaker'),
        thing('fern', 'desk-plant'),
        thing('nas', 'computer', observes: 'beta'),
      ]);
    final values = <String, Map<String, Object?>>{
      'pixel': {'battery.pct': 55.0, 'battery.charging': true},
      'tab': {'battery.pct': 12.0, 'battery.charging': false},
      'lap': {'battery.pct': 80.0, 'battery.charging': false},
    };
    var level = Level.ok;
    var link = (ms: 12.0 as double?, lost: 0);
    RoomLive live() => RoomLive(
          level: (id) => id == 'beta' ? level : Level.ok,
          value: (id, key) => values[id]?[key],
          name: (_) => null,
          latency: () => link,
        );
    String said(Sign s) => '${s.object.id}/${s.kind.name}';
    var signs = signsIn(room, live());
    expect(signs.map(said).toSet(), {'pixel/battery', 'tab/battery', 'spk/radio'});
    expect(signs.firstWhere((s) => s.object.id == 'pixel').on, isTrue);
    expect(signs.firstWhere((s) => s.kind == SignKind.radio).on, isFalse);
    // A device that is up answers nothing: the radio hisses. A fault:
    // the plant drops leaves.
    link = (ms: 40.0, lost: 1);
    level = Level.fault;
    signs = signsIn(room, live());
    expect(signs.firstWhere((s) => s.kind == SignKind.radio).on, isTrue);
    expect(signs.map(said), contains('fern/wilt'));
    // Slow is a hiss too.
    link = (ms: 400.0, lost: 0);
    expect(signsIn(room, live()).firstWhere((s) => s.kind == SignKind.radio).on, isTrue);
  });

  test('the radio hears links only to devices that are up', () {
    final r = Report.tryParse({
      'v': 1, 'id': 'me', 'name': 'me', 'kind': 'computer', 't': 1,
      'peers': {
        'a': {'tcp': 'open', 'ping': 20},
        'b': {'tcp': 'open', 'tcpMs': 60},
        'c': {'tcp': 'timeout'},
        'asleep': {'tcp': 'timeout'},
      },
    })!;
    final l = linkOf(r, (id) => id != 'asleep')!;
    expect(l.ms, 60);
    expect(l.lost, 1);
    expect(linkOf(r, (_) => false), isNull);
  });

  test('a drive-bay light for each drive with health: green passes, amber hot or worn, red failing, dark asleep', () {
    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000, height: 2500)
      ..objects.add(RoomObject(id: 'tower', kind: 'tower', name: 'T', a: 500, b: 500, w: 210, d: 450, h: 460, observes: 'alpha'));
    final v = <String, Map<String, Object?>>{
      'd1': {'disk.health': 'passed', 'disk.temp': 38},
      'd2': {'disk.health': 'passed', 'disk.wear': 93},
      'd3': {'disk.health': 'FAILING'},
      'd4': {'disk.health': 'asleep'},
    };
    final live = RoomLive(level: (_) => Level.ok, value: (id, k) => v[id]?[k], name: (_) => null, disks: (id) => id == 'alpha' ? ['d1', 'd2', 'd3', 'd4'] : const []);
    final drives = signsIn(room, live).where((s) => s.kind == SignKind.drive).toList();
    expect(drives.map((s) => s.value), [0, 1, 2, null]);
    expect(drives.where((s) => s.moves).length, 1);
    expect(signSolids(room, drives, 0.2).length, 4);
  });
}
