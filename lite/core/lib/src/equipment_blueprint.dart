import 'dart:math' as math;

import 'cables.dart';
import 'object_rules.dart';
import 'room.dart';
import 'room_view.dart';
import 'shape.dart';
import 'solids.dart';

/// Materials shared by every equipment recipe.
const equipmentMaterials = {
  'enamel': 'grey.4',
  'powder-green': 'green.0',
  'dark-polymer': 'grey.2',
  'bright-metal': 'grey.9',
  'cream': 'warm.5',
  'screen': 'grey.6',
  'socket': 'grey.1',
  'rubber': 'grey.0',
};

bool isEquipmentRecipe(Object? value) =>
    value is Map && value['assembly'] == 'equipment-v1';

// Keep prompts short and constrain the response at decoding time. This
// schema governs syntax. The compiler still checks units and geometry.
final equipmentDraftFormat = <String, Object>{
  'anyOf': [
    _draftObject({
      'assembly': _choices(['equipment-v1']),
      'id': _text,
      'name': _text,
      'kind': _text,
      'size': _numbers(3),
      'body': {
        'anyOf': [
          _draftObject({
            'type': _choices(['case']),
            'material': _choices(equipmentMaterials.keys),
            'wall': _number,
            'inset': _number,
            'openSide': _choices(['left', 'right']),
          }, [
            'type',
            'material',
            'wall',
            'inset'
          ]),
          _draftObject({
            'type': _choices(['turned']),
            'diameter': _number,
            'bands': _array({
              'anyOf': [
                _band(false),
                _band(true),
              ],
            }, 1, 20),
          }, [
            'type',
            'diameter',
            'bands'
          ]),
        ],
      },
      'features': _array({
        'anyOf': [
          _draftSocket(),
          _draftControl(button: true),
          _draftControl(button: false)
        ]
      }, 0, 16),
      'maker': _text,
      'model': _text,
      'sources': _array(
          _draftObject({'url': _text, 'what': _text, 'note': _text}, ['url']),
          0,
          8),
    }, [
      'assembly',
      'id',
      'name',
      'kind',
      'size',
      'body',
      'features'
    ]),
    _draftObject({'missing': _array(_text, 1, 8)}, ['missing']),
  ],
};

const _text = {'type': 'string'};
const _number = {'type': 'number'};

Map<String, Object> _draftObject(
        Map<String, Object> properties, List<String> required) =>
    {
      'type': 'object',
      'properties': properties,
      'required': required,
      'additionalProperties': false
    };

Map<String, Object> _choices(Iterable<String> choices) =>
    {'enum': choices.toList()};

Map<String, Object> _array(Map<String, Object> items, int min, int max) =>
    {'type': 'array', 'items': items, 'minItems': min, 'maxItems': max};

Map<String, Object> _numbers(int count) => _array(_number, count, count);

Map<String, Object> _band(bool ribbed) => {
      'type': 'array',
      'prefixItems': [
        _number,
        _number,
        _choices(equipmentMaterials.keys),
        if (ribbed) _choices(['ribbed'])
      ],
      'minItems': ribbed ? 4 : 3,
      'maxItems': ribbed ? 4 : 3,
    };

Map<String, Object> _draftSocket() => _draftObject({
      'id': _text,
      'type': _choices(['socket']),
      'face': _choices(['front', 'back', 'bottom']),
      'at': _numbers(2),
      'size': _numbers(2),
      'connector': _text,
      'pins': {
        'enum': [3]
      },
      'hexRim': _number,
      'material': _choices(equipmentMaterials.keys),
      'label': _text,
    }, [
      'id',
      'type',
      'face',
      'at',
      'size',
      'connector'
    ]);

Map<String, Object> _draftControl({required bool button}) => _draftObject({
      'id': _text,
      'type': _choices([button ? 'button' : 'knob']),
      'face': _choices(['front', 'back']),
      'at': _numbers(2),
      'size': _numbers(3),
      if (button) 'round': {'type': 'boolean'},
      'material': _choices(equipmentMaterials.keys),
      'label': _text,
    }, [
      'id',
      'type',
      'face',
      'at',
      'size',
      if (button) 'round',
    ]);

