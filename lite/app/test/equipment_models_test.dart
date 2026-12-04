import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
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
  String path,
) async {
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
          panels: const {},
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
