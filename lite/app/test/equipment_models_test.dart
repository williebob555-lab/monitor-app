import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/panel_art.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';

void main() {
  late ShapeLibrary library;
  setUpAll(() {
    final source = File('assets/shapes/library.json').readAsStringSync();
    final (shapes, problems) = parseShapeSet(jsonDecode(source));
    expect(problems, isEmpty);
    library = ShapeLibrary({for (final shape in shapes) shape.id: shape});
  });

  test('the original BX5a has deep driver and vent recesses and three rear connectors', () {
    final shape = library['m-audio-bx5a']!;
    final ports = shapePorts(shape);
    expect(ports.map((p) => (p.id, p.kind)), [
      ('input', 'xlr3'),
      ('trs-in', 'jack-635'),
      ('ac-in', 'iec-c14'),
    ]);
    expect(ports.map((p) => p.dir), everyElement((0.0, -1.0, 0.0)));
    expect(ports.first.at.$1, greaterThan(ports[1].at.$1));
    expect(checkPortSurfaces(shape), isEmpty);

    final room = Room(id: 'bx5a-test', name: 'BX5a')..shapes = library;
    final speaker = _placed(shape, 'speaker', 500, 500);
    room.objects.add(speaker);
    final solids = ShapeSolids.of(shape);
    List<Face> viewFrom(double yaw) {
      final camera = RoomCamera(
        target: (500, 500, 125),
        yaw: yaw,
        pitch: 0,
        zoom: 1,
      );
      return [
        for (final part in boxesOf(room, speaker))
          ...solids.faces(part, camera),
      ];
    }

    final back = viewFrom(90);
    final vent = _hitY(back, 499.8, 190.7);
    final plate = _hitY(back, 465, 160);
    expect(
      vent - plate,
      greaterThan(100),
      reason: 'The duct continues into the full cabinet.',
    );
    final lip = _hitY(back, 464.7, 190.7);
    expect(lip, lessThan(plate));

    final front = viewFrom(270);
    final cabinetLip = _hitY(front, 502.3, 247.4, fromFront: true);
    final insetBaffle = _hitY(front, 560, 203.8, fromFront: true);
    expect(
      cabinetLip - insetBaffle,
      inExclusiveRange(1.2, 4),
      reason: 'The dark baffle sits just behind the rounded cabinet lip.',
    );
    final surround = _hitY(front, 559.9, 84.2, fromFront: true);
    final outerCone = _hitY(front, 540.0, 84.2, fromFront: true);
    final innerCone = _hitY(front, 520.45, 84.2, fromFront: true);
    expect(surround - outerCone, greaterThan(9));
    expect(outerCone - innerCone, greaterThan(8));
  });

  test(
    'warehouse wire decks offer four distinct supports at their actual height',
    () {
      final shape = library['warehouse-wire-shelf']!;
      expect(checkShapeReality(shape), isEmpty);
      final surfaces = shape.snaps
          .where((snap) => snap.kind == 'surface')
          .toList();
      expect(surfaces.map((s) => s.at.$3), [158, 568, 978, 1388]);
      for (final snap in surfaces) {
        final wire = shape.parts.singleWhere(
          (part) => part.id == '${snap.id}-wire-deck',
        );
        expect(wire.at.$3 + wire.size.$3, snap.at.$3);
        expect(snap.size!.$2, lessThan(wire.size.$2));
      }
      final room = Room(id: 'shelf-test', name: 'Shelf')..shapes = library;
      final shelf = _placed(shape, 'shelf', 800, 600);
      final bx = _placed(library['m-audio-bx5a']!, 'speaker', 800, 600)
        ..on = shelf.id;
      room.objects.addAll([shelf, bx]);
      expect(room.baseOf(bx), surfaces.last.at.$3);
      expect(room.check(), isEmpty);
    },
  );

  test(
    'adjacent triangles read the same material coordinates at their seam',
    () {
      final art = FacePixels(
        2,
        2,
        Uint8List.fromList([
          210,
          40,
          30,
          255,
          35,
          140,
          80,
          255,
          100,
          40,
          170,
          255,
          235,
          165,
          30,
          255,
        ]),
      );
      final upper = art.project((0, 0), (1, 0), (1, 1));
      final lower = art.project((0, 0), (1, 1), (0, 1));
      expect(upper.sample(.5, .25, 0), 0xff238c50);
      expect(lower.sample(.25, .45, 0), 0xff6428aa);
      expect(upper.sample(0, .75, 0), lower.sample(.75, 0, 0));
    },
  );

  test('furniture parts are attached and supported from the floor', () {
    for (final id in [
      'maple-studio-worktable',
      'walnut-display-table',
      'claret-display-case',
      'walnut-guitar-wall',
    ]) {
      final shape = library[id]!;
      expect(checkShapeReality(shape).map((p) => p.text), isEmpty, reason: id);
    }
  });

  test(
    'the DM3 has nine faders and the published rear input and output banks',
    () {
      final shape = library['yamaha-dm3']!;
      expect(
        shape.parts.where((p) => p.id.startsWith('fader-cap-')),
        hasLength(9),
      );
      final ports = shapePorts(shape);
      expect(ports.where((p) => p.kind == 'xlr3'), hasLength(24));
      expect(ports.where((p) => p.kind == 'jack-635'), hasLength(4));
      final rear = ports.first.dir;
      expect(rear.$2, lessThan(-.95));
      expect(rear.$3, inExclusiveRange(.2, .3));
      final room = Room(id: 'dm3-contour', name: 'DM3 profile')
        ..shapes = library;
      final mixer = _placed(shape, 'dm3', 500, 500);
      room.objects.add(mixer);
      final section = boxesOf(
        room,
        mixer,
      ).singleWhere((box) => box.part == 'section-drawn-chassis');
      const side = RoomCamera(
        target: (500, 500, 70),
        yaw: 0,
        pitch: 0,
        zoom: 1,
      );
      final joints = ShapeSolids.of(shape)
          .faces(section, side)
          .expand((face) => face.corners);
      expect(
        joints.any((p) => (p.$2 - 328.7).abs() < .5 && (p.$3 - 136).abs() < .2),
        isTrue,
      );
      expect(
        joints.where((p) => p.$2 < 290).map((p) => p.$3),
        everyElement(lessThan(10)),
      );
      expect(checkShapeReality(shape).map((p) => p.text), isEmpty);
    },
  );

  test('Mother-32 patch cords leave perpendicular to the angled panel', () {
    final shape = library['moog-mother-32']!;
    final room = Room(id: 'patch-panel', name: 'Mother-32')..shapes = library;
    final instrument = _placed(shape, 'mother-32', 600, 600)..rot = 32;
    room.objects.add(instrument);
    final casework = boxesOf(
      room,
      instrument,
    ).singleWhere((box) => box.part == 'metal-desktop-shell');
    final panel = casework.faces().singleWhere((face) => face.side == 'top');
    final ports = shapePorts(shape).where((p) => p.id.startsWith('patch-'));
    expect(ports, hasLength(32));
    expect(panel.normal.$3, lessThan(.99));
    for (final port in ports) {
      final (at, dir) = portInRoom(room, instrument, port.id)!;
      final (nx, ny, nz) = panel.normal;
      expect(dir.$1 * nx + dir.$2 * ny + dir.$3 * nz, closeTo(1, .000001));
      final (a, b, z) = panel.origin;
      final offset = (at.$1 - a) * nx + (at.$2 - b) * ny + (at.$3 - z) * nz;
      expect(offset, inExclusiveRange(.1, 3.5));
    }
    expect(checkShapeReality(shape).map((p) => p.text), isEmpty);
  });

  test('the catalog monitor pedestal supports a BX5a at the rubber feet', () {
    final shape = library['konig-meyer-26740']!;
    final room = Room(id: 'listening-test', name: 'Listening')
      ..shapes = library;
    final pedestal = _placed(shape, 'monitor-pedestal', 700, 600);
    final monitor = _placed(library['m-audio-bx5a']!, 'monitor', 700, 600)
      ..on = pedestal.id;
    room.objects.addAll([pedestal, monitor]);
    expect(room.baseOf(monitor), 1050);
    expect(room.check(), isEmpty);
    for (final id in [
      'on-stage-ks7190',
      'konig-meyer-26740',
      'auralex-propanel-b224-obsidian',
    ]) {
      expect(
        checkShapeReality(library[id]!).map((p) => p.text),
        isEmpty,
        reason: id,
      );
    }
  });

  Room tecmojoAssembly() {
    final room = Room(
      id: 'tecmojo-16u-sample',
      name: 'Tecmojo rack configuration',
      left: 1500,
      right: 1470,
      height: 1550,
      floor: 'planks-oak',
      wallLeft: 'paint-blue',
      wallRight: 'wood-panels',
    )..shapes = library;
    final rack = _placed(
      library['tecmojo-11120102-16u']!,
      'audio-rack',
      640,
      470,
    )..units = 16;
    rack.slots.add(
      RackSlot(u: (10, 10), name: 'MOTU 828 (2024)', product: 'motu-828-2024'),
    );
    room.objects.add(rack);
    final shelfShape = library['tecmojo-11120102-shelf-supported']!;
    for (final u in [4, 7]) {
      final shelf = _placed(shelfShape, 'shelf-U$u', rack.a, rack.b)
        ..on = rack.id
        ..z = .4 + (u - 1) * rackUnitMm - room.topOf(rack);
      room.objects.add(shelf);
      if (u == 7) {
        final pedal = _placed(
          library['line-6-pod-go']!,
          'pod-go',
          rack.a,
          rack.b + 78.1,
        )..on = shelf.id;
        room.objects.add(pedal);
      }
    }
    return room;
  }

  test('the separate Tecmojo shelf spans both rail planes with its included supports', () {
    final room = tecmojoAssembly();
    expect(room.check(), isEmpty);
    final frame = library['tecmojo-11120102-16u']!;
    final shelf = library['tecmojo-11120102-shelf-supported']!;
    final rack = room.objects.first;
    final slot = rack.slots.single;
    final unit = mountedSlot(room, rack, slot);
    expect(
      unit,
      isNotNull,
      reason: 'A nominal 1U model fits after serialization.',
    );
    final body = boxesOf(
      room,
      unit!,
    ).singleWhere((part) => part.part == 'steel-chassis');
    expect(body.d, greaterThan(290));
    expect(room.baseOf(unit), closeTo(.4 + 9 * rackUnitMm, .001));
    final flange = frame.parts.singleWhere(
      (part) => part.id == 'left-front-tapped-flange',
    );
    final ear = boxesOf(
      room,
      unit,
    ).singleWhere((part) => part.part == 'faceplate');
    expect(
      ear.b - ear.d / 2,
      closeTo(rack.b + flange.at.$2 + flange.size.$2 / 2, .1),
    );
    final cover = frame.parts.singleWhere(
      (part) => part.id == 'inset-cover-left',
    );
    final rim = frame.parts.singleWhere((part) => part.id == 'upper-left-rail');
    expect(
      rim.at.$3 + rim.size.$3 - cover.at.$3 - cover.size.$3,
      greaterThan(8),
    );
    expect(checkShapeReality(shelf).map((problem) => problem.text), isEmpty);
    final railY = frame.snaps.singleWhere((snap) => snap.kind == 'rack').at.$2;
    final rails = shelf.snaps.where((snap) => snap.kind == 'rack');
    expect(rails.map((snap) => snap.at.$2), [railY, -railY]);
    final shelfEar = shelf.parts.singleWhere((part) => part.id == 'left-ear');
    expect(shelfEar.at.$2 - shelfEar.size.$2 / 2, closeTo(railY, .1));
    final bend = shelf.parts.singleWhere(
      (part) => part.id == 'left-inside-bend',
    );
    final deck = shelf.parts.singleWhere((part) => part.id == 'vented-tray');
    final wall = shelf.parts.singleWhere((part) => part.id == 'left-sidewall');
    expect(bend.at.$3, lessThan(deck.at.$3 + deck.size.$3));
    expect(
      bend.at.$1 - bend.size.$1 / 2,
      lessThan(wall.at.$1 + wall.size.$1 / 2),
    );
    final shelfScrew = shelf.parts.singleWhere(
      (part) => part.id == 'left-mounting-screw-0',
    );
    expect(shelfScrew.at.$1, closeTo(-232.55, .1));
    expect(
      shelfScrew.at.$2 + shelfScrew.size.$2 / 2,
      greaterThan(shelfEar.at.$2 + shelfEar.size.$2 / 2),
    );
    for (final id in ['top-front-beam', 'bottom-front-beam']) {
      final plate = frame.parts.singleWhere((part) => part.id == id);
      expect(plate.size.$2, lessThan(3));
      expect(plate.at.$2 - plate.size.$2 / 2, closeTo(railY, .1));
      expect(
        frame.parts.where(
          (part) => part.id.startsWith(id) && part.id.contains('screw'),
        ),
        hasLength(4),
      );
    }
    expect(
      room.baseOf(room.object('pod-go')!),
      closeTo(.4 + 6 * rackUnitMm + 5, .001),
    );
  });

  final rackPreview = Platform.environment['OWNED_RACK_SHOT'];
  testWidgets(
    'Tecmojo and owned gear mounting preview',
    skip: rackPreview == null,
    (tester) async {
      await tester.runAsync(Textures.loadAll);
      await tester.runAsync(Textures.loadShapeFaces);
      final room = tecmojoAssembly();
      final rack = room.objects.first;
      final slot = rack.slots.single;
      final panel = PanelArt.bundledFor(slot)!;
      const view = Size(730, 720);
      const camera = RoomCamera(
        target: (640, 490, 405),
        yaw: 239,
        pitch: 24,
        zoom: .69,
      );
      await _capture(
        tester,
        room,
        camera,
        view,
        rackPreview!,
        panels: {RoomPainter.slotKey(rack, slot): panel},
      );
    },
  );

  final rearRackPreview = Platform.environment['OWNED_RACK_REAR_SHOT'];
  testWidgets(
    'Tecmojo rear mount and 828 chassis preview',
    skip: rearRackPreview == null,
    (tester) async {
      await tester.runAsync(Textures.loadAll);
      await tester.runAsync(Textures.loadShapeFaces);
      final room = tecmojoAssembly()..layout = 'open';
      const view = Size(730, 720);
      const camera = RoomCamera(
        target: (640, 490, 405),
        yaw: 45,
        pitch: 29,
        zoom: .69,
      );
      await _capture(tester, room, camera, view, rearRackPreview!);
    },
  );

  final catalogPreview = Platform.environment['CATALOG_SHOT'];

  testWidgets(
    'listening and synth display with catalog products',
    skip: catalogPreview == null,
    (tester) async {
      await tester.runAsync(Textures.loadAll);
      await tester.runAsync(Textures.loadShapeFaces);
      final room = Room(
        id: 'catalog-sample',
        name: 'Listening and synth display',
        left: 3100,
        right: 2060,
        height: 2370,
        floor: 'planks-oak',
        wallLeft: 'paint-blue',
        wallRight: 'wood-panels',
      )..shapes = library;
      RoomObject put(
        String shape,
        String id,
        double a,
        double b, {
        double z = 0,
        double rot = 0,
        RoomObject? on,
      }) {
        final object = _placed(library[shape]!, id, a, b)
          ..z = z
          ..rot = rot
          ..on = on?.id;
        room.objects.add(object);
        return object;
      }

      for (final (i, a) in [430.0, 1160.0, 1890.0, 2620.0].indexed) {
        put('auralex-propanel-b224-obsidian', 'panel-$i', a, 25.4, z: 795);
      }
      final left = put('konig-meyer-26740', 'left-stand', 475, 412);
      final right = put('konig-meyer-26740', 'right-stand', 2525, 412);
      put('m-audio-bx5a', 'left-bx5a', left.a, left.b, on: left);
      put('m-audio-bx5a', 'right-bx5a', right.a, right.b, on: right);
      final worktop = put(
        'maple-studio-worktable',
        'demo-worktable',
        1440,
        915,
      );
      put('yamaha-dm3', 'demo-dm3', 1020, 935, on: worktop);
      put('moog-mother-32', 'demo-moog', 1705, 990, rot: 8, on: worktop);
      put('on-stage-ks7190', 'keyboard-stand', 2525, 1515, rot: 12);
      put('rug-diamond', 'floor-rug', 1590, 1430);
      expect(room.check(), isEmpty);
      const camera = RoomCamera(
        target: (1490, 745, 1060),
        yaw: 245,
        pitch: 27,
        zoom: .295,
      );
      await _capture(
        tester,
        room,
        camera,
        const Size(1090, 800),
        catalogPreview!,
      );
    },
  );

  final furniturePreview = Platform.environment['FURNITURE_SHOT'];

  testWidgets(
    'studio furniture with gear placed in it',
    skip: furniturePreview == null,
    (tester) async {
      await tester.runAsync(Textures.loadAll);
      await tester.runAsync(Textures.loadShapeFaces);
      final room = Room(
        id: 'furniture',
        name: 'Studio furniture',
        left: 4140,
        right: 2620,
        height: 2330,
        floor: 'planks-oak',
        wallLeft: 'paint-blue',
        wallRight: 'wood-panels',
      )..shapes = library;
      RoomObject put(
        String id,
        String shape,
        double a,
        double b, {
        double z = 0,
        RoomObject? on,
      }) {
        final object = _placed(library[shape]!, id, a, b)
          ..z = z
          ..on = on?.id;
        room.objects.add(object);
        return object;
      }

      final wall = put('guitar-wall', 'walnut-guitar-wall', 1010, 179);
      final casework = put('showcase', 'claret-display-case', 2320, 252);
      final worktable = put('worktable', 'maple-studio-worktable', 3350, 1180);
      final riser = put('display-table', 'walnut-display-table', 1650, 1650);
      put(
        'hanging-bass',
        'schecter-stiletto-studio-5',
        wall.a,
        wall.b + 16,
        z: 773 - wall.h,
        on: wall,
      );
      put('speaker-left', 'm-audio-bx5a', 2910, 1145, on: worktable);
      put('speaker-right', 'm-audio-bx5a', 3710, 1145, on: worktable);
      put('pedal', 'line-6-pod-go', 3310, 1270, on: worktable);
      put('showcase-speaker', 'm-audio-bx5a', 2290, 245, z: -395, on: casework);
      put('showcase-pedal', 'line-6-pod-go', 2290, 247, z: -790, on: casework);
      put('display-amp', 'fender-rumble-40-v3', 1650, 1650, on: riser);
      put('rug', 'rug-diamond', 1050, 1110);
      expect(room.check(), isEmpty);
      const view = Size(1130, 815);
      const camera = RoomCamera(
        target: (2000, 1030, 1100),
        yaw: 248,
        pitch: 26,
        zoom: .249,
      );
      await _capture(tester, room, camera, view, furniturePreview!);
    },
  );

  final preview = Platform.environment['MODELS_SHOT'];
  testWidgets(
    'warehouse assets in an in-room art preview',
    skip: preview == null,
    (tester) async {
      final loader = FontLoader('Inter')
        ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'));
      await tester.runAsync(loader.load);
      await tester.runAsync(Textures.loadAll);
      await tester.runAsync(Textures.loadShapeFaces);
      final room = Room(
        id: 'models',
        name: 'Equipment models',
        left: 2250,
        right: 1950,
        height: 2250,
        floor: 'planks-oak',
        wallLeft: 'paint-blue',
        wallRight: 'wood-panels',
      )..shapes = library;
      final shelf = _placed(
        library['warehouse-wire-shelf']!,
        'wire-shelf',
        880,
        485,
      );
      RoomObject put(
        String shape,
        String id,
        double a,
        double b, {
        double z = 0,
        String? on,
      }) => _placed(library[shape]!, id, a, b)
        ..z = z
        ..on = on;
      room.objects.addAll([
        shelf,
        put('m-audio-bx5a', 'speaker-left', 585, 500, z: -410, on: shelf.id),
        put('m-audio-bx5a', 'speaker-right', 1110, 500, z: -410, on: shelf.id),
        put('line-6-pod-go', 'pedal', 888, 485, z: -820, on: shelf.id),
        put('fender-rumble-40-v3', 'amp', 1470, 1075),
        put('rug-diamond', 'rug', 930, 1310),
      ]);
      const view = Size(850, 690);
      final camera = roomViewpoint(
        room,
        view.width,
        view.height,
        yaw: 235,
        pitch: 28,
      ).withZoom(.285);
      await _capture(tester, room, camera, view, preview!);
    },
  );
}

