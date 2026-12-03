import 'dart:math' as math;

import 'library.dart';
import 'room.dart';
import 'room_view.dart';
import 'shape.dart';
import 'solids.dart';

// Cables in the room: where they plug in, how long they are, and how they
// hang. The design is ChatGPT's (docs/ARCHITECTURE.md "Room cable routing
// proposal"); this is the shared engine part of it.
//
// * A shape names its sockets (`ports`): where each is, which way a plug
//   leaves it, and what connector it is.
// * A room file can declare its cables (`cables`): which object and port
//   each end is in, the length, and clips it is held by. What the devices
//   report (`node.links`) still seeds a cable until someone declares it.
// * [settleCable] lets a chain of short segments hang under gravity between
//   its plugs, lying on the floor and draping over things in the way, and
//   says when a cable is too short for the route.

// ---- ports on shapes ----

/// One socket on a shape: [at] in the shape's millimetres (x across its
/// front from the centre, y from the centre towards the front, z up from
/// its bottom), [kind] a connector id from the library (`jack-635`,
/// `xlr3`, `usb-c`, `iec-c13` ...). A plug always leaves square to the
/// surface the socket is in: [dir] is that surface's outward normal, found
/// from the shape's own geometry ([portSurface]; part [on] when named).
/// A `dir` in the file is only a check (and the way out for a socket
/// floating clear of every part).
class ShapePort {
  ShapePort({required this.id, required this.kind, required this.at, required this.dir, this.label, this.on, this.declared});
  final String id, kind;
  final P3 at, dir;
  final String? label, on;

  /// The `dir` the file gives, if any.
  final P3? declared;

  static const keys = {'id', 'kind', 'at', 'dir', 'on', 'label'};

  Map<String, Object?> toJson() => {
        'id': id,
        'kind': kind,
        'at': [at.$1, at.$2, at.$3],
        if (declared case final d?) 'dir': [d.$1, d.$2, d.$3],
        if (on != null) 'on': on,
        if (label != null) 'label': label,
      };
}

final _portCache = Expando<List<ShapePort>>();

/// The ports of [shape] (none when it declares none).
List<ShapePort> shapePorts(ShapeDef shape) {
  final list = shape.extra['ports'];
  if (list is! List) return const [];
  return _portCache[shape] ??= [
    for (final p in list)
      if (p is Map && _p3(p['at']) != null)
        () {
          final at = _p3(p['at'])!, on = p['on'] as String?;
          final declared = _p3(p['dir']) == null ? null : _unit(_p3(p['dir'])!);
          final surface = portSurface(shape, at, on: on);
          return ShapePort(
            id: p['id'] as String,
            kind: p['kind'] as String,
            at: at,
            dir: surface != null && surface.gap <= portReach ? surface.normal : declared ?? (0, -1, 0),
            label: p['label'] as String?,
            on: on,
            declared: declared,
          );
        }(),
  ];
}

/// How far (mm) a socket may sit from the surface it plugs through: deep
/// enough for a recessed jack.
const portReach = 12.0;

/// The surface of [shape] nearest [at] (on part [on] only, when given):
/// its outward normal in the shape's frame, the part, and the gap in mm.
/// Boxes, cylinders and extruded profiles are exact; a wedge counts as its
/// box.
({P3 normal, String part, double gap})? portSurface(ShapeDef shape, P3 at, {String? on}) {
  final solids = ShapeSolids.of(shape);
  ({P3 normal, String part, double gap})? best;
  double over(double v, double half) => math.max(0, v.abs() - half);
  for (final part in shape.parts) {
    if (on != null && part.id != on) continue;
    final t = part.rot * math.pi / 180, c = math.cos(t), s = math.sin(t);
    final dx = at.$1 - part.at.$1, dy = at.$2 - part.at.$2;
    final lx = dx * c + dy * s, ly = -dx * s + dy * c, lz = at.$3 - part.at.$3;
    final (w, d, h) = part.size;
    final cands = <(double, P3)>[];
    final outline = solids.outline(part.id);
    if (outline != null && outline.length >= 3) {
      final path = [for (final (x, z) in outline) ((x - .5) * w, z * h)];
      var area = 0.0;
      for (var i = 0; i < path.length; i++) {
        final p = path[i], q = path[(i + 1) % path.length];
        area += p.$1 * q.$2 - q.$1 * p.$2;
      }
      final ccw = area > 0;
      var inside = false;
      for (var i = 0, j = path.length - 1; i < path.length; j = i++) {
        final (xi, zi) = path[i];
        final (xj, zj) = path[j];
        if ((zi > lz) != (zj > lz) && lx < (xj - xi) * (lz - zi) / (zj - zi) + xi) inside = !inside;
      }
      for (var i = 0; i < path.length; i++) {
        final p = path[i], q = path[(i + 1) % path.length];
        final ex = q.$1 - p.$1, ez = q.$2 - p.$2, el = ex * ex + ez * ez;
        if (el < 1e-9) continue;
        final u = (((lx - p.$1) * ex + (lz - p.$2) * ez) / el).clamp(0.0, 1.0);
        final cx = p.$1 + ex * u - lx, cz = p.$2 + ez * u - lz;
        final flat = math.sqrt(cx * cx + cz * cz), l = math.sqrt(el);
        final n = ccw ? (ez / l, 0.0, -ex / l) : (-ez / l, 0.0, ex / l);
        cands.add((math.sqrt(flat * flat + math.pow(over(ly, d / 2), 2)), n));
      }
      if (inside) {
        cands.add(((ly - d / 2).abs(), (0, 1, 0)));
        cands.add(((ly + d / 2).abs(), (0, -1, 0)));
      }
    } else if (part.shape == 'cylinder') {
      final r = w / 2, radial = math.sqrt(lx * lx + ly * ly);
      final side = radial < 1e-9 ? (0.0, -1.0, 0.0) : (lx / radial, ly / radial, 0.0);
      cands.add((math.sqrt(math.pow(radial - r, 2) + math.pow(over(lz - h / 2, h / 2), 2)), side));
      final cap = math.max(0.0, radial - r);
      cands.add((math.sqrt(math.pow(lz - h, 2) + cap * cap), (0, 0, 1)));
      cands.add((math.sqrt(lz * lz + cap * cap), (0, 0, -1)));
    } else {
      final ox = over(lx, w / 2), oy = over(ly, d / 2), oz = over(lz - h / 2, h / 2);
      double g(double a, double b, double cc) => math.sqrt(a * a + b * b + cc * cc);
      cands.add((g(lx - w / 2, oy, oz), (1, 0, 0)));
      cands.add((g(lx + w / 2, oy, oz), (-1, 0, 0)));
      cands.add((g(ly - d / 2, ox, oz), (0, 1, 0)));
      cands.add((g(ly + d / 2, ox, oz), (0, -1, 0)));
      cands.add((g(lz - h, ox, oy), (0, 0, 1)));
      cands.add((g(lz, ox, oy), (0, 0, -1)));
    }
    for (final (gap, n) in cands) {
      if (best == null || gap < best.gap) {
        best = (normal: _unit((n.$1 * c - n.$2 * s, n.$1 * s + n.$2 * c, n.$3)), part: part.id, gap: gap);
      }
    }
  }
  return best;
}

