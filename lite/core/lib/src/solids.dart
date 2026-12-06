import 'dart:math' as math;

import 'room_view.dart';
import 'shape.dart';

/// Solid geometry for a shape's parts, beyond boxes and cylinders: an
/// extruded outline with a bevel (`x-pixel-profiles`), bent round rods
/// (`x-pixel-rods`) and closed triangle meshes (`x-pixel-meshes`). Each
/// entry is attached to a named part, which gives its real size, place,
/// colour and face decorations; the points are fractions of that part
/// (x across its front, y back to front, z bottom to top). See FORMAT.md
/// "Shapes" and docs/SHAPES.md.
///
/// One reading for everything: the shape checker refuses a file whose
/// solids don't read ([check]), and the room draws and picks with the
/// same [faces].
class ShapeSolids {
  ShapeSolids._(this._profiles, this._rods, this._meshes, this.problems);

  static final _cache = Expando<ShapeSolids>();

  factory ShapeSolids.of(ShapeDef shape) =>
      _cache[shape] ??= ShapeSolids._read(shape.extra, {for (final part in shape.parts) part.id});

  /// What is wrong with the solids in a shape file [j] (empty when they
  /// read, or when it has none).
  static List<String> check(Map<Object?, Object?> j) {
    final parts = j['parts'];
    final ids = <String>{
      if (parts is List)
        for (final q in parts)
          if (q is Map && q['id'] is String) q['id'] as String,
    };
    return ShapeSolids._read(j, ids).problems;
  }

  /// The outline of part [part]'s extruded profile, as fractions of the
  /// part (x across, z up), or null when it has none.
  List<(double, double)>? outline(String part) => _profiles[part]?.outline;

  /// The part ids that have solid geometry.
  Set<String> get parts => {..._profiles.keys, ..._rods.keys, ..._meshes.keys};

  final Map<String, _Profile> _profiles;
  final Map<String, List<_Rod>> _rods;
  final Map<String, _Mesh> _meshes;
  final List<String> problems;

  bool get isEmpty => _profiles.isEmpty && _rods.isEmpty && _meshes.isEmpty;

  /// Every face of [part]'s model, seen or not (null when the part has no
  /// model and is its plain box): for renderers that cull on their own,
  /// such as the GPU one.
  List<Face>? allFaces(SceneBox part) {
    final rods = _rods[part.part];
    return _profiles[part.part]?.faces(part) ?? _meshes[part.part]?.faces(part) ?? (rods == null ? null : [for (final rod in rods) ...rod.faces(part)]);
  }

  List<Face> faces(SceneBox part, RoomCamera camera) {
    final rods = _rods[part.part];
    final faces =
        _profiles[part.part]?.faces(part) ??
        _meshes[part.part]?.faces(part) ??
        (rods == null ? null : [for (final rod in rods) ...rod.faces(part)]);
    if (faces == null) return part.visibleFaces(camera);
    return faces.where((face) => face.visibleFor(camera)).toList();
  }