/// A deliberately short request for a small instruction model.
String equipmentRecipePrompt(String facts,
        {List<String> problems = const []}) =>
    '''
Return one JSON equipment recipe using the supplied facts. Millimetres.
Fields: assembly ("equipment-v1"), id, name, kind, size [width,depth,height],
body, features. Copy source links if supplied.
Body: {type:"case", material:"enamel", wall:2, inset:3, openSide:"right"}
or {type:"turned", diameter:23, bands:[[length,endDiameter,material],...]}.
openSide is optional. Turned bands sum to the height. A grille band adds a fourth value, "ribbed".
Features: {id,type:"socket",face:"front",at:[x,z],size:[bore,depth],
connector:"jack-635",material:"bright-metal",hexRim:12}.
For a male XLR use connector "xlr3" and pins:3. A turned body can have a
centered bottom socket with at:[0,0]. A button or knob uses
size:[width,height,projection]. A button requires round:true for a circular button or round:false for a rectangular one.
x is signed, positive to the right when facing the front, for both ends.
Materials: ${equipmentMaterials.keys.join(', ')}.
Use the missing field only when a required measurement is absent. List the absent measurements.
Use the given dimensions and counts. Never add guessed parts or sources.
Copy every supplied band and feature in order. Keep position separate from size.
$facts
${problems.isEmpty ? '' : 'Previous errors: ${problems.join(' | ')}'}
''';

/// The same authoring entry point for the CLI, editor, and local AI.
ShapeDef? readAuthoredShape(Object? input, List<String> problems) {
  if (input is Map && input.containsKey('recipe')) {
    if (input.keys.any((key) => key != 'recipe' && key != 'reference') ||
        !isEquipmentRecipe(input['recipe']) ||
        input['reference'] is! Map) {
      problems.add('Supply one equipment recipe and an independent reference.');
      return null;
    }
    final shape = readAuthoredShape(input['recipe'], problems);
    if (shape == null) return null;
    problems.addAll(checkEquipmentReference(shape, input['reference']));
    return problems.isEmpty ? shape : null;
  }
  if (!isEquipmentRecipe(input)) return ShapeDef.parse(input, problems);
  try {
    return _Builder(input as Map).build(problems);
  } on FormatException catch (error) {
    problems.add(error.message);
    return null;
  }
}

Never _bad(String message) => throw FormatException(message);

Map _fields(Object? value, Set<String> allowed, String where) {
  if (value is! Map) _bad('$where must be an object.');
  for (final key in value.keys) {
    if (!allowed.contains(key)) _bad('$where has an unknown field: $key.');
  }
  return value;
}

double _mm(Object? value, String field, {double min = 0, double max = 6000}) {
  if (value is! num || !value.isFinite || value < min || value > max) {
    _bad('$field must be between $min and $max mm.');
  }
  return value.toDouble();
}

List<double> _tuple(Object? value, int length, String field, {double min = 0}) {
  if (value is! List || value.length != length) {
    _bad('$field needs $length numbers.');
  }
  return [for (final n in value) _mm(n, field, min: min)];
}

String _finish(Object? value) {
  if (!equipmentMaterials.containsKey(value))
    _bad('Unknown material "$value".');
  return value as String;
}

class _Builder {
  _Builder(this.draft);
  final Map draft;
  final parts = <Map<String, Object?>>[];
  final meshes = <Map<String, Object?>>[];
  final profiles = <Map<String, Object?>>[];
  final ports = <Map<String, Object?>>[];
  late final double w, d, h;
  final ids = <String>{};

  ShapeDef? build(List<String> problems) {
    _fields(
        draft,
        {
          'assembly',
          'id',
          'name',
          'kind',
          'size',
          'basis',
          'sources',
          'maker',
          'model',
          'body',
          'features',
        },
        'Equipment recipe');
    final [width, depth, height] = _tuple(draft['size'], 3, 'size', min: 1);
    w = width;
    d = depth;
    h = height;
    final list = draft['features'] ?? const [];
    if (list is! List || list.length > 16) _bad('Supply up to 16 features.');
    final features = [for (final value in list) _Feature.read(value, ids)];
    final body = _fields(
        draft['body'],
        {
          'type',
          'material',
          'wall',
          'inset',
          'openSide',
          'diameter',
          'bands',
        },
        'body');
    switch (body['type']) {
      case 'case':
        _case(body, features);
      case 'turned':
        _turned(body, features);
      default:
        _bad('Choose a case or turned body.');
    }
    final json = <String, Object?>{
      'v': 1,
      for (final key in [
        'id',
        'name',
        'kind',
        'size',
        'basis',
        'sources',
        'maker',
        'model'
      ])
        if (draft.containsKey(key)) key: draft[key],
      'palette': equipmentMaterials,
      'parts': parts,
      'tags': ['fine detail'],
      if (meshes.isNotEmpty) 'x-pixel-meshes': meshes,
      if (profiles.isNotEmpty) 'x-pixel-profiles': profiles,
      if (ports.isNotEmpty) 'ports': ports,
    };
    final shape = ShapeDef.parse(json, problems);
    if (shape != null) {
      problems.addAll(checkShapeReality(shape).map((issue) => issue.text));
    }
    return problems.isEmpty ? shape : null;
  }