/// What is wrong with where the ports of [shape] sit: a socket must be on
/// (or recessed just into) a surface, and a `dir` in the file must be
/// square to it.
List<String> checkPortSurfaces(ShapeDef shape) {
  final out = <String>[];
  final ids = {for (final p in shape.parts) p.id};
  for (final (i, p) in shapePorts(shape).indexed) {
    if (p.on != null && !ids.contains(p.on)) {
      out.add('ports[$i] (${p.id}): on names no part ("${p.on}").');
      continue;
    }
    final s = portSurface(shape, p.at, on: p.on);
    if (s == null || s.gap > portReach) {
      if (p.declared == null) out.add('ports[$i] (${p.id}): is ${s == null ? 'not near any part' : '${s.gap.round()} mm from the nearest surface'}; put it on the face it plugs through.');
      continue;
    }
    if (p.declared case final d?) {
      final angle = math.acos(_dot(d, s.normal).clamp(-1.0, 1.0)) * 180 / math.pi;
      if (angle > 15) out.add('ports[$i] (${p.id}): dir is ${angle.round()}° off square to the ${s.part} surface it is on; leave dir out and the plug leaves square to it.');
    }
  }
  return out;
}

/// What is wrong with the `ports` of shape file [j] (empty when fine).
List<String> checkPorts(Map<Object?, Object?> j) {
  final list = j['ports'];
  if (list == null) return const [];
  if (list is! List || list.length > 64) return ['ports must be a list (at most 64).'];
  final out = <String>[];
  final size = _p3(j['size']);
  final ids = <String>{};
  for (final (i, p) in list.indexed) {
    if (p is! Map) {
      out.add('ports[$i] must be an object.');
      continue;
    }
    for (final k in p.keys) {
      if (!ShapePort.keys.contains(k)) out.add('ports[$i]: unknown field "$k" (allowed: ${ShapePort.keys.join(', ')}).');
    }
    final id = p['id'];
    if (id is! String || !RegExp(r'^[a-z0-9][a-z0-9-]{0,31}$').hasMatch(id)) {
      out.add('ports[$i]: id must be one lowercase word like "out" or "input-1".');
    } else if (!ids.add(id)) {
      out.add('ports[$i]: id "$id" is used twice.');
    }
    if (p['kind'] is! String || !RegExp(r'^[a-z0-9][a-z0-9.-]{0,31}$').hasMatch(p['kind'] as String)) {
      out.add('ports[$i]: kind must be a connector id like "jack-635" or "xlr3".');
    } else if (portConnector(p['kind'] as String) == null) {
      out.add('ports[$i]: kind "${p['kind']}" is not a connector in the library (model/library).');
    }
    if (p['label'] != null && (p['label'] is! String || (p['label'] as String).length > 40)) out.add('ports[$i]: label must be short text.');
    final at = _p3(p['at']), dir = _p3(p['dir']);
    if (at == null) {
      out.add('ports[$i]: at must be [x, y, z] in mm.');
    } else if (size != null && (at.$1.abs() > size.$1 / 2 + 1 || at.$2.abs() > size.$2 / 2 + 1 || at.$3 < -1 || at.$3 > size.$3 + 1)) {
      out.add('ports[$i]: is outside the shape\'s size.');
    }
    if (p['dir'] != null && (dir == null || _len(dir) < 1e-6)) out.add('ports[$i]: dir must be a direction [x, y, z], e.g. [0, 1, 0] out of the front.');
    if (p['on'] != null && p['on'] is! String) out.add('ports[$i]: on must be a part id.');
  }
  return out;
}