  static ShapeSolids _read(Map<Object?, Object?> extra, Set<String> ids) {
    final definitions = extra['x-pixel-profiles'] ?? const [];
    final problems = <String>[];
    if (definitions is! List || definitions.isEmpty || definitions.length > 8) {
      if (extra.containsKey('x-pixel-profiles')) {
        problems.add('x-pixel-profiles must contain one to eight profiles.');
      }
    }
    final profiles = <String, _Profile>{};
    for (final (i, entry)
        in (definitions is List && definitions.length <= 8
                ? definitions
                : const [])
            .indexed) {
      final where = 'x-pixel-profiles[$i]';
      if (entry is! Map ||
          entry.keys.any(
            (key) => !const {'part', 'outline', 'bevel'}.contains(key),
          )) {
        problems.add('$where must name a part, an outline and optional bevel.');
        continue;
      }
      final id = entry['part'],
          input = entry['outline'],
          bevel = entry['bevel'] ?? .14;
      if (id is! String || !ids.contains(id) || profiles.containsKey(id)) {
        problems.add('$where must name a different existing part.');
        continue;
      }
      if (bevel is! num || !bevel.isFinite || bevel < 0 || bevel > .4) {
        problems.add('$where bevel must be between 0 and 0.4.');
        continue;
      }
      final path = _readOutline(input);
      if (path == null) {
        problems.add(
          '$where outline must be a simple closed outline of 3 to 160 unique [x, z] points between 0 and 1.',
        );
        continue;
      }
      profiles[id] = _Profile(path, bevel.toDouble());
    }
    final rods = _readRods(
      extra['x-pixel-rods'],
      ids.difference(profiles.keys.toSet()),
      problems,
    );
    final meshes = _readMeshes(
      extra['x-pixel-meshes'],
      ids.difference({...profiles.keys, ...rods.keys}),
      problems,
    );
    return problems.isEmpty
        ? ShapeSolids._(profiles, rods, meshes, problems)
        : ShapeSolids._({}, {}, {}, problems);
  }
}

typedef _Point = (double, double);

List<_Point>? _readOutline(Object? value) {
  if (value is! List || value.length < 3 || value.length > 160) return null;
  final points = <_Point>[];
  for (final point in value) {
    if (point is! List ||
        point.length != 2 ||
        point.any((v) => v is! num || !v.isFinite || v < 0 || v > 1)) {
      return null;
    }
    points.add(((point[0] as num).toDouble(), (point[1] as num).toDouble()));
  }
  if (points.toSet().length != points.length) return null;
  var area = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i], b = points[(i + 1) % points.length];
    area += a.$1 * b.$2 - a.$2 * b.$1;
    for (var j = i + 2; j < points.length; j++) {
      if (i == 0 && j == points.length - 1) continue;
      if (_crosses(a, b, points[j], points[(j + 1) % points.length])) {
        return null;
      }
    }
  }
  if (area.abs() < 1e-5) return null;
  return area > 0 ? points : points.reversed.toList();
}

bool _crosses(_Point a, _Point b, _Point c, _Point d) {
  double cross(_Point p, _Point q, _Point r) =>
      (q.$1 - p.$1) * (r.$2 - p.$2) - (r.$1 - p.$1) * (q.$2 - p.$2);
  final abC = cross(a, b, c), abD = cross(a, b, d);
  final cdA = cross(c, d, a), cdB = cross(c, d, b);
  bool on(_Point p, _Point q, _Point r) =>
      r.$1 >= math.min(p.$1, q.$1) &&
      r.$1 <= math.max(p.$1, q.$1) &&
      r.$2 >= math.min(p.$2, q.$2) &&
      r.$2 <= math.max(p.$2, q.$2);
  return (abC * abD < 0 && cdA * cdB < 0) ||
      (abC.abs() < 1e-9 && on(a, b, c)) ||
      (abD.abs() < 1e-9 && on(a, b, d)) ||
      (cdA.abs() < 1e-9 && on(c, d, a)) ||
      (cdB.abs() < 1e-9 && on(c, d, b));
}

class _Profile {
  const _Profile(this.outline, this.bevel);
  final List<_Point> outline;
  final double bevel;

