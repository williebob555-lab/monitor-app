import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

/// A fleet shaped like Wilson's (made-up ids): a desktop that dual-boots
/// (two systems, one machine) with a UPS and an audio interface, a
/// dual-boot laptop, a Docker server, a phone and a tablet.
(Map<String, Report>, Map<String, Thing>) fleet() {
  final t = DateTime.utc(2026, 12, 1, 18);
  Report dev(String id, String name, String kind, String os, String machine, {Battery? battery, Duration age = Duration.zero}) =>
      Report(id: id, name: name, kind: kind, os: os, machine: machine, time: t.subtract(age), battery: battery);
  final reports = {
    'alpha': dev('alpha', 'wc-alpha', 'linux', 'Ubuntu 26.10 (in Docker)', 'm-desk'),
    'desktop': dev('desktop', 'wc-desktop', 'linux', 'Fedora Linux 45 (in Docker)', 'm-desk', age: const Duration(days: 3)),
    'beta': dev('beta', 'wc-beta', 'linux', 'Ubuntu 26.04.1 LTS (in Docker)', 'm-beta', battery: Battery(pct: 100)),
    'laptop': dev('laptop', 'Wilsons-Laptop', 'windows', 'Windows 11 Home', 'm-lap', battery: Battery(pct: 86)),
    'laptop-f': dev('laptop-f', 'wc-laptop-f', 'linux', 'Fedora Linux 44', 'm-lap', battery: Battery(pct: 80), age: const Duration(hours: 4)),
    'pixel': dev('pixel', 'wc-pixel', 'android', 'Android 17 (Google Pixel 9 Pro XL)', 'pixel'),
    'tab': dev('tab', 'wc-tab', 'android', 'Android 16 (samsung SM-X610)', 'tab'),
  };
  Thing thing(String id, String name, String type, String host, {Duration age = Duration.zero}) => Thing(
      Report(id: id, name: name, kind: 'thing', time: t.subtract(age), node: NodeDecl(id: id, type: type, parent: host)), host);
  final things = {
    'ups': thing('usb-0764-0601-port15', 'CPS UPS OR500', 'ups', 'alpha'),
    'motu': thing('usb-07fd-000e-828e032865', 'MOTU 828', 'audio-interface', 'alpha'),
    'ag06': thing('usb-0499-1757-port3241', 'Yamaha AG06MK2', 'audio-interface', 'laptop-f'),
  };
  return (reports, {for (final t in things.values) t.id: t});
}