/// Where port [portId] of [o] is in the room, and the way a plug leaves it;
/// null when its shape has no such port.
(P3, P3)? portInRoom(Room room, RoomObject o, String portId) {
  final def = room.library.forObject(o.shape, o.kind);
  final port = shapePorts(def).where((p) => p.id == portId).firstOrNull;
  if (port == null) return null;
  final k = (o.w / def.size.$1, o.d / def.size.$2, o.h / def.size.$3);
  final t = o.rot * math.pi / 180;
  final f = (math.sin(t), math.cos(t)), x = (-f.$2, f.$1);
  final (px, py, pz) = (port.at.$1 * k.$1, port.at.$2 * k.$2, port.at.$3 * k.$3);
  final at = (o.a + x.$1 * px + f.$1 * py, o.b + x.$2 * px + f.$2 * py, room.baseOf(o) + pz);
  final d = port.dir;
  final dir = _unit((x.$1 * d.$1 + f.$1 * d.$2, x.$2 * d.$1 + f.$2 * d.$2, d.$3));
  return (at, dir);
}

// ---- what plugs into what ----

/// The connector a port's [kind] names: a library connector id
/// (`trs-635`), or a fit shared by several (`jack-635`: any 1/4" plug).
/// Null when the library doesn't know it.
({String family, String label, Set<String> signals})? portConnector(String kind, [Library? library]) {
  final lib = library ?? Library.builtIn;
  final c = lib.connectors[kind];
  if (c != null) return (family: c.family, label: c.label, signals: c.signals.toSet());
  final same = [
    for (final c in lib.connectors.values)
      if (c.fit == kind) c
  ];
  if (same.isEmpty) return null;
  return (family: same.first.family, label: same.first.label.replaceAll(RegExp(r' \(.*\)'), ''), signals: {for (final c in same) ...c.signals});
}

/// Which connector families a cable of each kind ([cableVias]) has on its
/// ends.
const viaFamilies = {
  'audio': {'audio'},
  'power': {'power'},
  'usb': {'usb'},
  'network': {'network'},
  'thunderbolt': {'usb', 'display'},
  'serial': {'usb', 'control', 'network'},
};

/// Why a [via] cable can't run from port [a] to port [b] (null when it
/// can): each end's connector must be one a [via] cable has, and something
/// one end carries must be something the other end takes.
String? cableMismatch(String via, ShapePort a, ShapePort b, [Library? library]) {
  final ca = portConnector(a.kind, library), cb = portConnector(b.kind, library);
  for (final (p, c) in [(a, ca), (b, cb)]) {
    if (c == null) return '${p.label ?? p.id} has a connector ("${p.kind}") the library doesn\'t know';
    if (!(viaFamilies[via] ?? {via}).contains(c.family)) return 'a $via cable doesn\'t plug into ${p.label ?? p.id} (${c.label})';
  }
  if (ca!.signals.isNotEmpty && cb!.signals.isNotEmpty && ca.signals.intersection(cb.signals).isEmpty) {
    return 'nothing ${a.label ?? a.id} (${ca.label}) carries can go into ${b.label ?? b.id} (${cb.label})';
  }
  return null;
}

/// A free port on [shape] that a [via] cable plugs into, preferring ones
/// not in [taken]; null when it has none.
ShapePort? portFor(ShapeDef shape, String via, Set<String> taken) {
  final fits = [
    for (final p in shapePorts(shape))
      if (portConnector(p.kind) case final c? when (viaFamilies[via] ?? {via}).contains(c.family)) p,
  ];
  return fits.where((p) => !taken.contains(p.id)).firstOrNull ?? fits.firstOrNull;
}

// ---- cables declared in the room file ----

/// One end of a declared cable: object [object] (a room object's id), its
/// [port] when known, else the back of the object.
class CableEnd {
  const CableEnd(this.object, [this.port]);
  final String object;
  final String? port;

  Map<String, Object?> toJson() => {'object': object, if (port != null) 'port': port};

  static CableEnd? fromJson(Object? j) {
    if (j is! Map || j['object'] is! String) return null;
    return CableEnd(j['object'] as String, j['port'] is String ? j['port'] as String : null);
  }
}

/// A cable as the room file declares it (`cables` in room.json).
class RoomCableDecl {
  RoomCableDecl({required this.id, required this.from, required this.to, required this.via, this.length, this.lengthSrc = 'declared', this.item, this.clips = const [], this.diameter});
  final String id;
  final CableEnd from, to;

  /// usb, power, audio, network ... ([cableVias]).
  final String via;

  /// Free length in mm, end to end; null: not known (drawn with a little
  /// slack over the route, marked estimated).
  final double? length;

  /// measured, declared or nominal (a product's listed length).
  final String lengthSrc;

  /// The inventory item (model/items/) this cable is, when it is one.
  final String? item;

  /// Points (room mm) the cable is held at: a clip, a tie, a hook.
  final List<P3> clips;

  /// Jacket diameter in mm, when known.
  final double? diameter;

  Map<String, Object?> toJson() => {
        'id': id,
        'from': from.toJson(),
        'to': to.toJson(),
        'via': via,
        if (length != null) 'length': length,
        if (length != null) 'lengthSrc': lengthSrc,
        if (item != null) 'item': item,
        if (clips.isNotEmpty)
          'clips': [
            for (final c in clips) [c.$1, c.$2, c.$3]
          ],
        if (diameter != null) 'diameter': diameter,
      };

  static RoomCableDecl? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['via'] is! String) return null;
    final from = CableEnd.fromJson(j['from']), to = CableEnd.fromJson(j['to']);
    if (from == null || to == null) return null;
    final length = j['length'], diameter = j['diameter'];
    return RoomCableDecl(
      id: j['id'] as String,
      from: from,
      to: to,
      via: j['via'] as String,
      length: length is num && length > 0 ? length.toDouble() : null,
      lengthSrc: j['lengthSrc'] is String ? j['lengthSrc'] as String : 'declared',
      item: j['item'] is String ? j['item'] as String : null,
      clips: [
        if (j['clips'] is List)
          for (final c in j['clips'] as List)
            if (_p3(c) case final p?) p,
      ],
      diameter: diameter is num && diameter > 0 ? diameter.toDouble() : null,
    );
  }
}