  void _part(String id, String kind, P3 at, P3 size, String finish,
      [Map<String, Object?> other = const {}]) {
    parts.add({
      'id': id,
      'shape': kind,
      'at': [at.$1, at.$2, at.$3],
      'size': [size.$1, size.$2, size.$3],
      'color': finish,
      ...other,
    });
  }

  void _case(Map body, List<_Feature> features) {
    _fields(body, {'type', 'material', 'wall', 'inset', 'openSide'}, 'case');
    final material = _finish(body['material']);
    final t = _mm(body['wall'], 'wall', min: .6, max: math.min(w, h) / 5);
    final inset = _mm(body['inset'], 'inset', min: 1, max: d / 4);
    final open = body['openSide'];
    if (open != null && open != 'left' && open != 'right') {
      _bad('openSide must be left or right.');
    }
    final panelDepth = d / 2 - inset;
    final sideX = w / 2 - t / 2;
    _part(
        'cover',
        'rbox',
        (0, 0, h - t),
        (w, d, t),
        material,
        {
          'r': math.min(t / 2, 1.1),
          'faces': {'top': 'label'}
        });
    _part('base', 'box', (0, 0, 0), (w, d, t), material);
    for (final (side, sign) in [('left', -1), ('right', 1)]) {
      final folded = side != open;
      _part('$side-wall', 'box', (sign * sideX, 0, 0),
          (t, folded ? d : 2 * panelDepth, h), material);
    }

    for (final f in features) {
      if (f.face != 'front' && f.face != 'back') {
        _bad('${f.id} must attach to a case end.');
      }
      final (x, z) = f.at;
      final radius = (f.hexRim ?? f.width) / 2;
      final rise = f.type == 'socket' ? radius : f.height / 2;
      if (x.abs() + radius >= w / 2 - t || z - rise < t || z + rise > h - t) {
        _bad('${f.id} overlaps the edge of its panel.');
      }
      if (f.projection > (f.type == 'socket' ? panelDepth - 1 : inset + .1)) {
        _bad('${f.id} extends beyond its enclosure.');
      }
      for (final other in features.takeWhile((o) => o != f)) {
        if (other.face != f.face) continue;
        final (ox, oz) = other.at;
        final otherRise = (other.type == 'socket'
                ? other.hexRim ?? other.width
                : other.height) /
            2;
        if ((x - ox).abs() < radius + (other.hexRim ?? other.width) / 2 &&
            (z - oz).abs() < rise + otherRise) {
          _bad('${f.id} overlaps ${other.id}.');
        }
      }
    }

    for (final (face, sign) in [('front', 1.0), ('back', -1.0)]) {
      final faceFeatures = features.where((f) => f.face == face);
      final sockets = faceFeatures.where((f) => f.type == 'socket').toList()
        ..sort((a, b) => a.at.$1.compareTo(b.at.$1));
      final y = sign * panelDepth;
      if (sockets.isEmpty) {
        _part('$face-panel', 'box', (0, y - sign * t / 2, t),
            (w - 2 * t, t, h - 2 * t), material);
      }
      for (var i = 0; i < sockets.length; i++) {
        final f = sockets[i];
        final (x, z) = f.at;
        final left = i == 0 ? -w / 2 + t : (x + sockets[i - 1].at.$1) / 2;
        final right = i == sockets.length - 1
            ? w / 2 - t
            : (x + sockets[i + 1].at.$1) / 2;
        final r = f.width / 2;
        final rim = math.min(.9, r / 5);
        if (x - r - rim <= left ||
            x + r + rim >= right ||
            z - r - rim <= t ||
            z + r + rim >= h - t) {
          _bad('${f.id} needs clearance around its hole and rim.');
        }
        final corners = [(left, t), (right, t), (right, h - t), (left, h - t)];
        final angles =
            _angles(corners.map((p) => math.atan2(p.$2 - z, p.$1 - x)));
        P3 ring(double a, double radius, double depth) => (
              x + math.cos(a) * radius,
              y - sign * depth,
              z + math.sin(a) * radius
            );
        List<P3> outline(double depth) => [
              for (final angle in angles)
                () {
                  final dx = math.cos(angle), dz = math.sin(angle);
                  final distance = math.min(
                    dx.abs() < 1e-8
                        ? double.infinity
                        : (dx > 0 ? right - x : left - x) / dx,
                    dz.abs() < 1e-8
                        ? double.infinity
                        : (dz > 0 ? h - t - z : t - z) / dz,
                  );
                  return ring(angle, distance, depth);
                }(),
            ];
        final wall = 'panel-${f.id}';
        _mesh(wall, material, [
          outline(t),
          outline(0),
          [for (final a in angles) ring(a, r + rim, 0)],
          [for (final a in angles) ring(a, r, math.min(.7, t / 2))],
          [for (final a in angles) ring(a, r, f.projection)],
          [for (final a in angles) ring(a, r + rim, f.projection)],
        ]);
        if (f.pins) {
          final spacing = r * .36;
          for (final (pin, dx, dz) in [
            (1, -spacing, 0.0),
            (2, spacing, 0.0),
            (3, 0.0, -spacing)
          ]) {
            _round('${f.id}-pin-$pin', x + dx, y - sign * f.projection * .74,
                z + dz, 2, f.projection * .52, 'bright-metal');
          }
        }
        _part(
            '${f.id}-well',
            'box',
            (x, y - sign * (f.projection + .35), z - r - rim / 2),
            (2 * r + rim, .7, 2 * r + rim),
            'socket');
        if (f.hexRim case final width?) {
          _hexRim(f.id, x, y + sign * .3, z, width, f.width, f.material);
        }
        _port(f, wall, (x, y, z), (0, sign, 0));
      }
      for (final f in faceFeatures.where((f) => f.type != 'socket')) {
        final (x, z) = f.at;
        final center = y + sign * (f.projection - .6) / 2;
        if (f.type == 'knob' || f.round) {
          _round(f.id, x, center, z, f.width, f.projection + .6, f.material);
        } else {
          _part(
              f.id,
              'rbox',
              (x, center, z - f.height / 2),
              (f.width, f.projection + .6, f.height),
              f.material,
              {'r': math.min(.7, f.projection / 2)});
        }
      }
    }
  }

