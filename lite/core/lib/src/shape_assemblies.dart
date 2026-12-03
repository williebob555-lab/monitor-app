import 'dart:math' as math;

import 'shape.dart';

/// Finishes shared by the form and by descriptions sent to the local model.
const shapeAssemblyFinishes = {
  'black-metal': ('Black metal', 'grey.6'),
  'dark-plastic': ('Dark plastic', 'grey.3'),
  'brushed-metal': ('Brushed metal', 'grey.9'),
};

const shapeAssemblyPrompt = '''
For a rectangular enclosure with one recessed round socket, you can give
measurements instead of writing vertices. Return one object like this:
{"assembly":"recessed-socket","id":"input-box","name":"Input box","kind":"box",
 "size":[100,60,35],"basis":"estimated","material":"black-metal",
 "socket":{"face":"front","at":[35,17],"diameter":6.35,"depth":9,"kind":"jack-635"}}
All dimensions are in mm. The socket center is [distance from the left
edge as you face the front, height from the bottom], even for a back
socket. Diameter is the clear opening. Depth is measured into that face.
Use front or back, and black-metal, dark-plastic or brushed-metal.
Leave the socket's connector kind out unless you know it.
Omit parts and other geometry when using an assembly. The app builds and
checks the solid, liner and optional port from those measurements.
''';

/// Expands authoring input into an ordinary version-1 shape file. Only the
/// result is shared in the room catalog.
Map<String, Object?>? compileShapeAssembly(
  Map<Object?, Object?> draft,
  List<String> problems,
) {
  const fields = {
    'assembly',
    'id',
    'name',
    'kind',
    'size',
    'basis',
    'sources',
    'maker',
    'model',
    'material',
    'socket',
  };
  if (draft['assembly'] != 'recessed-socket' ||
      draft.keys.any((k) => !fields.contains(k))) {
    problems
        .add('Use the recessed-socket assembly with its measurement fields.');
    return null;
  }
  final size = _numbers(draft['size'], 3);
  if (size == null || size.any((n) => n <= 0 || n > shapeMaxMm)) {
    problems
        .add('Enter three positive enclosure dimensions in mm, up to 6000 mm.');
    return null;
  }
  final finish = shapeAssemblyFinishes[draft['material']];
  if (finish == null) {
    problems
        .add('Choose a finish: black-metal, dark-plastic or brushed-metal.');
    return null;
  }
  final socket = draft['socket'];
  if (socket is! Map ||
      socket.keys.any(
        (k) => !const {'face', 'at', 'diameter', 'depth', 'kind'}.contains(k),
      )) {
    problems.add('The socket needs a face, center, diameter and depth.');
    return null;
  }
  final center = _numbers(socket['at'], 2);
  final face = socket['face'];
  final diameter = socket['diameter'];
  final enteredDepth = socket['depth'];
  if (center == null ||
      (face != 'front' && face != 'back') ||
      diameter is! num ||
      !diameter.isFinite ||
      diameter < 1 ||
      enteredDepth is! num ||
      !enteredDepth.isFinite ||
      enteredDepth < 1) {
    problems.add(
        'Choose a front or back socket, enter its center, and give it a diameter and depth of at least 1 mm.');
    return null;
  }
  final [width, length, height] = size;
  final [x, z] = center;
  final depth = enteredDepth.toDouble();
  final bore = diameter / 2;
  final wall = math.min(.8, bore * .25);
  final bevel = math.min(.6, depth * .2);
  final lip = bore + wall + bevel;
  if (x - lip <= 0 ||
      x + lip >= width ||
      z - lip <= 0 ||
      z + lip >= height ||
      depth >= length) {
    problems.add(
        'The socket and its rim must fit within the face and leave material behind the recess.');
    return null;
  }

  final front = face == 'front';
  final opening = front ? length : 0.0;
  final back = length - opening;
  double inward(double mm) => front ? opening - mm : opening + mm;
  final corners = [(0.0, 0.0), (width, 0.0), (width, height), (0.0, height)];
  final angles = [
    for (var i = 0; i < 24; i++) i * math.pi / 12,
    for (final (a, b) in corners) math.atan2(b - z, a - x) % (2 * math.pi),
  ]..sort();
  final around = [
    for (var i = 0; i < angles.length; i++)
      if (i == 0 || angles[i] - angles[i - 1] > 1e-9) angles[i],
  ];
  List<_Vertex> outer(double y) => [
        for (final angle in around) _edgeAt(angle, x, z, y, width, height),
      ];
  List<_Vertex> circle(double y, double radius) => [
        for (final angle in around)
          (x + radius * math.cos(angle), y, z + radius * math.sin(angle)),
      ];

  final box = _mesh([
    outer(back),
    outer(opening),
    circle(opening, lip),
    circle(inward(bevel), bore + wall),
    circle(inward(depth), bore + wall),
  ], (
    x,
    back,
    z
  ), (
    x,
    inward(depth),
    z
  ));

  // The visible sleeve has its own solid, with a seat at the back of the
  // recess. The small overlap seats the sleeve inside the enclosure wall.
  final linerOutside = bore + wall + .01;
  final linerBack = inward(depth);
  final linerMouth = inward(bevel);
  final linerFloor = inward(depth - math.min(wall, (depth - bevel) / 2));
  final linerSide = linerOutside * 2;
  final linerSize = [linerSide, depth - bevel, linerSide];
  final liner = _mesh([
    circle(linerBack, linerOutside),
    circle(linerMouth, linerOutside),
    circle(linerMouth, bore),
    circle(linerFloor, bore),
  ], (
    x,
    linerBack,
    z
  ), (
    x,
    linerFloor,
    z
  ));
  final linerOffset =
      (x - linerOutside, math.min(linerBack, linerMouth), z - linerOutside);
  final result = <String, Object?>{
    'v': 1,
    for (final key in ['id', 'name', 'sources', 'maker', 'model'])
      if (draft.containsKey(key)) key: draft[key],
    'kind': draft['kind'] ?? 'box',
    'basis': draft['basis'] ?? 'estimated',
    'size': size,
    'parts': [
      {
        'id': 'enclosure',
        'shape': 'box',
        'at': [0, 0, 0],
        'size': size,
        'color': finish.$2
      },
      {
        'id': 'socket-liner',
        'shape': 'box',
        'at': [
          x - width / 2,
          (linerBack + linerMouth - length) / 2,
          linerOffset.$3
        ],
        'size': linerSize,
        'color': 'grey.2'
      },
    ],
    'x-pixel-meshes': [
      _meshJson('enclosure', box, size, (0, 0, 0)),
      _meshJson('socket-liner', liner, linerSize, linerOffset),
    ],
    if (socket['kind'] != null)
      'ports': [
        {
          'id': 'socket',
          'kind': socket['kind'],
          'label': 'Socket',
          'at': [x - width / 2, opening - length / 2, z],
          'on': 'enclosure',
          'dir': [0, front ? 1 : -1, 0]
        },
      ],
  };
  problems.addAll(validateShape(result));
  return problems.isEmpty ? result : null;
}