/// The cables [room] declares. Entries that don't read are skipped (and
/// kept in the file).
List<RoomCableDecl> roomCableDecls(Room room) => [
      if (room.extra['cables'] is List)
        for (final j in room.extra['cables'] as List)
          if (RoomCableDecl.fromJson(j) case final d?) d,
    ];

/// Why each declared cable in [room] can't be where the file says (by
/// cable id): an end object or port that isn't there, a cable that
/// doesn't fit a socket or can't carry anything between its ends, or a
/// socket that already has a plug in it. Those cables aren't drawn.
Map<String, String> cableProblems(Room room) {
  final out = <String, String>{};
  final used = <String, String>{};
  for (final c in roomCableDecls(room)) {
    final ends = <ShapePort>[];
    for (final e in [c.from, c.to]) {
      final o = room.object(e.object);
      if (o == null) {
        out[c.id] = 'one end is on "${e.object}", which isn\'t in the room';
        break;
      }
      final def = room.library.forObject(o.shape, o.kind);
      final ports = shapePorts(def);
      if (e.port == null) {
        if (ports.isNotEmpty) out[c.id] = 'one end isn\'t in a socket of ${o.name} (it has ${ports.map((p) => p.label ?? p.id).join(', ')})';
        continue;
      }
      final p = ports.where((p) => p.id == e.port).firstOrNull;
      if (p == null) {
        out[c.id] = '${o.name} has no socket "${e.port}"';
        break;
      }
      final key = '${o.id}/${p.id}';
      if (used[key] case final other?) {
        out[c.id] = '${o.name}\'s ${p.label ?? p.id} already has the $other cable in it';
        break;
      }
      used[key] = c.id;
      ends.add(p);
    }
    if (out.containsKey(c.id) || ends.length < 2) continue;
    if (cableMismatch(c.via, ends[0], ends[1]) case final why?) out[c.id] = why;
  }
  return out;
}

/// Plugs a cable in (or replaces the one with the same id).
void plugCable(Room room, RoomCableDecl cable) {
  final list = [
    if (room.extra['cables'] is List)
      for (final j in room.extra['cables'] as List)
        if (!(j is Map && j['id'] == cable.id)) j,
    cable.toJson(),
  ];
  room.extra['cables'] = list;
}

/// Takes cable [id] out of the room.
void unplugCable(Room room, String id) {
  final list = room.extra['cables'];
  if (list is! List) return;
  room.extra['cables'] = [
    for (final j in list)
      if (!(j is Map && j['id'] == id)) j
  ];
  if ((room.extra['cables'] as List).isEmpty) room.extra.remove('cables');
}

// ---- plugs ----

/// How strongly the cable resists bending, per constraint pass: its own
/// jacket, and at the root of a strain relief boot.
const _bendCable = 0.3, _bendBoot = 0.8;

/// What sticks out of a socket: the plug's rigid body ([body] mm long,
/// [radius] mm), then its strain relief boot ([boot] mm), which bends but
/// stiffly, so the cable eases into its curve instead of kinking at the
/// plug. Typical straight plugs; by connector family.
typedef PlugSize = ({double body, double radius, double boot});

PlugSize plugSize(String? kind) {
  final k = kind ?? '';
  if (k.startsWith('jack-635') || k.startsWith('ts-635') || k.startsWith('trs-635')) return (body: 55, radius: 6.5, boot: 45);
  if (k.startsWith('xlr')) return (body: 60, radius: 10, boot: 40);
  if (k.startsWith('jack-35') || k.startsWith('trs-35')) return (body: 30, radius: 4, boot: 25);
  if (k.startsWith('usb-c')) return (body: 22, radius: 4, boot: 20);
  if (k.startsWith('usb')) return (body: 30, radius: 6, boot: 22);
  if (k.startsWith('iec') || k.startsWith('nema') || k.startsWith('ac')) return (body: 45, radius: 12, boot: 35);
  if (k.startsWith('rj45')) return (body: 28, radius: 7, boot: 22);
  if (k.startsWith('hdmi') || k.startsWith('dp')) return (body: 35, radius: 8, boot: 25);
  return (body: 30, radius: 5, boot: 25);
}

// ---- hanging a cable ----

/// A settled cable ([settleCable]): [points] from one plug to the other in room mm.
class CableRoute {
  CableRoute(this.points, {required this.length, required this.lengthSrc, this.shortBy = 0, this.plugs = const []});
  final List<P3> points;

  /// The two plug bodies, socket to back of the plug, with their radius:
  /// drawn thicker than the cable.
  final List<(P3, P3, double)> plugs;

  /// The free length used, and where it came from: measured, declared,
  /// nominal, or estimated (unknown, drawn with some slack).
  final double length;
  final String lengthSrc;

  /// How much longer than [length] the route needs, mm (0 when it fits).
  /// A simulation estimate.
  final double shortBy;

  bool get tooShort => shortBy > 0;
}

final _routes = <String, CableRoute>{};