  void _turned(Map body, List<_Feature> features) {
    _fields(body, {'type', 'diameter', 'bands'}, 'turned body');
    if (features.length > 1 ||
        features.any((f) =>
            f.type != 'socket' ||
            f.face != 'bottom' ||
            f.at != (0, 0) ||
            f.hexRim != null)) {
      _bad('A turned body accepts one centered bottom socket.');
    }
    final maxDiameter = math.min(w, d);
    var diameter =
        _mm(body['diameter'], 'base diameter', min: 3, max: maxDiameter);
    final bands = body['bands'];
    if (bands is! List || bands.isEmpty || bands.length > 20) {
      _bad('A turned body needs one to twenty bands.');
    }
    final output = features.firstOrNull;
    final angles = _angles(const []);
    var z = 0.0;
    for (final (i, band) in bands.indexed) {
      if (band is! List ||
          (band.length != 3 && (band.length != 4 || band[3] != 'ribbed'))) {
        _bad('Band $i needs length, diameter, material and optional ribbing.');
      }
      final length = _mm(band[0], 'band length', min: .45);
      final end = _mm(band[1], 'band diameter', min: 3, max: maxDiameter);
      final finish = _finish(band[2]);
      final rise = i == 0 ? (output?.projection ?? 0.0) : 0.0;
      if (rise >= length || end / diameter < .1 || end / diameter > 3) {
        _bad('Band $i has an invalid taper or a socket longer than the band.');
      }
      final start = diameter + (end - diameter) * rise / length;
      if (rise > 0 && output != null) {
        final r = output.width / 2;
        if (r + .6 >= math.min(diameter, start) / 2)
          _bad('The tail connector is too wide.');
        List<P3> ring(double radius, double at) => [
              for (final a in angles)
                (radius * math.cos(a), radius * math.sin(a), at),
            ];
        _mesh('tail-shell', finish, [
          ring(diameter / 2, 0),
          ring(start / 2, rise),
          ring(r, rise),
          ring(r, 0)
        ]);
        _port(output, 'tail-shell', (0, 0, 0), (0, 0, -1));
        if (output.pins) {
          for (final (pin, x, y) in [
            (1, -r * .33, 0.0),
            (2, r * .33, 0.0),
            (3, 0.0, r * .33)
          ]) {
            _part('${output.id}-pin-$pin', 'cylinder', (x, y, rise * .24),
                (1.8, 1.8, rise * .76), 'bright-metal', {'sides': 12});
          }
        }
      }
      final ribbed = band.length == 4;
      final core = ribbed ? start * .88 : start;
      if (ribbed) {
        if ((end - start).abs() > 1 || rise > 0) {
          _bad('Ribbing requires a nearly straight band above the socket.');
        }
        final reach = math.min(start, end) / 2;
        _part('rib-$i', 'box', (reach * .93, 0, z - .03),
            (reach * .13, reach * .058, length + .04), finish, {'radial': 16});
      }
      _part(
          'band-$i',
          'cylinder',
          (0, 0, z + rise),
          (core, core, length - rise),
          finish,
          {
            'sides': 24,
            'taper': end / start,
            if (finish == 'screen') 'faces': {'top': 'mesh'}
          });
      z += length;
      diameter = end;
    }
    if ((z - h).abs() > .01)
      _bad('Turned band lengths total $z mm. The product is $h mm tall.');
  }

