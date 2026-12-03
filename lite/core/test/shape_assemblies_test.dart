import 'dart:math' as math;

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  Map<String, Object?> draft(String face, {double x = 35, double depth = 9}) =>
      {
        'assembly': 'recessed-socket',
        'id': 'input-box',
        'name': 'Input box',
        'size': [100, 60, 35],
        'material': 'black-metal',
        'socket': {
          'face': face,
          'at': [x, 17],
          'diameter': 6.35,
          'depth': depth,
          'kind': 'jack-635',
        },
      };

  for (final front in [true, false]) {
    test(
        'assembled socket has clear depth and a matching port on the ${front ? 'front' : 'back'}',
        () {
      final problems = <String>[];
      final json =
          compileShapeAssembly(draft(front ? 'front' : 'back'), problems);
      expect(problems, isEmpty);
      expect(json, isNotNull);
      expect(json!.containsKey('assembly'), isFalse);
      final shape = ShapeDef.parse(json, problems)!;
      expect(problems, isEmpty);
      expect(checkShapeReality(shape), isEmpty);

      final room = Room(id: 'test-room', name: 'Room')
        ..shapes = ShapeLibrary({shape.id: shape});
      final object = RoomObject(
        id: 'box',
        kind: shape.kind,
        name: shape.name,
        shape: shape.id,
        a: 200,
        b: 200,
        w: 100,
        d: 60,
        h: 35,
      );
      final port = shapePorts(shape).single;
      expect(port.at, (-15, front ? 30 : -30, 17));
      expect(port.dir, (0, front ? 1 : -1, 0));
      final camera = RoomCamera(
          target: (200, 200, 17), yaw: front ? 270 : 90, pitch: 0, zoom: 1);
      final solids = ShapeSolids.of(shape);
      final faces = [
        for (final part in boxesOf(room, object)) ...solids.faces(part, camera)
      ];

      final x = object.a - port.at.$1;
      final nearSocket =
          _nearestY(faces, x + .3, port.at.$3 + .47, front: front);
      final plate = _nearestY(faces, x + 8, port.at.$3 + .47, front: front);
      expect(plate, closeTo(200 + (front ? 30 : -30), .001));
      expect(nearSocket, closeTo(200 + (front ? 21.794 : -21.794), .001));
    });
  }

  test('a socket that loses its rim or passes through the enclosure is refused',
      () {
    for (final input in [draft('front', x: 1), draft('back', depth: 60)]) {
      final problems = <String>[];
      expect(compileShapeAssembly(input, problems), isNull);
      expect(problems.single, contains('must fit'));
    }
  });
}

double _nearestY(List<Face> faces, double x, double z, {required bool front}) {
  final hits = <double>[];
  for (final face in faces) {
    final [a, b, c] = face.corners;
    final denominator =
        (b.$3 - c.$3) * (a.$1 - c.$1) + (c.$1 - b.$1) * (a.$3 - c.$3);
    if (denominator.abs() < 1e-8) continue;
    final u =
        ((b.$3 - c.$3) * (x - c.$1) + (c.$1 - b.$1) * (z - c.$3)) / denominator;
    final v =
        ((c.$3 - a.$3) * (x - c.$1) + (a.$1 - c.$1) * (z - c.$3)) / denominator;
    if (u >= 0 && v >= 0 && u + v <= 1) {
      hits.add(u * a.$2 + v * b.$2 + (1 - u - v) * c.$2);
    }
  }
  expect(hits, isNotEmpty);
  return hits.reduce(front ? math.max : math.min);
}