/// Hangs a cable from [a] (leaving along [aDir]) to [b] (along [bDir]) in
/// [room]: gravity, the floor, the walls and the parts of the objects in
/// the way, with [clips] holding it. [length] null: the route plus some
/// slack, estimated. Deterministic, and cached on its inputs.
CableRoute settleCable(Room room, P3 a, P3 aDir, P3 b, P3 bDir, {double? length, String lengthSrc = 'declared', List<P3> clips = const [], double radius = 3, PlugSize? aPlug, PlugSize? bPlug}) {
  final obstacles = _obstacles(room);
  final pa = aPlug ?? plugSize(null), pb = bPlug ?? plugSize(null);
  final key = [a, aDir, b, bDir, length, clips, radius, pa, pb, room.walled, obstacles.signature].join('|');
  final cached = _routes[key];
  if (cached != null) return cached;
  if (_routes.length > 256) _routes.clear();

  // The route a person would take first: out of each plug, down to the
  // floor, along it. Its length is the least the cable can be.
  // Out of each socket: the plug's body, then its boot, straight out.
  final a1 = _add(a, _scale(aDir, pa.body + pa.boot)), b1 = _add(b, _scale(bDir, pb.body + pb.boot));
  final lift = radius;
  final guide = <P3>[a, a1, (a1.$1, a1.$2, lift), for (final c in clips) c, (b1.$1, b1.$2, lift), b1, b];
  final guideLength = _pathLength(guide);
  final straight = _len(_sub(b, a));
  final free = length ?? guideLength * 1.2;
  final src = length == null ? 'estimated' : lengthSrc;

  final n = (free / 18).round().clamp(16, 180);
  final rest = free / n;
  // Slack lies in a gentle curve on the floor, as a cable dropped there
  // does, rather than bunched up: the longest floor run is bowed sideways
  // until the path is as long as the cable.
  final laid = free > guideLength * 1.01 ? _bowed(guide, free) : guide;
  var pts = _resample(laid, n + 1, free);
  final pinned = List<bool>.filled(pts.length, false);
  final last = pts.length - 1;
  final minBend = math.max(25.0, radius * 10);
  final aBody = math.max(1, (pa.body / rest).ceil()).clamp(1, last ~/ 3);
  final bBody = math.max(1, (pb.body / rest).ceil()).clamp(1, last ~/ 3);
  final stubIdx = math.max(aBody, bBody);
  pinned[0] = pinned[last] = true;
  pts[0] = a;
  pts[last] = b;
  // The plug body is rigid: the cable leaves it square to the socket.
  final holds = <int, P3>{0: a, last: b};
  for (var i = 1; i <= aBody; i++) {
    holds[i] = _add(a, _scale(aDir, rest * i));
  }
  for (var i = 1; i <= bBody; i++) {
    holds[last - i] = _add(b, _scale(bDir, rest * i));
  }
  // The cable is an elastic rod: it resists bending everywhere, and its
  // strain relief boot resists more, most where it leaves the plug body
  // and smoothly less (a cosine) until, at twice the boot's length, it is
  // just cable. No step anywhere, so the curve's direction and its
  // curvature both carry on smoothly from the plug into the hanging span.
  final stiff = List<double>.filled(pts.length, 0);
  for (var i = 0; i < pts.length; i++) {
    final fromA = (i - aBody) * rest, fromB = (last - bBody - i) * rest;
    double k(double s, double boot) => s < 0 || s >= 2 * boot ? 0 : 0.5 * (1 + math.cos(math.pi * s / (2 * boot)));
    stiff[i] = math.max(k(fromA, pa.boot), k(fromB, pb.boot));
  }
  for (final c in clips) {
    var best = 0, bestD = double.infinity;
    for (var i = stubIdx + 1; i < pts.length - 1 - stubIdx; i++) {
      final d = _len(_sub(pts[i], c));
      if (d < bestD) (best, bestD) = (i, d);
    }
    if (best > 0) holds[best] = c;
  }
  for (final i in holds.keys) {
    pinned[i] = true;
    pts[i] = holds[i]!;
  }

  // Start over what stands in the way, not through it: each point lifted
  // onto the top of anything standing where it is.
  final near = obstacles.near(pts, radius + free / 2);
  for (var i = 0; i < pts.length; i++) {
    if (pinned[i]) continue;
    var p = pts[i];
    for (var lifted = true, guard = 0; lifted && guard < 8; guard++) {
      lifted = false;
      for (final o in near) {
        final top = o.topIfInside(p, radius);
        if (top != null && top > p.$3) {
          p = (p.$1, p.$2, top);
          lifted = true;
        }
      }
    }
    pts[i] = p;
  }

  // Position-based dynamics: gravity, then the segment lengths, then
  // contact; many short steps, with the previous positions giving a damped
  // velocity so it comes to rest.
  var prev = [...pts];
  const steps = 160;
  for (var step = 0; step < steps; step++) {
    final next = <P3>[];
    for (var i = 0; i < pts.length; i++) {
      if (pinned[i]) {
        next.add(pts[i]);
        continue;
      }
      final v = _scale(_sub(pts[i], prev[i]), 0.9);
      next.add(_add(_add(pts[i], v), (0, 0, -3.0)));
    }
    prev = pts;
    pts = next;
    for (var pass = 0; pass < 10; pass++) {
      for (var i = 0; i + 1 < pts.length; i++) {
        final d = _sub(pts[i + 1], pts[i]);
        final l = _len(d);
        if (l < 1e-9) continue;
        // A cable can't be stretched much; what it can't reach shows as
        // [CableRoute.shortBy].
        final target = l > rest ? rest : (l < rest * 0.5 ? rest * 0.5 : l);
        final diff = (l - target) / l;
        // The boot is heavy here: the hanging cable is what gives, not
        // the stiff root of the strain relief.
        final ia = pinned[i] ? 0.0 : 1 - 0.95 * stiff[i], ib = pinned[i + 1] ? 0.0 : 1 - 0.95 * stiff[i + 1];
        if (ia + ib == 0) continue;
        final wa = ia / (ia + ib), wb = ib / (ia + ib);
        pts[i] = _add(pts[i], _scale(d, diff * wa));
        pts[i + 1] = _sub(pts[i + 1], _scale(d, diff * wb));
      }
      // Bending: each point is drawn towards the line between its
      // neighbours, the cable's own stiffness plus the boot's. A pinned
      // plug body is a neighbour too, so the cable leaves it tangent.
      // (Three sweeps after the length, so the cable's stiffness holds up
      // against the pull of its hanging weight.)
      for (var sweep = 0; sweep < 3; sweep++) {
        for (var i = 1; i + 1 < pts.length; i++) {
          final k = _bendCable + (_bendBoot - _bendCable) * stiff[i];
          if (!pinned[i]) {
            final mid = _scale(_add(pts[i - 1], pts[i + 1]), 0.5);
            pts[i] = _add(pts[i], _scale(_sub(mid, pts[i]), k));
          } else if (pinned[i - 1] && !pinned[i + 1]) {
            // The end of a plug body (or a clip held on its way): the cable is
            // clamped there, so the next point carries on along it.
            final on = _sub(_scale(pts[i], 2), pts[i - 1]);
            pts[i + 1] = _add(pts[i + 1], _scale(_sub(on, pts[i + 1]), k));
          } else if (pinned[i + 1] && !pinned[i - 1]) {
            final on = _sub(_scale(pts[i], 2), pts[i + 1]);
            pts[i - 1] = _add(pts[i - 1], _scale(_sub(on, pts[i - 1]), k));
          }
        }
      }
      for (var i = 0; i < pts.length; i++) {
        if (pinned[i]) continue;
        var p = pts[i];
        if (p.$3 < radius) p = (p.$1, p.$2, radius);
        if (room.walled) p = (math.max(p.$1, radius), math.max(p.$2, radius), p.$3);
        for (final o in near) {
          p = o.pushOut(p, radius);
        }
        pts[i] = p;
      }
    }
  }
  // Fairing: an elastic cable's bend can't change abruptly, so its
  // curvature is evened out along its length (bi-Laplacian smoothing),
  // more in the boots. The plug bodies stay put, so the cable still leaves
  // each one along its axis; then contact again.
  for (var it = 0; it < 60; it++) {
    final lap = List<P3>.filled(pts.length, (0, 0, 0));
    for (var i = 1; i + 1 < pts.length; i++) {
      lap[i] = _sub(_scale(_add(pts[i - 1], pts[i + 1]), 0.5), pts[i]);
    }
    for (var i = 2; i + 2 < pts.length; i++) {
      if (pinned[i]) continue;
      final bi = _sub(_scale(_add(lap[i - 1], lap[i + 1]), 0.5), lap[i]);
      var p = _sub(pts[i], _scale(bi, 0.2 + 0.2 * stiff[i]));
      if (p.$3 < radius) p = (p.$1, p.$2, radius);
      if (room.walled) p = (math.max(p.$1, radius), math.max(p.$2, radius), p.$3);
      for (final o in near) {
        p = o.pushOut(p, radius);
      }
      pts[i] = p;
    }
  }
  // The boots, last. A loaded cable pulls hard on where it leaves a plug,
  // and a chain of short links can fold there; a real strain relief
  // doesn't. So from the end of each plug body the cable is drawn as the
  // boot holds it: leaving exactly along the plug's axis, not bending at
  // all at the boot's root, then bending more and more until it runs into
  // the hanging cable with the same direction and the same bend (a
  // quintic Hermite curve matches position, direction and curvature at
  // both ends). It joins the hanging cable far enough away for the bend to
  // stay gentle.
  void boot(int body, int dirSign, PlugSize plug) {
    final p0 = pts[body], axis = _unit(_sub(pts[body], pts[body - dirSign]));
    // The boot bends with a radius that eases in from straight (a
    // clothoid: curvature growing evenly over twice the boot's length) to
    // the cable's natural loop radius, turning towards where the cable
    // goes, then blends into the hanging cable.
    final loop = math.max(2 * minBend, 50.0);
    final limit = dirSign > 0 ? pts.length ~/ 2 - 1 : pts.length ~/ 2 + 1;
    var end = body + dirSign * 3;
    final reach = 2 * plug.boot + 3 * loop;
    while (end != limit && _len(_sub(pts[end], p0)) < reach) {
      end += dirSign;
    }
    final m = (end - body).abs();
    if (m < 4 || end - 1 < 0 || end + 1 >= pts.length) return;
    final p1 = pts[end];
    final away = _sub(p1, p0);
    var side = _sub(away, _scale(axis, _dot(away, axis)));
    if (_len(side) < 1e-6) side = _cross(axis, (0, 0, 1));
    if (_len(side) < 1e-6) side = (1, 0, 0);
    side = _unit(side);
    final ramp = 2 * plug.boot;
    final curve = <P3>[p0];
    var q = p0, theta = 0.0, s = 0.0;
    const ds = 2.0;
    P3 tangent() => _add(_scale(axis, math.cos(theta)), _scale(side, math.sin(theta)));
    while (s < reach) {
      final kappa = math.min(1.0, s / ramp) / loop;
      // Stop turning once it heads for where the hanging cable is.
      final toward = _unit(_sub(p1, q));
      if (_dot(tangent(), toward) > 0.995 || theta > math.pi) break;
      theta += kappa * ds;
      q = _add(q, _scale(tangent(), ds));
      s += ds;
      curve.add(q);
    }
    final e0 = q, te = tangent();
    final kappaE = math.min(1.0, s / ramp) / loop;
    final normal = _unit(_sub(_scale(side, math.cos(theta)), _scale(axis, math.sin(theta))));
    final ke = _scale(normal, kappaE);
    final t1 = _unit(_sub(pts[end + dirSign], pts[end - dirSign]));
    final k1 = _scale(_add(_sub(pts[end + dirSign], _scale(pts[end], 2)), pts[end - dirSign]), 1 / (rest * rest));
    final l = math.max(_len(_sub(p1, e0)), 1.0);
    final v0 = _scale(te, l), v1 = _scale(t1, l), a0 = _scale(ke, l * l), a1 = _scale(k1, l * l);
    P3 at(double t) {
      final t2 = t * t, t3 = t2 * t, t4 = t3 * t, t5 = t4 * t;
      final h0 = 1 - 10 * t3 + 15 * t4 - 6 * t5, h1 = t - 6 * t3 + 8 * t4 - 3 * t5, h2 = .5 * t2 - 1.5 * t3 + 1.5 * t4 - .5 * t5;
      final h3 = .5 * t3 - t4 + .5 * t5, h4 = -4 * t3 + 7 * t4 - 3 * t5, h5 = 10 * t3 - 15 * t4 + 6 * t5;
      return _add(_add(_add(_scale(e0, h0), _scale(v0, h1)), _add(_scale(a0, h2), _scale(a1, h3))), _add(_scale(v1, h4), _scale(p1, h5)));
    }

    final dense = [...curve, for (var j = 1; j <= 64; j++) at(j / 64)];
    final total = _pathLength(dense);
    final even = [
      for (final p in _resample(dense, math.max(2, (total / rest).round()) + 1, total)) near.fold<P3>(p.$3 < radius ? (p.$1, p.$2, radius) : p, (q, o) => o.pushOut(q, radius)),
    ];
    // Same spacing as the rest of the cable, so the run of points stays
    // even through the boot.
    pts = dirSign > 0
        ? [...pts.sublist(0, body), ...even, ...pts.sublist(end + 1)]
        : [...pts.sublist(0, end), ...even.reversed, ...pts.sublist(body + 1)];
  }

  // The far end first, so the near end's indices still hold.
  boot(last - bBody, -1, pb);
  boot(aBody, 1, pa);
  final used = _pathLength(pts);
  final route = CableRoute(
    pts,
    plugs: [
      (a, _add(a, _scale(aDir, pa.body)), pa.radius),
      (b, _add(b, _scale(bDir, pb.body)), pb.radius),
    ],
    length: free,
    lengthSrc: src,
    // An estimated length is our guess, so it is never "too short".
    shortBy: length != null && (used > free * 1.02 || straight > free) ? math.max(used, straight) - free : 0,
  );
  return _routes[key] = route;
}