  List<Face> faces(SceneBox box) {
    final angle = box.rot * math.pi / 180;
    final sin = math.sin(angle), cos = math.cos(angle);
    P3 world(double x, double y, double z) =>
        (box.a - cos * x + sin * y, box.b + sin * x + cos * y, box.z + z);
    final path = [for (final (x, z) in outline) ((x - .5) * box.w, z * box.h)];
    final depth = box.d / 2;
    final radius = math.min(math.min(box.d, box.w), box.h) * bevel;
    final inset = <_Point>[];
    for (final (i, p) in path.indexed) {
      final prev = path[(i + path.length - 1) % path.length];
      final next = path[(i + 1) % path.length];
      final incoming = _normal(prev, p), outgoing = _normal(p, next);
      final nx = incoming.$1 + outgoing.$1, nz = incoming.$2 + outgoing.$2;
      final length = math.sqrt(nx * nx + nz * nz);
      final shift = radius / math.max(1, length);
      inset.add((p.$1 - nx * shift, p.$2 - nz * shift));
    }
    List<P3> ring(List<_Point> points, double y) => [
      for (final (x, z) in points) world(x, y, z),
    ];
    final rings = [
      ring(inset, -depth),
      if (bevel > 0) ring(path, -depth + radius),
      if (bevel > 0) ring(path, depth - radius),
      ring(inset, depth),
    ];
    Face cap(String key, double y, double dir, List<P3> poly) {
      final origin = world(-dir * box.w / 2, y, box.h);
      return Face(
        key,
        origin,
        _diff(world(dir * box.w / 2, y, box.h), origin),
        _diff(world(-dir * box.w / 2, y, 0), origin),
        poly: poly,
      );
    }

    final result = [
      cap('back', -depth, -1, rings.first),
      cap('front', depth, 1, rings.last),
    ];
    for (var i = 0; i < rings.length - 1; i++) {
      final near = rings[i + 1], far = rings[i];
      for (var j = 0; j < path.length; j++) {
        final next = (j + 1) % path.length;
        final a = near[j], b = near[next], c = far[next], d = far[j];
        // Adjacent inset corners can move by different amounts. Two
        // triangles keep the bevel closed even around tight curves.
        result.add(Face('edge', a, _diff(b, a), _diff(d, a), poly: [a, b, d]));
        result.add(Face('edge', b, _diff(c, b), _diff(d, b), poly: [b, c, d]));
      }
    }
    return result;
  }

  _Point _normal(_Point from, _Point to) {
    final x = to.$1 - from.$1, z = to.$2 - from.$2;
    final length = math.sqrt(x * x + z * z);
    return (z / length, -x / length);
  }
}

P3 _diff(P3 p, P3 q) => (p.$1 - q.$1, p.$2 - q.$2, p.$3 - q.$3);

Map<String, List<_Rod>> _readRods(
  Object? input,
  Set<String> parts,
  List<String> problems,
) {
  if (input == null) return {};
  final rods = <String, List<_Rod>>{};
  if (input is! List || input.isEmpty || input.length > 24) {
    problems.add('x-pixel-rods must contain one to 24 rods.');
    return rods;
  }
  for (final (i, entry) in input.indexed) {
    if (entry is! Map ||
        entry.keys.any(
          (key) => !const {'part', 'path', 'diameter'}.contains(key),
        )) {
      problems.add('x-pixel-rods[$i] needs a part, diameter and path.');
      continue;
    }
    final id = entry['part'],
        diameter = entry['diameter'],
        path = entry['path'];
    if (id is! String ||
        !parts.contains(id) ||
        diameter is! num ||
        !diameter.isFinite ||
        diameter <= 0 ||
        diameter > .5 ||
        path is! List ||
        path.length < 2 ||
        path.length > 8) {
      problems.add(
        'x-pixel-rods[$i] needs an existing part, diameter above 0 and up to 0.5, and 2 to 8 points.',
      );
      continue;
    }
    final points = <P3>[];
    for (final p in path) {
      final point = _point3(p);
      if (point == null) break;
      points.add(point);
    }
    if (points.length != path.length ||
        points.toSet().length != points.length) {
      problems.add(
        'x-pixel-rods[$i] path points must be unique [x, y, z] positions between 0 and 1.',
      );
      continue;
    }
    (rods[id] ??= []).add(_Rod(points, diameter.toDouble()));
  }
  return rods;
}

P3? _point3(Object? p) {
  if (p is! List ||
      p.length != 3 ||
      p.any((v) => v is! num || !v.isFinite || v < 0 || v > 1)) {
    return null;
  }
  return (
    (p[0] as num).toDouble(),
    (p[1] as num).toDouble(),
    (p[2] as num).toDouble(),
  );
}