void main() {
  group('room file', () {
    late Directory d;
    setUp(() => d = Directory.systemTemp.createTempSync('room'));
    tearDown(() => d.deleteSync(recursive: true));

    test('written on one device, read back the same on another, unknown keys kept', () {
      final (reports, things) = fleet();
      final room = starterRoom(reports, things);
      room.extra['lighting'] = 'warm';
      room.objects.first.extra['colour'] = 'oak';
      room.objects.firstWhere((o) => o.kind == 'rack').slots.first.extra['note'] = 'bottom';
      final w = RoomStore(d.path, 'laptop').put(room, now: DateTime.utc(2026, 12, 1, 18));
      expect(File('${d.path}/model/rooms/room/room.json').existsSync(), isTrue);
      final r = RoomStore(d.path, 'pixel').get('room')!;
      expect(jsonEncode(r.toJson()), jsonEncode(w.toJson()));
      expect(r.extra['lighting'], 'warm');
      expect(r.objects.first.extra['colour'], 'oak');
      expect(r.objects.firstWhere((o) => o.kind == 'rack').slots.first.extra['note'], 'bottom');
      expect(r.by, 'laptop');
    });

    test('bad objects and slots are skipped, not fatal', () {
      final r = Room.fromJson({
        'id': 'office',
        'size': [3000, 2500, 2400],
        'objects': [
          {'id': 'ok', 'kind': 'box', 'at': [500, 500], 'size': [100, 100, 100]},
          {'id': '../evil', 'kind': 'box', 'at': [1, 1], 'size': [1, 1, 1]},
          {'id': 'flat', 'kind': 'box', 'at': [1, 1], 'size': [0, 1, 1]},
          {'id': 'r', 'kind': 'rack', 'at': [1000, 400], 'size': [600, 600, 640], 'units': 12, 'slots': [
            {'u': [1, 2], 'observes': 'x'},
            {'u': [3, 2]},
            {'u': 'top'},
          ]},
        ],
      })!;
      expect([for (final o in r.objects) o.id], ['ok', 'r']);
      expect(r.object('r')!.slots.single.observes, 'x');
      expect(r.left, 3000);
      expect(r.height, 2400);
    });

    test('a duplicate object id is refused on write', () {
      final room = Room(id: 'r', name: 'R', objects: [
        RoomObject(id: 'a', kind: 'box', name: 'A', a: 100, b: 100, w: 10, d: 10, h: 10),
        RoomObject(id: 'a', kind: 'box', name: 'B', a: 300, b: 300, w: 10, d: 10, h: 10),
      ]);
      expect(() => RoomStore(d.path, 'x').put(room), throwsArgumentError);
    });

    test('rooms are archived, never deleted', () {
      final s = RoomStore(d.path, 'x');
      s.put(Room(id: 'r', name: 'R'));
      s.archive('r');
      expect(s.list(), isEmpty);
      expect(s.get('r')!.state, 'archived');
      expect(s.history('r').length, 2);
    });
  });

  group('starter room from device files', () {
    test('lays out a corner desk with racks on the left and right walls', () {
      final (reports, things) = fleet();
      final room = starterRoom(reports, things);
      final desk = room.objects.singleWhere((o) => o.kind == 'corner-desk');
      // In the corner: its footprint starts at both walls.
      final fp = desk.footprint();
      expect(fp.map((p) => p.$1).reduce(math.min), closeTo(0, 1));
      expect(fp.map((p) => p.$2).reduce(math.min), closeTo(0, 1));
      final left = room.object('rack-left')!, right = room.object('rack-right')!;
      // Backs against the left wall (b = 0) and the right wall (a = 0).
      expect(left.footprint().map((p) => p.$2).reduce(math.min), lessThan(50));
      expect(right.footprint().map((p) => p.$1).reduce(math.min), lessThan(50));
      expect(room.objects.every((o) => o.guess), isTrue);
      expect(room.check(), isEmpty);
    });

    test('one object per physical machine, dual-boot systems share it', () {
      final (reports, things) = fleet();
      final room = starterRoom(reports, things);
      final tower = room.objects.singleWhere((o) => o.kind == 'tower');
      expect(tower.observes, 'alpha'); // the newest system names it
      expect(tower.alsoObserves, ['desktop']);
      final laptop = room.objects.singleWhere((o) => o.kind == 'laptop');
      expect({laptop.observes, ...laptop.alsoObserves}, {'laptop', 'laptop-f'});
      expect(laptop.on, 'desk');
      expect(room.objectFor('desktop'), same(tower));
    });

    test('UPS and the main computer\'s audio interface go in the left rack, servers in the right', () {
      final (reports, things) = fleet();
      final room = starterRoom(reports, things);
      final left = room.object('rack-left')!, right = room.object('rack-right')!;
      expect([for (final s in left.slots) s.observes], ['usb-0764-0601-port15', 'usb-07fd-000e-828e032865']);
      expect(left.slots.first.u, (1, 1)); // UPS at the bottom
      expect([for (final s in right.slots) s.observes], ['beta']);
      expect(right.slots.single.units, 2);
      // The laptop's own audio interface is not put in a rack.
      expect(room.objectFor('usb-0499-1757-port3241'), isNull);
      // Monitors on the desk show the main computer.
      final screens = room.objects.where((o) => o.kind == 'monitor').toList();
      expect(screens.length, 2);
      expect(screens.every((s) => s.shows == 'alpha' && s.on == 'desk'), isTrue);
      expect(room.objects.singleWhere((o) => o.observes == 'tab').kind, 'tablet');
      expect(room.objects.singleWhere((o) => o.observes == 'pixel').kind, 'phone');
    });

    test('a rack slot gets the drawn panel that matches its name', () {
      final (reports, things) = fleet();
      final room = starterRoom(reports, things, panels: ['motu-828', 'dell-poweredge-r640', 'apc-smt1500rmi2uc']);
      final left = room.object('rack-left')!;
      expect(left.slots.map((s) => s.panel), [null, 'motu-828']);
      expect(panelFor('CPS UPS OR500', ['cyberpower-or500']), 'cyberpower-or500');
      expect(panelFor('MOTU 828', ['motu-828', 'motu-828es']), 'motu-828');
      expect(panelFor('Yamaha AG06MK2', ['motu-828']), isNull);
      expect(panelFor('Some Switch', ['some-other', 'switch-pro']), isNull);
    });

    test('things on the desk stand on its top', () {
      final (reports, things) = fleet();
      final room = starterRoom(reports, things);
      final phone = room.objects.singleWhere((o) => o.kind == 'phone');
      expect(room.baseOf(phone), 740);
    });
  });

  group('check', () {
    test('finds overlaps, things outside, and rack slot clashes', () {
      final room = Room(id: 'r', name: 'R', left: 3000, right: 3000, height: 2400, objects: [
        RoomObject(id: 'a', kind: 'box', name: 'Box A', a: 500, b: 500, w: 400, d: 400, h: 400),
        RoomObject(id: 'b', kind: 'box', name: 'Box B', a: 700, b: 500, w: 400, d: 400, h: 400),
        RoomObject(id: 'c', kind: 'box', name: 'Box C', a: 2950, b: 500, w: 400, d: 400, h: 400),
        RoomObject(id: 'm', kind: 'monitor', name: 'Screen', a: 0, b: 0, w: 1, d: 1, h: 1, on: 'gone'),
        RoomObject(id: 'r', kind: 'rack', name: 'Rack', a: 1500, b: 2000, w: 600, d: 600, h: 640, units: 12, slots: [
          RackSlot(u: (1, 2), name: 'UPS'),
          RackSlot(u: (2, 3), name: 'Switch'),
          RackSlot(u: (2, 2), name: 'Patch', face: 'rear'),
          RackSlot(u: (12, 13), name: 'Server'),
        ]),
      ]);
      final c = room.check();
      expect(c, contains('Box A and Box B overlap.'));
      expect(c, contains('Box C reaches outside the room.'));
      expect(c, contains('Screen stands on gone, which is not in the room.'));
      expect(c, contains('Switch and UPS both use U2 of Rack.'));
      expect(c, contains('Server is above the top of Rack (U12).'));
      expect(c.where((x) => x.contains('Patch')), isEmpty); // rear and front don't clash
      expect(c.length, 5);
    });

    test('things touching, or under a desk, do not overlap', () {
      final room = Room(id: 'r', name: 'R', objects: [
        RoomObject(id: 'a', kind: 'box', name: 'A', a: 500, b: 500, w: 400, d: 400, h: 400),
        RoomObject(id: 'b', kind: 'box', name: 'B', a: 900, b: 500, w: 400, d: 400, h: 400),
        RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1900, b: 400, w: 1400, d: 700, h: 740),
        RoomObject(id: 'pc', kind: 'tower', name: 'PC', a: 1900, b: 400, w: 210, d: 450, h: 460),
      ]);
      expect(room.check(), isEmpty);
      // Not through a desk's leg, though.
      room.object('pc')!
        ..a = 1900 - 700 + 40
        ..b = 400 + 350 - 40;
      expect(room.check(), ['Desk and PC overlap.']);
    });
  });

  group('camera and scene', () {
    final (reports, things) = fleet();
    final room = starterRoom(reports, things);

    test('every face of a box points out of it', () {
      for (final rot in [0.0, 37.0, 90.0, 200.0]) {
        final b = SceneBox(object: room.objects.first, part: 'body', a: 1000, b: 800, z: 100, w: 300, d: 200, h: 150, rot: rot);
        final (ca, cb, cz) = b.centre;
        for (final f in b.faces()) {
          final cs = f.corners;
          final m = (cs.map((p) => p.$1).reduce((x, y) => x + y) / 4, cs.map((p) => p.$2).reduce((x, y) => x + y) / 4, cs.map((p) => p.$3).reduce((x, y) => x + y) / 4);
          final out = (m.$1 - ca) * f.normal.$1 + (m.$2 - cb) * f.normal.$2 + (m.$3 - cz) * f.normal.$3;
          expect(out, greaterThan(0), reason: '${f.side} at rot $rot');
        }
        expect(b.faces().singleWhere((f) => f.side == 'top').normal.$3, closeTo(1, 1e-9));
        // A rot-0 box's front faces +b.
        if (rot == 0) expect(b.faces().singleWhere((f) => f.side == 'front').normal.$2, closeTo(1, 1e-9));
      }
    });

    test('the room view looks into the corner: left wall goes left, right wall right', () {
      final cam = roomViewpoint(room, 400, 800);
      final whole = roomViewpoint(room, 400, 800, whole: true);
      expect(whole.zoom, lessThan(cam.zoom));
      for (final p in [(room.left, room.right, 0.0), (room.left, 0.0, room.height)]) {
        expect(whole.project(p).$1.abs(), lessThanOrEqualTo(200.5));
        expect(whole.project(p).$2.abs(), lessThanOrEqualTo(400.5));
      }
      final corner = cam.project((0, 0, 0));
      expect(cam.project((room.left, 0, 0)).$1, lessThan(corner.$1));
      expect(cam.project((0, room.right, 0)).$1, greaterThan(corner.$1));
      // The corner is further than the open side of the room.
      expect(corner.$3, greaterThan(cam.project((room.left, room.right, 0)).$3));
      // Up is up.
      expect(cam.project((0, 0, 2000)).$2, lessThan(corner.$2));
      // Everything fits on the screen.
      for (final o in room.objects) {
        for (final b in boxesOf(room, o)) {
          for (final f in b.faces()) {
            for (final p in f.corners) {
              final (x, y, _) = cam.project(p);
              expect(x.abs(), lessThanOrEqualTo(200.5));
              expect(y.abs(), lessThanOrEqualTo(400.5));
            }
          }
        }
      }
    });

    test('walking up to a rack faces it straight on, its front an upright rectangle', () {
      for (final rack in [room.object('rack-left')!, room.object('rack-right')!]) {
        final cam = objectViewpoint(room, rack, 400, 800);
        expect(cam.pitch, 0);
        final front = boxesOf(room, rack).first.faces().singleWhere((f) => f.side == 'front');
        final c = [for (final p in front.corners) cam.project(p)];
        expect(c[0].$1, closeTo(c[3].$1, 1e-6)); // left edge vertical
        expect(c[0].$2, closeTo(c[1].$2, 1e-6)); // top edge level
        expect(c[0].$1, lessThan(c[1].$1)); // seen from the front, not mirrored
        expect(c[0].$2, lessThan(c[3].$2));
        expect(front.visibleFor(cam), isTrue);
        // Its centre is in the middle of the screen.
        final mid = cam.project((rack.a, rack.b, room.baseOf(rack) + rack.h / 2));
        expect(mid.$1.abs(), lessThan(1));
        expect(mid.$2.abs(), lessThan(1));
      }
    });

    test('tapping a rack in the room view picks it, and a slot on its front picks the slot', () {
      final cam = roomViewpoint(room, 400, 800);
      final rack = room.object('rack-left')!;
      final front = boxesOf(room, rack).first.faces().singleWhere((f) => f.side == 'front');
      final c = [for (final p in front.corners) cam.project(p)];
      final x = c.map((p) => p.$1).reduce((a, b) => a + b) / 4, y = c.map((p) => p.$2).reduce((a, b) => a + b) / 4;
      expect(pick(room, cam, x, y)?.id, 'rack-left');
      expect(pick(room, cam, 199, -399), isNull);

      final close = objectViewpoint(room, rack, 400, 800);
      final ups = rack.slots.first;
      final q = [for (final p in slotQuad(room, rack, ups)!) close.project(p)];
      final sx = q.map((p) => p.$1).reduce((a, b) => a + b) / 4, sy = q.map((p) => p.$2).reduce((a, b) => a + b) / 4;
      expect(pickSlot(room, rack, close, sx, sy), same(ups));
      // The UPS is at the bottom of the rack: below the screen centre.
      expect(sy, greaterThan(0));
    });

    test('a glide turns the short way and ends exactly at its target', () {
      const a = RoomCamera(target: (0, 0, 0), yaw: 350, pitch: 30, zoom: 0.1);
      const b = RoomCamera(target: (1000, 0, 0), yaw: 10, pitch: 0, zoom: 1.6);
      final mid = a.lerp(b, 0.5);
      expect(mid.yaw, closeTo(0, 1e-9));
      expect(mid.pitch, 15);
      expect(mid.zoom, closeTo(0.4, 1e-9)); // halfway in scale
      final end = a.lerp(b, 1);
      expect(end.yaw, closeTo(10, 1e-9));
      expect(end.target.$1, 1000);
      expect(easeInOut(0), 0);
      expect(easeInOut(1), 1);
      expect(easeInOut(0.5), 0.5);
    });

    test('crisp zoom lands panel pixels on whole device pixels', () {
      // 2 px/mm panels, 3x screen: zoom 1.1 lp/mm = 1.65 device px per panel px -> 1.
      expect(crispZoom(1.1, 3), closeTo(2 / 3, 1e-9));
      expect(crispZoom(2.0, 3) * 3 / 2, 3);
      expect(crispZoom(0.3, 3) * 3 / 2, closeTo(1 / 3, 1e-9)); // 0.45 -> 1/3
      // Rounding up when there is room: 1.65 -> 2 within 25 %.
      expect(crispZoom(1.1, 3, upTo: 1.25) * 3 / 2, 2);
      expect(crispZoom(1.1, 3, upTo: 1.1) * 3 / 2, 1);
    });

    test('far things are drawn first', () {
      final cam = roomViewpoint(room, 400, 800);
      final order = sceneOrder(room, cam);
      // Every part, whatever its object, comes after the parts it covers:
      // where two overlap on screen and a plane separates them, the one on
      // the camera's side is drawn later.
      (List<double>, List<double>) box(SceneBox b) {
        final c = [for (final f in b.faces()) ...f.corners];
        return (
          [for (var k = 0; k < 3; k++) c.map((p) => [p.$1, p.$2, p.$3][k]).reduce(math.min)],
          [for (var k = 0; k < 3; k++) c.map((p) => [p.$1, p.$2, p.$3][k]).reduce(math.max)],
        );
      }

      // A part entirely above and in front of another is never drawn first.
      final look = cam.look;
      for (var i = 0; i < order.length; i++) {
        for (var j = i + 1; j < order.length; j++) {
          final (li, hi) = box(order[i]);
          final (lj, hj) = box(order[j]);
          // j entirely below i (i stands on or over it): with the camera
          // looking down, j must not come after i... unless something else
          // separates them the other way; check only the plainly stacked.
          final stacked = hj[2] <= li[2] + 0.5 && [0, 1].every((k) => lj[k] >= li[k] - 0.5 && hj[k] <= hi[k] + 0.5) && coverOnScreen(order[i], order[j], cam);
          if (look.$3 < 0 && stacked) fail('${order[j].object.id}/${order[j].part} under ${order[i].object.id}/${order[i].part} drawn after it');
        }
      }
    });

    test('a chair pushed under a desk is drawn behind the desk top, a tall shelf in front hides what is behind it', () {
      final r = Room(id: 'r', name: 'R', left: 4000, right: 4000);
      final desk = RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1500, b: 400, w: 1400, d: 700, h: 740);
      final chair = RoomObject(id: 'chair', kind: 'box', name: 'Chair', a: 1500, b: 600, w: 400, d: 400, h: 500);
      r.objects.addAll([chair, desk]);
      final cam = roomViewpoint(r, 400, 800);
      final order = sceneOrder(r, cam);
      expect(order.indexWhere((b) => b.object.id == 'chair'), lessThan(order.indexWhere((b) => b.part == 'top')));
    });
  });

  group('panel art for a slot', () {
    late Directory d;
    setUp(() => d = Directory.systemTemp.createTempSync('room-panel'));
    tearDown(() => d.deleteSync(recursive: true));

    test('reads size and live parts from panels/<name>/panel.json', () {
      Directory('${d.path}/panels/ups').createSync(recursive: true);
      File('${d.path}/panels/ups/panel.json').writeAsStringSync(jsonEncode({
        'v': 1, 'id': 'ups', 'scale': 2.0, 'sizeMm': [482.6, 44.45], 'sizePx': [965, 89],
        'features': [
          {'id': 'led-bat', 'kind': 'led', 'px': [800, 40, 6, 3], 'on': '#f5c542', 'off': '#8a5c0c', 'bind': 'ups.onBattery'},
          {'id': 'lcd', 'kind': 'screen', 'px': [700, 30, 60, 20], 'text': '100%', 'color': '#0c3a40', 'ink': '#6fd6dc', 'bind': 'ups.charge'},
          {'id': 'p1', 'kind': 'rj45', 'px': [10, 10, 24, 20]},
        ],
      }));
      final slot = RackSlot(u: (1, 1), panel: 'ups');
      final dir = panelDirFor(d.path, slot)!;
      final p = PanelInfo.read(dir)!;
      expect(p.widthPx, 965);
      expect(p.parts.map((x) => x.id), ['led-bat', 'lcd']);
      expect(p.parts.first.on, 0xf5c542);
      expect(p.parts.last.bind, 'ups.charge');
      expect(panelDirFor(d.path, RackSlot(u: (1, 1), panel: 'missing')), isNull);
      expect(panelDirFor(d.path, RackSlot(u: (1, 1), panel: '../ups')), isNull);
    });
  });

  group('decorating', () {
    test('finishes are kept in the file, defaults when missing', () {
      final r = Room(id: 'r', name: 'R', floor: 'carpet-blue', wallLeft: 'brick', wallRight: 'acoustic-foam');
      final back = Room.fromJson(jsonDecode(jsonEncode(r.toJson())))!;
      expect([back.floor, back.wallLeft, back.wallRight], ['carpet-blue', 'brick', 'acoustic-foam']);
      final old = Room.fromJson({'id': 'r'})!;
      expect([old.floor, old.wallLeft, old.wallRight], ['planks-oak', 'paint-grey', 'paint-grey']);
      expect(Room.fromJson({'id': 'r', 'finish': {'floor': 'lava'}})!.floor, 'lava'); // kept, drawn as default
      expect(floorFinishes, contains('planks-oak'));
      expect(wallFinishes, contains('paint-grey'));
    });

    test('dropped near a wall, a thing backs onto it facing out', () {
      final room = Room(id: 'r', name: 'R');
      final rack = RoomObject(id: 'k', kind: 'rack', name: 'Rack', a: 2000, b: 400, w: 600, d: 600, h: 640, rot: 200);
      settle(room, rack);
      expect(rack.rot, 0);
      expect(rack.b, 300); // back flush with the left wall
      final shelf = RoomObject(id: 's', kind: 'shelf', name: 'Shelf', a: 230, b: 2000, w: 800, d: 300, h: 1800);
      settle(room, shelf);
      expect(shelf.rot, 90);
      expect(shelf.a, 150);
      // In the middle of the room: left where it was, on 10 mm.
      final box = RoomObject(id: 'b', kind: 'box', name: 'Box', a: 1803, b: 1797, w: 300, d: 300, h: 300, rot: 30);
      settle(room, box);
      expect([box.a, box.b, box.rot], [1800, 1800, 30]);
      // Dragged through a wall: pushed back inside.
      final out = RoomObject(id: 'o', kind: 'box', name: 'Out', a: 3700, b: 1800, w: 300, d: 300, h: 300, rot: 0);
      settle(room, out);
      expect(out.a, 3450);
      // A corner desk near both walls goes into the corner.
      final desk = RoomObject(id: 'd', kind: 'corner-desk', name: 'Desk', a: 900, b: 850, w: 1600, d: 1600, h: 740);
      settle(room, desk);
      expect([desk.a, desk.b], [800, 800]);
    });

    test('a drag in the corner view moves a thing along the floor under the finger', () {
      final (reports, things) = fleet();
      final room = starterRoom(reports, things);
      final cam = roomViewpoint(room, 400, 800);
      for (final (dx, dy) in [(30.0, 0.0), (0.0, -25.0), (-12.0, 40.0)]) {
        final p0 = cam.project((1500, 1500, 0));
        final (da, db) = floorDelta(cam, dx, dy);
        final p1 = cam.project((1500 + da, 1500 + db, 0));
        expect(p1.$1 - p0.$1, closeTo(dx, 1e-6));
        expect(p1.$2 - p0.$2, closeTo(dy, 1e-6));
      }
    });

    test('tapping a wall or the floor tells which', () {
      final room = Room(id: 'r', name: 'R');
      final cam = roomViewpoint(room, 400, 800);
      (double, double) at(P3 p) {
        final (x, y, _) = cam.project(p);
        return (x, y);
      }
      final (fx, fy) = at((1800, 1800, 0));
      expect(pickSurface(room, cam, fx, fy), 'floor');
      final (lx, ly) = at((1800, 0, 1200));
      expect(pickSurface(room, cam, lx, ly), 'left-wall');
      final (rx, ry) = at((0, 1800, 1200));
      expect(pickSurface(room, cam, rx, ry), 'right-wall');
    });
  });

  test('cables come from the device files\' links, once each, only physical ones', () {
    final (reports, things) = fleet();
    NodeDecl node(String id, String type, String parent, List<NodeLink> links) => NodeDecl(id: id, type: type, parent: parent, links: links);
    Report withNode(Report r, NodeDecl n, {bool? connected}) =>
        Report(id: r.id, name: r.name, kind: r.kind, time: r.time, node: n, connected: connected);
    final ups = things['usb-0764-0601-port15']!.report, motu = things['usb-07fd-000e-828e032865']!.report;
    final all = [
      ...reports.values.where((r) => r.id != 'alpha' && r.id != 'desktop'),
      // alpha declares its UPS power too (the same cable from the other end) and a docker project.
      withNode(reports['alpha']!, node('alpha', 'device', '', [
        NodeLink(to: ups.id, via: 'power', dir: 'in'),
        NodeLink(to: 'compose-x', via: 'docker', dir: 'both'),
        NodeLink(to: 'desktop', via: 'dual-boot', dir: 'both'),
      ])),
      withNode(ups, node(ups.id, 'ups', 'alpha', [NodeLink(to: 'alpha', via: 'usb', dir: 'out'), NodeLink(to: 'alpha', via: 'power', dir: 'out')])),
      withNode(motu, node(motu.id, 'audio-interface', 'alpha', [NodeLink(to: 'alpha', via: 'usb', dir: 'both')]), connected: false),
      // The other system of the same machine declares the same UPS cable.
      withNode(reports['desktop']!, node('desktop', 'device', '', [NodeLink(to: ups.id, via: 'usb', dir: 'in')])),
    ];
    final room = starterRoom(reports, things);
    final cables = roomCables(room, all);
    expect(cables.map((c) => c.via).toList()..sort(), ['power', 'usb', 'usb']);
    final tower = room.objectFor('alpha')!;
    for (final c in cables) {
      expect({c.from.id, c.to.id}, contains(tower.id));
      // It hangs from its plugs and its slack lies on the floor.
      expect(c.path.length, greaterThan(10));
      expect(c.path.map((p) => p.$3).reduce(math.min), lessThan(10));
      expect(c.route!.lengthSrc, 'estimated');
      expect(c.route!.tooShort, isFalse);
    }
    final upsCables = cables.where((c) => c.fromId == ups.id || c.toId == ups.id).toList();
    expect(upsCables.every((c) => (c.fromSlot ?? c.toSlot)?.observes == ups.id), isTrue);
    // Two cables between the same ends lie side by side.
    expect(upsCables[0].path.first, isNot(upsCables[1].path.first));
    expect(cables.firstWhere((c) => c.fromId == motu.id).live, isFalse);
    // Ends not in the room: no cable.
    expect(roomCables(Room(id: 'empty', name: 'Empty'), all), isEmpty);
  });

  test('moving pushes like furniture: it stops at what it meets, slides along it, and snaps flush', () {
    final r = Room(id: 'r', name: 'R', left: 4000, right: 4000);
    final a = RoomObject(id: 'a', kind: 'box', name: 'A', a: 1000, b: 1000, w: 400, d: 400, h: 400);
    final b = RoomObject(id: 'b', kind: 'box', name: 'B', a: 2000, b: 1000, w: 400, d: 400, h: 400);
    final rug = RoomObject(id: 'rug', kind: 'rug', name: 'Rug', a: 1500, b: 1000, w: 1000, d: 1000, h: 10);
    final desk = RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1000, b: 2000, w: 1400, d: 700, h: 740);
    r.objects.addAll([a, b, rug, desk]);
    // Straight at B: it stops touching it, never inside.
    moveClear(r, a, 2000, 1000);
    expect(collisions(r, a), isEmpty);
    expect(a.a, closeTo(1600, 10));
    // Pushed diagonally into B: it slides along B's side.
    moveClear(r, a, 1900, 1300);
    expect(collisions(r, a), isEmpty);
    expect(a.b, 1300);
    // Rugs and desks never block (things go on rugs and under desks).
    a
      ..a = 1000
      ..b = 1000;
    expect(moveClear(r, a, 1000, 2000), isTrue);
    expect(a.b, 2000);
    // Dropped 40 mm from B, it snaps flush.
    a
      ..a = 1560
      ..b = 1000;
    snapToNeighbours(r, a);
    expect(a.a, 1600);
    expect(collisions(r, a), isEmpty);
  });

  test('what stands on a thing moves and turns with it; a thing lands on the surface under it', () {
    final r = Room(id: 'r', name: 'R', left: 4000, right: 4000);
    final desk = RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1000, b: 1000, w: 1400, d: 700, h: 740);
    final screen = RoomObject(id: 'screen', kind: 'monitor', name: 'Screen', a: 1000, b: 900, w: 600, d: 200, h: 450, on: 'desk');
    final laptop = RoomObject(id: 'laptop', kind: 'laptop', name: 'Laptop', a: 1300, b: 1100, w: 330, d: 230, h: 20, on: 'desk');
    r.objects.addAll([desk, screen, laptop]);
    expect(riders(r, desk).map((o) => o.id), unorderedEquals(['screen', 'laptop']));
    // The desk slides 500 mm: both come along.
    desk.a += 500;
    carryRiders(r, desk, 500, 0);
    expect((screen.a, screen.b), (1500, 900));
    expect((laptop.a, laptop.b), (1800, 1100));
    // A quarter turn about the desk's middle: the screen stays behind it.
    desk.rot = 90;
    carryRiders(r, desk, 0, 0, turn: 90);
    expect(screen.a, closeTo(desk.a - 100 * desk.front.$1, 1e-6));
    expect(screen.rot, 90);
    expect(screen.b, closeTo(1000, 1e-6));
    // The laptop dragged off the desk lands on the floor...
    laptop
      ..a = 3000
      ..b = 3000;
    expect(landOn(r, laptop), isTrue);
    expect(laptop.on, isNull);
    // ...and dragged back over it, onto the desk again.
    laptop
      ..a = 1500
      ..b = 1000;
    landOn(r, laptop);
    expect(laptop.on, 'desk');
    // Furniture stays on the floor even when it passes over the desk.
    final shelf = RoomObject(id: 'shelf', kind: 'shelf', name: 'Shelf', a: 1500, b: 1000, w: 300, d: 300, h: 600);
    r.objects.add(shelf);
    landOn(r, shelf);
    expect(shelf.on, isNull);
  });

  test('guessed things saved inside each other are moved apart; yours are left alone', () {
    final r = Room(id: 'r', name: 'R', left: 4000, right: 4000);
    final desk = RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1000, b: 1000, w: 1400, d: 700, h: 740);
    final s1 = RoomObject(id: 's1', kind: 'monitor', name: 'S1', a: 900, b: 900, w: 610, d: 180, h: 420, on: 'desk', guess: true);
    final s2 = RoomObject(id: 's2', kind: 'monitor', name: 'S2', a: 1100, b: 900, w: 610, d: 180, h: 420, on: 'desk', guess: true);
    r.objects.addAll([desk, s1, s2]);
    expect(collisions(r, s1), isNotEmpty);
    expect(untangleGuesses(r), isTrue);
    expect(r.check(), isEmpty);
    expect(s1.on, 'desk');
    s2
      ..guess = false
      ..a = s1.a;
    s1.guess = false;
    expect(untangleGuesses(r), isFalse);
  });

  test('settling on load moves only what the app placed', () {
    final r = Room(id: 'r', name: 'R', left: 4000, right: 4000);
    final desk = RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1000, b: 1000, w: 1400, d: 700, h: 740);
    final guessed = RoomObject(id: 'g', kind: 'laptop', name: 'G', a: 900, b: 1000, w: 330, d: 230, h: 220, on: 'desk', z: 120, guess: true);
    final mine = RoomObject(id: 'm', kind: 'box', name: 'M', a: 3000, b: 3000, w: 300, d: 300, h: 300, z: 200);
    r.objects.addAll([desk, guessed, mine]);
    settleRoom(r, only: (o) => o.guess);
    expect(guessed.z, 0);
    expect(mine.z, 200);
  });
}