/// The surfaces of a round cable along [points], [radius] mm, [sides]
/// around: for the room's depth buffer, so a cable passes behind and in
/// front of things like anything else.
List<Face> tubeFaces(List<P3> points, double radius, {int sides = 6}) {
  final faces = <Face>[];
  if (points.length < 2) return faces;
  P3? normal;
  final rings = <List<P3>>[];
  for (var i = 0; i < points.length; i++) {
    final t = _unit(_sub(points[math.min(points.length - 1, i + 1)], points[math.max(0, i - 1)]));
    final projected = normal == null ? null : _sub(normal, _scale(t, _dot(normal, t)));
    normal = _unit(projected != null && _dot(projected, projected) > 1e-9 ? projected : _cross(t, t.$3.abs() > .75 ? (1, 0, 0) : (0, 0, 1)));
    final bi = _cross(t, normal);
    rings.add([
      for (var j = 0; j < sides; j++) _add(points[i], _add(_scale(normal, radius * math.cos(2 * math.pi * j / sides)), _scale(bi, radius * math.sin(2 * math.pi * j / sides)))),
    ]);
  }
  for (var i = 0; i + 1 < rings.length; i++) {
    for (var j = 0; j < sides; j++) {
      final k = (j + 1) % sides;
      final a = rings[i][j], b = rings[i][k], c = rings[i + 1][k], d = rings[i + 1][j];
      // Wound so the normal points out of the tube.
      final out = _sub(_scale(_add(a, c), 0.5), points[i]);
      var right = _sub(b, a), down = _sub(d, a);
      if (_dot(_cross(down, right), out) < 0) (right, down) = (down, right);
      faces.add(Face('side', a, right, down, poly: [a, b, c, d]));
    }
  }
  return faces;
}