/// Solid-detail budget per shape: up to [maxPixelMeshes] meshes, each on
/// its own part, of up to [maxMeshPoints] points and [maxMeshTriangles]
/// triangles, and [maxShapeTriangles] triangles in all. Enough for a
/// rack interface's jack nuts, knobs and button caps as real geometry.
const maxPixelMeshes = 16, maxMeshPoints = 1024, maxMeshTriangles = 2048, maxShapeTriangles = 8192;

Map<String, _Mesh> _readMeshes(
  Object? input,
  Set<String> parts,
  List<String> problems,
) {
  if (input == null) return {};
  final meshes = <String, _Mesh>{};
  if (input is! List || input.isEmpty || input.length > maxPixelMeshes) {
    problems.add('x-pixel-meshes must contain one to $maxPixelMeshes solid meshes.');
    return meshes;
  }
  for (final (i, entry) in input.indexed) {
    final id = entry is Map ? entry['part'] : null;
    final mesh = entry is Map ? _Mesh.read(entry) : null;
    if (id is! String ||
        !parts.contains(id) ||
        meshes.containsKey(id) ||
        mesh == null) {
      problems.add(
        'x-pixel-meshes[$i] must name a different part and contain a closed, consistently wound triangle mesh.',
      );
      continue;
    }
    meshes[id] = mesh;
  }
  final total = meshes.values.fold(0, (n, m) => n + m.triangles.length);
  if (total > maxShapeTriangles) {
    problems.add('x-pixel-meshes have $total triangles; a shape may have $maxShapeTriangles.');
    return {};
  }
  return meshes;
}

class _Mesh {
  _Mesh(this.points, this.triangles);
  final List<P3> points;
  final List<(int, int, int)> triangles;

  static _Mesh? read(Map<Object?, Object?> entry) {
    if (entry.keys.any(
      (key) => !const {'part', 'vertices', 'triangles'}.contains(key),
    )) {
      return null;
    }
    final vertices = entry['vertices'], indices = entry['triangles'];
    if (vertices is! List ||
        vertices.length < 4 ||
        vertices.length > maxMeshPoints ||
        indices is! List ||
        indices.length < 4 ||
        indices.length > maxMeshTriangles) {
      return null;
    }
    final points = vertices.map(_point3).whereType<P3>().toList();
    if (points.length != vertices.length ||
        points.toSet().length != points.length) {
      return null;
    }
    final edges = <(int, int)>{};
    final faces = <(int, int, int)>[];
    var volume = 0.0;
    for (final face in indices) {
      if (face is! List ||
          face.length != 3 ||
          face.any((id) => id is! int || id < 0 || id >= points.length)) {
        return null;
      }
      final a = face[0] as int, b = face[1] as int, c = face[2] as int;
      final cross = _cross(
        _diff(points[b], points[a]),
        _diff(points[c], points[a]),
      );
      if (_dot(cross, cross) < 1e-12) return null;
      volume += _dot(points[a], _cross(points[b], points[c]));
      faces.add((a, b, c));
      for (final edge in [(a, b), (b, c), (c, a)]) {
        if (!edges.add(edge)) return null;
      }
    }
    if (volume.abs() < 1e-8 || edges.any((e) => !edges.contains((e.$2, e.$1)))) {
      return null;
    }
    return _Mesh(
      points,
      volume > 0 ? faces : [for (final (a, b, c) in faces) (a, c, b)],
    );
  }

  List<Face> faces(SceneBox box) {
    final angle = box.rot * math.pi / 180;
    final sin = math.sin(angle), cos = math.cos(angle);
    final vertices = <P3>[];
    for (final (px, py, pz) in points) {
      final x = (px - .5) * box.w, y = (py - .5) * box.d;
      vertices.add((
        box.a - cos * x + sin * y,
        box.b + sin * x + cos * y,
        box.z + pz * box.h,
      ));
    }
    return [
      for (final (a, b, c) in triangles)
        Face(
          'edge',
          vertices[a],
          _diff(vertices[b], vertices[a]),
          _diff(vertices[c], vertices[a]),
          poly: [vertices[a], vertices[b], vertices[c]],
        ),
    ];
  }
}