  void _port(_Feature f, String part, P3 at, P3 dir) {
    ports.add({
      'id': f.id,
      'on': part,
      'kind': f.connector,
      'at': [at.$1, at.$2, at.$3],
      'dir': [dir.$1, dir.$2, dir.$3],
      if (f.label != null) 'label': f.label,
    });
  }

  void _round(String id, double x, double y, double z, double width,
      double depth, String finish) {
    _part(id, 'box', (x, y, z - width / 2), (width, depth, width), finish);
    profiles.add({
      'part': id,
      'outline': [
        for (var i = 0; i < 24; i++)
          [
            .5 + .5 * math.cos(i * math.pi / 12),
            .5 + .5 * math.sin(i * math.pi / 12)
          ]
      ],
      'bevel': .22,
    });
  }

  void _hexRim(String id, double x, double y, double z, double width,
      double bore, String finish) {
    final part = 'rim-$id';
    _part(part, 'box', (x, y, z - width / 2), (width, 1.3, width), finish);
    // A radial seam gives the profile a simple outline and keeps the bore
    // open, using the same extruded faces as other room solids.
    final angles = [for (var i = 1; i < 24; i++) i * math.pi / 12];
    angles.insert(0, .006);
    angles.add(2 * math.pi - .006);
    List<double> point(double angle, double radius) =>
        [.5 + radius * math.cos(angle), .5 + radius * math.sin(angle)];
    profiles.add({
      'part': part,
      'outline': [
        for (final a in angles)
          point(
              a,
              .5 *
                  math.cos(math.pi / 6) /
                  math.cos(a % (math.pi / 3) - math.pi / 6)),
        for (final a in angles.reversed) point(a, bore / (2 * width)),
      ],
      'bevel': 0,
    });
  }

  void _mesh(String name, String finish, List<List<P3>> rings) {
    if (meshes.length == 4) _bad('This recipe exceeds four meshed housings.');
    final points = rings.expand((ring) => ring).toList();
    final (xs, ys, zs) = (
      points.map((p) => p.$1),
      points.map((p) => p.$2),
      points.map((p) => p.$3),
    );
    double minOf(Iterable<double> ns) => ns.reduce(math.min);
    double maxOf(Iterable<double> ns) => ns.reduce(math.max);
    final (x, y, z) = (minOf(xs), minOf(ys), minOf(zs));
    final (dx, dy, dz) = (maxOf(xs) - x, maxOf(ys) - y, maxOf(zs) - z);
    final n = rings.first.length;
    final triangles = <List<int>>[];
    for (var ring = 0; ring < rings.length; ring++) {
      final next = (ring + 1) % rings.length;
      for (var i = 0; i < n; i++) {
        final j = (i + 1) % n;
        triangles.addAll([
          [ring * n + i, ring * n + j, next * n + j],
          [ring * n + i, next * n + j, next * n + i]
        ]);
      }
    }
    _part(name, 'box', (x + dx / 2, y + dy / 2, z), (dx, dy, dz), finish);
    meshes.add({
      'part': name,
      'vertices': [
        for (final (a, b, c) in points)
          [
            ((a - x) / dx).clamp(0.0, 1.0),
            ((b - y) / dy).clamp(0.0, 1.0),
            ((c - z) / dz).clamp(0.0, 1.0)
          ]
      ],
      'triangles': triangles,
    });
  }
}

