import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

import 'room_test.dart' show fleet;

void main() {
  test('an empty room lists every machine once and the UPS and interfaces', () {
    final (reports, things) = fleet();
    final room = Room(id: 'r', name: 'Room', objects: []);
    final list = devicesToPlace([room], reports, things);
    final byName = {for (final d in list) d.name: d};
    // alpha/desktop are one machine (the UPS host -> a tower), laptop and
    // laptop-f are one machine.
    expect(byName.keys, containsAll(['alpha', 'beta', 'Wilsons-Laptop', 'pixel', 'tab', 'CPS UPS OR500', 'MOTU 828']));
    expect(byName.containsKey('desktop'), isFalse);
    expect(byName['alpha']!.kind, 'tower');
    expect(byName['alpha']!.also, ['desktop']);
    expect(byName['beta']!.kind, 'rack');
    expect(byName['pixel']!.kind, 'phone');
    expect(byName['tab']!.kind, 'tablet');
    expect(byName['Wilsons-Laptop']!.kind, 'laptop');
    expect(byName['CPS UPS OR500']!.units, 1);
    expect(byName['MOTU 828']!.kind, 'rack', reason: 'on the desktop: in the rack');
    expect(byName['Yamaha AG06MK2']!.kind, 'audio-interface', reason: 'on the laptop: on the desk');
  });

  test('the starter room has them all, so nothing is left to place', () {
    final (reports, things) = fleet();
    final room = starterRoom(reports, things);
    final left = devicesToPlace([room], reports, things).map((d) => d.name).toList();
    // The starter room may leave the laptop's second interface out; nothing
    // that it stands as a thing for is listed.
    expect(left.where((n) => n != 'Yamaha AG06MK2'), isEmpty);
  });

  test('placed where it belongs: rack gear in free units, phone on the desk, tower under it', () {
    final (reports, things) = fleet();
    final room = Room(id: 'r', name: 'Room', objects: [
      RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1500, b: 600, w: 1400, d: 700, h: 750),
      RoomObject(id: 'rack', kind: 'rack', name: 'Rack', a: 400, b: 2000, w: 560, d: 600, h: 800, units: 12, slots: [RackSlot(u: (1, 2), name: 'Shelf')]),
    ]);
    final list = devicesToPlace([room], reports, things);
    for (final d in list) {
      placeDevice(room, d);
    }
    final rack = room.object('rack')!;
    final ups = rack.slots.firstWhere((s) => s.name == 'CPS UPS OR500');
    expect(ups.u.$1, greaterThan(2), reason: 'not over the shelf');
    expect(room.objects.firstWhere((o) => o.name == 'pixel').on, 'desk');
    final tower = room.objects.firstWhere((o) => o.name == 'alpha');
    expect(tower.on, isNull);
    expect(tower.observes, 'alpha');
    expect(tower.alsoObserves, ['desktop']);
    expect(room.check(), isEmpty);
    // All in the room now.
    expect(devicesToPlace([room], reports, things), isEmpty);
    expect(room.objects.firstWhere((o) => o.name == 'Yamaha AG06MK2').on, 'desk');
  });

  test('with no rack, a UPS stands under the desk and an interface on it', () {
    final (reports, things) = fleet();
    final room = Room(id: 'r', name: 'Room', objects: [
      RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1500, b: 600, w: 1400, d: 700, h: 750),
    ]);
    final list = devicesToPlace([room], reports, things);
    final (where, ups) = placeDevice(room, list.firstWhere((d) => d.name == 'CPS UPS OR500'));
    expect(ups.kind, 'ups');
    expect(where, 'under Desk');
    final (on, motu) = placeDevice(room, list.firstWhere((d) => d.name == 'MOTU 828'));
    expect(motu.kind, 'audio-interface');
    expect(on, 'on Desk');
    expect(room.check(), isEmpty);
  });
}