// ---- what a cable drapes over ----

class _Box {
  _Box(this.a, this.b, this.z0, this.w, this.d, this.h, this.rot);
  final double a, b, z0, w, d, h, rot;

  /// The height just above this box when [p] is within its footprint and
  /// height (inflated by [r]), else null.
  double? topIfInside(P3 p, double r) {
    final t = rot * math.pi / 180;
    final c = math.cos(t), s = math.sin(t);
    final dx = p.$1 - a, dy = p.$2 - b;
    final lx = -c * dx + s * dy, ly = s * dx + c * dy, lz = p.$3 - z0;
    if (lx.abs() >= w / 2 + r || ly.abs() >= d / 2 + r || lz <= -r || lz >= h + r) return null;
    return z0 + h + r;
  }

  /// [p] moved out of this box (inflated by [r]) the shortest way, up
  /// preferred a little so cables drape over rather than squeeze past.
  P3 pushOut(P3 p, double r) {
    final t = rot * math.pi / 180;
    final c = math.cos(t), s = math.sin(t);
    final dx = p.$1 - a, dy = p.$2 - b;
    // Local: x across the front, y towards the front.
    final lx = -c * dx + s * dy, ly = s * dx + c * dy, lz = p.$3 - z0;
    final hw = w / 2 + r, hd = d / 2 + r;
    if (lx.abs() >= hw || ly.abs() >= hd || lz <= -r || lz >= h + r) return p;
    final ox = hw - lx.abs(), oy = hd - ly.abs(), up = h + r - lz;
    if (up <= ox * 1.5 && up <= oy * 1.5) return (p.$1, p.$2, z0 + h + r);
    double nx = lx, ny = ly;
    if (ox < oy) {
      nx = lx.sign * hw;
    } else {
      ny = ly.sign * hd;
    }
    return (a - c * nx + s * ny, b + s * nx + c * ny, p.$3);
  }
}