List<double> _angles(Iterable<double> extra) {
  final angles = [
    for (var i = 0; i < 24; i++) i * math.pi / 12,
    for (final a in extra) a % (2 * math.pi),
  ]..sort();
  return [
    for (var i = 0; i < angles.length; i++)
      if (i == 0 || angles[i] - angles[i - 1] > 1e-7) angles[i]
  ];
}

class _Feature {
  _Feature(
      this.id,
      this.type,
      this.face,
      this.at,
      this.width,
      this.height,
      this.projection,
      this.material,
      this.connector,
      this.pins,
      this.label,
      this.hexRim,
      this.round);

  factory _Feature.read(Object? value, Set<String> ids) {
    final raw = _fields(
        value,
        {
          'id',
          'type',
          'face',
          'at',
          'size',
          'material',
          'connector',
          'pins',
          'label',
          'hexRim',
          'round'
        },
        'feature');
    final id = raw['id'], type = raw['type'], face = raw['face'];
    if (id is! String ||
        !RegExp(r'^[a-z][a-z0-9-]{0,18}$').hasMatch(id) ||
        !ids.add(id)) {
      _bad('Every feature needs a distinct short lowercase id.');
    }
    if (type != 'socket' && type != 'knob' && type != 'button')
      _bad('$id has an unknown feature type.');
    if (face is! String) _bad('$id needs a named face.');
    final socket = type == 'socket';
    final [x, z] = _tuple(raw['at'], 2, '$id position', min: -6000);
    final dimensions = _tuple(raw['size'], socket ? 2 : 3, '$id size', min: 1);
    final connector = raw['connector'];
    final pins = raw['pins'];
    if (raw['label'] != null && raw['label'] is! String)
      _bad('Feature label must be text.');
    if (socket && (connector is! String || portConnector(connector) == null))
      _bad('$id needs a known connector.');
    if (pins != null && (pins != 3 || connector != 'xlr3'))
      _bad('$id pins require a three-pin XLR.');
    if (!socket && connector != null)
      _bad('$id is a control and cannot declare a connector.');
    if (type == 'knob' && dimensions[0] != dimensions[1])
      _bad('$id needs an equal knob width and height.');
    final hexRim = raw['hexRim'] == null
        ? null
        : _mm(raw['hexRim'], '$id rim width', min: dimensions.first + 2);
    if (hexRim != null && !socket) _bad('$id needs a socket for a rim.');
    final round = raw['round'];
    if (type == 'button' && round == null) {
      _bad(
          '$id needs round:true for a circular button or round:false for a rectangular one.');
    }
    if (round != null &&
        (round is! bool ||
            type != 'button' ||
            dimensions[0] != dimensions[1])) {
      _bad('$id needs an equal button width and height for a round button.');
    }
    return _Feature(
        id,
        type as String,
        face,
        (x, z),
        dimensions.first,
        dimensions[1],
        dimensions.last,
        _finish(raw['material'] ?? (socket ? 'socket' : 'cream')),
        connector as String?,
        pins == 3,
        raw['label'] as String?,
        hexRim,
        round == true);
  }
  final String id, type, face, material;
  final (double, double) at;
  final double width, height, projection;
  final String? connector, label;
  final double? hexRim;
  final bool pins, round;
}