typedef _Vertex = (double, double, double);
typedef _MeshData = (List<_Vertex>, List<List<int>>);

List<double>? _numbers(Object? values, int count) => values is List &&
        values.length == count &&
        values.every((n) => n is num && n.isFinite)
    ? [for (final n in values) (n as num).toDouble()]
    : null;

_Vertex _edgeAt(
    double angle, double x, double z, double y, double width, double height) {
  final dx = math.cos(angle), dz = math.sin(angle);
  final horizontal = (dx > 0 ? width - x : -x) / dx;
  final vertical = (dz > 0 ? height - z : -z) / dz;
  final step = math.min(horizontal.abs(), vertical.abs());
  return (
    (x + dx * step).clamp(0, width).toDouble(),
    y,
    (z + dz * step).clamp(0, height).toDouble()
  );
}

_MeshData _mesh(List<List<_Vertex>> rings, _Vertex first, _Vertex last) {
  final count = rings.first.length;
  final vertices = [for (final ring in rings) ...ring, first, last];
  final lastRing = (rings.length - 1) * count;
  final triangles = <List<int>>[];
  for (var i = 0; i < count; i++) {
    final next = (i + 1) % count;
    for (var ring = 0; ring < lastRing; ring += count) {
      final a = ring + i, b = ring + next;
      triangles.addAll([
        [a, b, b + count],
        [a, b + count, a + count]
      ]);
    }
    triangles.addAll([
      [vertices.length - 2, next, i],
      [vertices.length - 1, lastRing + i, lastRing + next],
    ]);
  }
  return (vertices, triangles);
}

Map<String, Object?> _meshJson(
    String part, _MeshData mesh, List<double> size, _Vertex offset) {
  final (vertices, triangles) = mesh;
  return {
    'part': part,
    'vertices': [
      for (final (x, y, z) in vertices)
        [
          ((x - offset.$1) / size[0]).clamp(0, 1),
          ((y - offset.$2) / size[1]).clamp(0, 1),
          ((z - offset.$3) / size[2]).clamp(0, 1)
        ],
    ],
    'triangles': triangles,
  };
}