class _Obstacles {
  _Obstacles(this.boxes, this.signature);
  final List<_Box> boxes;
  final String signature;

  List<_Box> near(List<P3> pts, double reach) {
    var minA = double.infinity, minB = double.infinity, maxA = -double.infinity, maxB = -double.infinity;
    for (final p in pts) {
      minA = math.min(minA, p.$1);
      maxA = math.max(maxA, p.$1);
      minB = math.min(minB, p.$2);
      maxB = math.max(maxB, p.$2);
    }
    return [
      for (final o in boxes)
        if (o.a + o.w + o.d > minA - reach && o.a - o.w - o.d < maxA + reach && o.b + o.w + o.d > minB - reach && o.b - o.w - o.d < maxB + reach) o,
    ];
  }
}

final _obstacleCache = Expando<(String, _Obstacles)>();

/// The solid parts of the room's objects, as boxes. Thin parts (strings,
/// rods under 15 mm) are left out: a cable doesn't rest on them.
_Obstacles _obstacles(Room room) {
  final sig = [for (final o in room.objects) '${o.id}:${o.a},${o.b},${o.z},${o.w},${o.d},${o.h},${o.rot},${o.on},${o.shape}'].join(';');
  final cached = _obstacleCache[room];
  if (cached != null && cached.$1 == sig) return cached.$2;
  final boxes = <_Box>[
    for (final o in room.objects)
      if (!const {'door', 'window', 'rug', 'poster'}.contains(o.kind))
        for (final p in boxesOf(room, o))
          if (math.min(p.w, math.min(p.d, p.h)) >= 15) _Box(p.a, p.b, p.z, p.w, p.d, p.h, p.rot),
  ];
  final out = _Obstacles(boxes, sig.hashCode.toString());
  _obstacleCache[room] = (sig, out);
  return out;
}

// ---- small vector helpers ----

P3? _p3(Object? v) {
  if (v is! List || v.length != 3 || v.any((x) => x is! num || !x.isFinite)) return null;
  return ((v[0] as num).toDouble(), (v[1] as num).toDouble(), (v[2] as num).toDouble());
}

P3 _add(P3 p, P3 q) => (p.$1 + q.$1, p.$2 + q.$2, p.$3 + q.$3);
P3 _sub(P3 p, P3 q) => (p.$1 - q.$1, p.$2 - q.$2, p.$3 - q.$3);
P3 _scale(P3 p, double k) => (p.$1 * k, p.$2 * k, p.$3 * k);
double _dot(P3 p, P3 q) => p.$1 * q.$1 + p.$2 * q.$2 + p.$3 * q.$3;
double _len(P3 p) => math.sqrt(_dot(p, p));
P3 _unit(P3 p) {
  final l = _len(p);
  return l < 1e-12 ? (0, 0, 1) : _scale(p, 1 / l);
}

P3 _cross(P3 p, P3 q) => (p.$2 * q.$3 - p.$3 * q.$2, p.$3 * q.$1 - p.$1 * q.$3, p.$1 * q.$2 - p.$2 * q.$1);

double _pathLength(List<P3> pts) {
  var l = 0.0;
  for (var i = 0; i + 1 < pts.length; i++) {
    l += _len(_sub(pts[i + 1], pts[i]));
  }
  return l;
}

/// [path] with its longest run along the floor bowed sideways in a half
/// sine, as far as makes it [total] long (as near as 40 halvings get).
List<P3> _bowed(List<P3> path, double total) {
  var at = -1;
  var best = 0.0;
  for (var i = 0; i + 1 < path.length; i++) {
    final l = _len(_sub(path[i + 1], path[i]));
    if (path[i].$3 < 50 && path[i + 1].$3 < 50 && l > best) (at, best) = (i, l);
  }
  if (at < 0 || best < 1) return path;
  final p = path[at], q = path[at + 1];
  final along = _sub(q, p);
  final side = _unit((-along.$2, along.$1, 0));
  List<P3> bow(double h) => [
        for (var k = 1; k < 16; k++) _add(_add(p, _scale(along, k / 16)), _scale(side, h * math.sin(math.pi * k / 16))),
      ];
  final rest = _pathLength(path) - best;
  var lo = 0.0, hi = total;
  for (var i = 0; i < 40; i++) {
    final h = (lo + hi) / 2;
    final l = _pathLength([p, ...bow(h), q]) + rest;
    if (l < total) {
      lo = h;
    } else {
      hi = h;
    }
  }
  return [...path.sublist(0, at + 1), ...bow(lo), ...path.sublist(at + 1)];
}

/// [count] points evenly along [path]; when [total] is longer than the
/// path, the extra is laid as a gentle zigzag on the floor halfway along
/// (slack), which gravity then settles.
List<P3> _resample(List<P3> path, int count, double total) {
  final len = _pathLength(path);
  final out = <P3>[];
  for (var i = 0; i < count; i++) {
    var want = len * i / (count - 1);
    var j = 0;
    while (j < path.length - 2 && want > _len(_sub(path[j + 1], path[j]))) {
      want -= _len(_sub(path[j + 1], path[j]));
      j++;
    }
    final seg = _sub(path[j + 1], path[j]);
    final sl = _len(seg);
    out.add(sl < 1e-9 ? path[j] : _add(path[j], _scale(seg, math.min(1, want / sl))));
  }
  return out;
}