class _Rod {
  const _Rod(this.path, this.diameter);
  final List<P3> path;
  final double diameter;

  List<Face> faces(SceneBox box) {
    final angle = box.rot * math.pi / 180;
    final sin = math.sin(angle), cos = math.cos(angle);
    P3 world(P3 p) {
      final x = (p.$1 - .5) * box.w, y = (p.$2 - .5) * box.d;
      return (
        box.a - cos * x + sin * y,
        box.b + sin * x + cos * y,
        box.z + p.$3 * box.h,
      );
    }

    final radius = diameter * math.min(box.w, math.min(box.d, box.h)) / 2;
    final knots = path.map(world).toList();
    const sides = 8;
    final rings = <List<P3>>[];
    final tangents = <P3>[];
    P3? previousNormal;
    for (final (i, p) in knots.indexed) {
      final tangent = _unit(
        _diff(
          knots[math.min(knots.length - 1, i + 1)],
          knots[math.max(0, i - 1)],
        ),
      );
      final projected = previousNormal == null
          ? null
          : _diff(
              previousNormal,
              _times(tangent, _dot(previousNormal, tangent)),
            );
      final normal = _unit(
        projected != null && _dot(projected, projected) > 1e-9
            ? projected
            : _cross(tangent, tangent.$3.abs() > .75 ? (1, 0, 0) : (0, 0, 1)),
      );
      previousNormal = normal;
      final binormal = _cross(tangent, normal);
      tangents.add(tangent);
      rings.add([
        for (var j = 0; j < sides; j++)
          _add(
            p,
            _add(
              _times(normal, radius * math.cos(2 * math.pi * j / sides)),
              _times(binormal, radius * math.sin(2 * math.pi * j / sides)),
            ),
          ),
      ]);
    }

    Face triangle(P3 a, P3 b, P3 c, P3 outward) {
      var right = _diff(b, a), down = _diff(c, a);
      if (_dot(_cross(down, right), outward) < 0) (right, down) = (down, right);
      return Face(
        radius < 1.6 ? 'strand' : 'side',
        a,
        right,
        down,
        poly: [a, b, c],
      );
    }

    final faces = <Face>[];
    for (var j = 0; j < sides; j++) {
      final next = (j + 1) % sides;
      faces.add(
        triangle(
          knots.first,
          rings.first[j],
          rings.first[next],
          _times(tangents.first, -1),
        ),
      );
      faces.add(
        triangle(knots.last, rings.last[j], rings.last[next], tangents.last),
      );
      for (var i = 0; i < rings.length - 1; i++) {
        final a = rings[i][j],
            b = rings[i][next],
            c = rings[i + 1][next],
            d = rings[i + 1][j];
        final outward = _diff(a, knots[i]);
        faces.add(triangle(a, b, d, outward));
        faces.add(triangle(b, c, d, outward));
      }
    }
    return faces;
  }
}

P3 _add(P3 p, P3 q) => (p.$1 + q.$1, p.$2 + q.$2, p.$3 + q.$3);
P3 _times(P3 p, double s) => (p.$1 * s, p.$2 * s, p.$3 * s);
P3 _cross(P3 p, P3 q) => (
  p.$2 * q.$3 - p.$3 * q.$2,
  p.$3 * q.$1 - p.$1 * q.$3,
  p.$1 * q.$2 - p.$2 * q.$1,
);
double _dot(P3 p, P3 q) => p.$1 * q.$1 + p.$2 * q.$2 + p.$3 * q.$3;
P3 _unit(P3 p) => _times(p, 1 / math.sqrt(_dot(p, p)));