/// Tests the actual visible solids against independently recorded observations.
/// Coordinates are across and up in the named view, relative to the object
/// origin. Depth is millimetres along the camera's look vector.
List<String> checkEquipmentReference(ShapeDef shape, Object? input) {
  try {
    final reference = _fields(input, {'size', 'source', 'probes'}, 'Reference');
    if (reference['source'] is! String ||
        (reference['source'] as String).trim().isEmpty) {
      _bad('Reference needs a source for its observations.');
    }
    final [w, d, h] = _tuple(reference['size'], 3, 'Reference size', min: 1);
    final result = <String>[];
    if ((shape.size.$1 - w).abs() > .1 ||
        (shape.size.$2 - d).abs() > .1 ||
        (shape.size.$3 - h).abs() > .1) {
      result.add('The object size differs from the reference.');
    }
    final samples = reference['probes'];
    if (samples is! List || samples.length < 3 || samples.length > 48) {
      _bad('Reference needs three to 48 view probes.');
    }
    final object = RoomObject(
        id: shape.id,
        name: shape.name,
        shape: shape.id,
        kind: shape.kind,
        a: 0,
        b: 0,
        w: shape.size.$1,
        d: shape.size.$2,
        h: shape.size.$3);
    final room = Room(id: 'review', name: 'Review')
      ..shapes = ShapeLibrary({shape.id: shape});
    final solids = ShapeSolids.of(shape);
    final boxes = boxesOf(room, object);
    final views = <String, List<(String, Face)>>{};
    final occupiedAxes = <int>{};
    for (final (index, observation) in samples.indexed) {
      final p =
          _fields(observation, {'view', 'at', 'part', 'depth'}, 'Probe $index');
      final view = p['view'];
      if (p['part'] != null) {
        if (p['part'] is! String ||
            !shape.parts.any((q) => q.id == p['part'])) {
          _bad('Probe $index needs a part id in the compiled shape.');
        }
        occupiedAxes.add(view == 'top' || view == 'bottom'
            ? 2
            : view == 'side'
                ? 1
                : 0);
      }
      final (yaw, pitch) = switch (view) {
        'front' => (270.0, 0.0),
        'rear' => (90.0, 0.0),
        'side' => (0.0, 0.0),
        'bottom' => (270.0, -90.0),
        'top' => (270.0, 90.0),
        _ =>
          _bad('Probe $index needs a front, rear, side, top or bottom view.'),
      };
      final [x, z] = _tuple(p['at'], 2, 'Probe $index position', min: -6000);
      final (lo, hi) = p['depth'] == null
          ? (double.negativeInfinity, double.infinity)
          : switch (_tuple(p['depth'], 2, 'Probe $index depth', min: -6000)) {
              [final a, final b] => (a, b),
              _ => throw StateError('Depth')
            };
      final camera =
          RoomCamera(target: (0, 0, 0), yaw: yaw, pitch: pitch, zoom: 1);
      final faces = views.putIfAbsent(
          view as String,
          () => [
                for (final b in boxes)
                  for (final face in solids.faces(b, camera)) (b.part, face),
              ]);
      var nearest = double.infinity;
      String? part;
      for (final (name, face) in faces) {
        final depth = _viewDepth(face, camera, x, -z);
        if (depth != null && depth < nearest) {
          nearest = depth;
          part = name;
        }
      }
      if (part != p['part'] || nearest < lo || nearest > hi) {
        result.add(
            '$view at ($x, $z): expected ${p['part'] ?? 'empty space'}, saw ${part ?? 'empty space'}'
            '${part == null ? '' : ' at depth ${nearest.toStringAsFixed(1)} mm'}.');
      }
    }
    if (occupiedAxes.length < 2)
      result.add(
          'Reference needs visible part probes on two perpendicular axes.');
    return result;
  } on FormatException catch (error) {
    return [error.message];
  }
}

double? _viewDepth(Face f, RoomCamera camera, double x, double y) {
  final ps = [for (final p in f.corners) camera.project(p)];
  var inside = false;
  for (var i = 0, j = ps.length - 1; i < ps.length; j = i++) {
    final (a, b, _) = ps[i];
    final (c, d, _) = ps[j];
    if ((b > y) != (d > y) && x < (c - a) * (y - b) / (d - b) + a)
      inside = !inside;
  }
  if (!inside) return null;
  final (a, b, c) = camera.project(f.origin);
  final (e, g, h) = camera.project((
    f.origin.$1 + f.right.$1,
    f.origin.$2 + f.right.$2,
    f.origin.$3 + f.right.$3
  ));
  final (i, j, k) = camera.project((
    f.origin.$1 + f.down.$1,
    f.origin.$2 + f.down.$2,
    f.origin.$3 + f.down.$3
  ));
  final det = (e - a) * (j - b) - (g - b) * (i - a);
  if (det.abs() < 1e-8) return null;
  return c +
      (h - c) * ((x - a) * (j - b) - (y - b) * (i - a)) / det +
      (k - c) * ((e - a) * (y - b) - (g - b) * (x - a)) / det;
}