Future<void> _capture(
  WidgetTester tester,
  Room room,
  RoomCamera camera,
  Size view,
  String path, {
  Map<String, PanelArt> panels = const {},
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = view;
  addTearDown(tester.view.reset);
  final pictureKey = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: pictureKey,
      child: CustomPaint(
        size: view,
        painter: RoomPainter(
          room: room,
          cam: camera,
          tags: false,
          panels: panels,
          dpr: 1,
          live: RoomLive(
            level: (_) => Level.ok,
            value: (_, _) => null,
            name: (_) => null,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.runAsync(() async {
    final picture =
        pictureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await picture.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

RoomObject _placed(ShapeDef shape, String id, double a, double b) {
  final (w, d, h) = shape.size;
  return RoomObject(
    id: id,
    kind: shape.kind,
    name: shape.name,
    shape: shape.id,
    a: a,
    b: b,
    w: w,
    d: d,
    h: h,
  );
}

double _hitY(List<Face> faces, double x, double z, {bool fromFront = false}) {
  final hits = <double>[];
  for (final face in faces) {
    final (nx, ny, nz) = face.normal;
    if (ny.abs() < 1e-8) continue;
    final silhouette = ui.Path()
      ..addPolygon([
        for (final (a, _, z) in face.corners) ui.Offset(a, z),
      ], true);
    if (!silhouette.contains(ui.Offset(x, z))) continue;
    final (a, b, h) = face.origin;
    hits.add(b - (nx * (x - a) + nz * (z - h)) / ny);
  }
  expect(hits, isNotEmpty);
  return hits.reduce(fromFront ? math.max : math.min);
}
