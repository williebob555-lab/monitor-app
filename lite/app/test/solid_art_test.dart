import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'dart:ui' show Size;
import 'package:monitor_lite/src/room/pixel_profiles.dart';
import 'package:monitor_lite/src/room/scene.dart';
import 'package:monitor_lite/src/room/solid_art.dart';

void main() {
  // These check exact colours and depth; the pixel-art grade is checked on its own.
  setUp(() => pixelGrade = false);
  tearDown(() => pixelGrade = true);
  test(
    'the pixel renderer resolves overlap by depth in either input order',
    () async {
      const size = ui.Size(80, 80);
      const camera = RoomCamera(target: (0, 0, 0), yaw: 270, pitch: 0, zoom: 1);
      SolidFace surface(double depth, double top, double height, int ink) => (
        geometry: Face('front', (30, depth, top), (-60, 0, 0), (0, 0, -height)),
        colour: ui.Color(ink),
        artwork: null,
        grain: false,
        hairline: false,
        glass: null,
      );
      final back = surface(0, 38, 60, 0xff2349bb);
      final front = surface(10, 4, 8, 0xffdc9c38);
      for (final faces in [
        [back, front],
        [front, back],
      ]) {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder)..translate(40, 40);
        paintSolidArt(canvas, size, camera, faces);
        final picture = recorder.endRecording();
        final image = await picture.toImage(80, 80);
        final pixels = (await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        ))!;
        expect(pixels.getUint32((40 * 80 + 40) * 4), 0xdc9c38ff);
        expect(pixels.getUint32((28 * 80 + 40) * 4), 0x2349bbff);
        image.dispose();
        picture.dispose();
      }
    },
  );

  test('an open triangle mesh is rejected while a closed mesh renders from front and back', () {
    ShapeDef tetrahedron(List<List<int>> indices) => ShapeDef(
      id: 'test-solid',
      name: 'Test solid',
      kind: 'box',
      size: (80, 80, 80),
      parts: [
        ShapePart(id: 'body', shape: 'box', at: (0, 0, 0), size: (80, 80, 80)),
      ],
      extra: {
        'x-pixel-meshes': [
          {
            'part': 'body',
            'vertices': [
              [0, 0, 0],
              [1, 0, 0],
              [.5, 1, 0],
              [.5, .5, 1],
            ],
            'triangles': indices,
          },
        ],
      },
    );
    final open = tetrahedron([
      [0, 2, 1],
      [0, 1, 3],
      [0, 3, 2],
    ]);
    expect(PixelProfiles.of(open).problems.single, contains('closed'));
    final shape = tetrahedron([
      [0, 2, 1],
      [0, 1, 3],
      [0, 3, 2],
      [1, 2, 3],
    ]);
    final solid = PixelProfiles.of(shape);
    final object = RoomObject(
      id: shape.id,
      kind: 'box',
      name: shape.name,
      a: 100,
      b: 100,
      w: 80,
      d: 80,
      h: 80,
    );
    final room = Room(id: 'test', name: 'Test')
      ..shapes = ShapeLibrary({shape.id: shape});
    final part = boxesOf(room, object).single;
    expect(solid.problems, isEmpty);
    for (final yaw in [90.0, 270.0]) {
      final faces = solid.faces(
        part,
        RoomCamera(target: part.centre, yaw: yaw, pitch: 15, zoom: 1),
      );
      expect(faces, isNotEmpty);
      expect(faces.every((f) => f.corners.length == 3), isTrue);
    }
  });

  test(
    'a lit bevel on a wooden profile keeps the rim in its material range',
    () async {
      final shape = ShapeDef(
        id: 'test-wood',
        name: 'Test wood',
        kind: 'box',
        size: (100, 42, 100),
        parts: [
          ShapePart(
            id: 'body',
            shape: 'box',
            at: (0, 0, 0),
            size: (100, 42, 100),
            color: 'orange.1',
            faces: {'front': 'wood'},
          ),
        ],
        extra: {
          'x-pixel-profiles': [
            {
              'part': 'body',
              'bevel': .25,
              'outline': [
                [0, 0],
                [1, 0],
                [1, 1],
                [0, 1],
              ],
            },
          ],
        },
      );
      final object = RoomObject(
        id: 'wood',
        kind: 'box',
        name: shape.name,
        a: 120,
        b: 120,
        w: 100,
        d: 42,
        h: 100,
        shape: shape.id,
      );
      final room = Room(id: 'r', name: 'Room')
        ..shapes = ShapeLibrary({shape.id: shape})
        ..objects.add(object);
      final recorder = ui.PictureRecorder();
      RoomPainter(
        room: room,
        cam: const RoomCamera(
          target: (120, 120, 50),
          yaw: 302,
          pitch: 44,
          zoom: 1,
        ),
        live: RoomLive(
          level: (_) => null,
          value: (_, _) => null,
          name: (_) => null,
        ),
        panels: const {},
        shell: false,
        tags: false,
      ).paint(ui.Canvas(recorder), const ui.Size(160, 160));
      final picture = recorder.endRecording();
      final image = await picture.toImage(160, 160);
      final pixels = (await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      ))!;
      final colours = {
        for (var i = 0; i < pixels.lengthInBytes; i += 4) pixels.getUint32(i),
      };
      expect(colours.any((c) => c >>> 24 > 110), isTrue);
      expect(colours, isNot(contains(0xf28a45ff)));
      image.dispose();
      picture.dispose();
    },
  );

  test(
    'a live display and the rear camera do not appear on the same face',
    () async {
      final shape = ShapeDef(
        id: 'test-device',
        name: 'Test device',
        kind: 'phone',
        size: (80, 100, 12),
        tags: ['fine detail'],
        parts: [
          ShapePart(
            id: 'body',
            shape: 'box',
            at: (0, 0, 3),
            size: (80, 100, 9),
            color: 'grey.4',
            faces: {'top': 'glass'},
          ),
          ShapePart(
            id: 'rear-lens',
            shape: 'box',
            at: (0, -25, 0),
            size: (25, 18, 4),
            color: 'amber.4',
          ),
        ],
      );
      final phone = RoomObject(
        id: 'phone',
        kind: 'phone',
        name: shape.name,
        a: 90,
        b: 90,
        w: 80,
        d: 100,
        h: 12,
        shape: shape.id,
        observes: 'host',
      );
      final room = Room(id: 'r', name: 'Room')
        ..shapes = ShapeLibrary({shape.id: shape})
        ..objects.add(phone);

      Future<Set<int>> colours(double pitch) async {
        final recorder = ui.PictureRecorder();
        RoomPainter(
          room: room,
          cam: RoomCamera(target: (90, 90, 6), yaw: 125, pitch: pitch, zoom: 1),
          live: RoomLive(
            level: (_) => Level.ok,
            value: (_, _) => null,
            name: (_) => null,
          ),
          panels: const {},
          shell: false,
          tags: false,
        ).paint(ui.Canvas(recorder), const ui.Size(170, 170));
        final picture = recorder.endRecording();
        final image = await picture.toImage(170, 170);
        final pixels = (await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        ))!;
        final data = {
          for (var i = 0; i < pixels.lengthInBytes; i += 4) pixels.getUint32(i),
        };
        image.dispose();
        picture.dispose();
        return data;
      }

      final front = await colours(75), rear = await colours(-75);
      expect(front, contains(0x1c1f24ff));
      expect(front, isNot(contains(0xf5c542ff)));
      expect(rear, contains(0xf5c542ff));
      expect(rear, isNot(contains(0x1c1f24ff)));
    },
  );

  test('the whole room shares one depth buffer: the nearer object wins, is outlined, and is what a tap finds', () async {
    const size = ui.Size(80, 80);
    const camera = RoomCamera(target: (0, 0, 0), yaw: 270, pitch: 0, zoom: 1);
    SolidFace surface(double depth, double top, double height, int ink) => (
      geometry: Face('front', (30, depth, top), (-60, 0, 0), (0, 0, -height)),
      colour: ui.Color(ink),
      artwork: null,
      grain: false,
      hairline: false,
      glass: null,
    );
    // A wall (owner -1, never outlined) behind object 0, with object 1 in front.
    final wall = SceneSurface(surface(-20, 40, 80, 0xff445566), -1);
    final back = SceneSurface(surface(0, 38, 60, 0xff2349bb), 0);
    final front = SceneSurface(surface(10, 4, 8, 0xffdc9c38), 1);
    for (final order in [
      [wall, back, front],
      [front, back, wall],
    ]) {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder)..translate(40, 40);
      final hits = paintScene(canvas, size, camera, order, edge: (owner) => 0xff17131f);
      final picture = recorder.endRecording();
      final image = await picture.toImage(80, 80);
      final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
      expect(pixels.getUint32((40 * 80 + 40) * 4), 0xdc9c38ff);
      expect(pixels.getUint32((28 * 80 + 40) * 4), 0x2349bbff);
      // The front object's edge against the one behind it is outlined.
      expect(pixels.getUint32((36 * 80 + 40) * 4), 0x17131fff);
      expect(hits.at(0, 0), 1);
      expect(hits.at(0, -12), 0);
      expect(hits.at(0, -39), -1);
      image.dispose();
      picture.dispose();
    }
  });

  test('the pixel-art grade lifts black out of the dark and keeps colours in bands', () {
    pixelGrade = true;
    final black = gradePixel(0xff0b0c0e), white = gradePixel(0xfff7f8f9);
    int lum(int c) => ((c >> 16) & 255) + ((c >> 8) & 255) + (c & 255);
    expect(lum(black), greaterThan(3 * 30), reason: 'black paint reads as a deep shade, not a hole');
    expect(lum(white), greaterThan(3 * 220));
    // Colour is not pushed: a grey stays near grey.
    final grey = gradePixel(0xff5c646e);
    final ch = [grey >> 16 & 255, grey >> 8 & 255, grey & 255];
    expect(ch.reduce((a, b) => a > b ? a : b) - ch.reduce((a, b) => a < b ? a : b), lessThan(30));
  });

  test('the grade never tints a grey: no green or teal specks from rounding', () {
    for (var v = 8; v < 250; v += 1) {
      // A true grey stays grey: only the slight cool/warm lean, never a
      // whole step between channels.
      final g = gradePixel(0xff000000 | v << 16 | v << 8 | v);
      final ch = [g >> 16 & 255, g >> 8 & 255, g & 255];
      expect(ch.reduce(math.max) - ch.reduce(math.min), lessThanOrEqualTo(10), reason: v.toRadixString(16));
      // A bluish palette grey keeps its channel order (blue >= green >= red).
      final t = gradePixel(0xff000000 | v << 16 | (v + 2).clamp(0, 255) << 8 | (v + 6).clamp(0, 255));
      expect((t >> 16 & 255) <= (t >> 8 & 255) && (t >> 8 & 255) <= (t & 255), isTrue, reason: v.toRadixString(16));
    }
  });

  test('an art pixel is a whole number of device pixels at any screen', () {
    for (final dpr in [1.0, 2.0, 2.625, 2.75, 3.0, 3.5]) {
      for (final side in [360.0, 412.0, 600.0, 800.0, 1280.0]) {
        final n = RoomPainter.snapPixel(RoomPainter.pixelFor(Size(side, side)), dpr) * dpr;
        expect((n - n.round()).abs(), lessThan(1e-9), reason: 'dpr $dpr, $side px');
        expect(n, greaterThanOrEqualTo(1));
      }
    }
  });
}
